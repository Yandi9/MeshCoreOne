import Foundation

/// What sync compares between two looks at the store.
struct DeviceSyncSnapshot: Sendable {
  /// The row ids this install gave each radio. They change when a radio is erased and paired again.
  var radioIDs: [String: Set<UUID>] = [:]
  /// Settings of each conversation, by register key.
  var values: [String: String] = [:]
  /// Every record that can be deleted, so a deletion shows up as a missing key.
  var records: Set<String> = []
  var conversations: [String: DeviceSyncConversation] = [:]
}

struct DeviceSyncConversation: Sendable {
  /// Changes when a conversation is deleted and added again.
  let rowID: UUID
  var unreadCount = 0
  var mentionCount = 0
  /// Messages from others, oldest first.
  var incoming: [DeviceSyncIncoming] = []
}

struct DeviceSyncIncoming: Sendable {
  /// The same on every device that has the message.
  let id: String
  let record: String
  let arrivedAt: Date
  let isMention: Bool
}

/// The messages nobody has read on this device yet, in one conversation.
///
/// The app only stores how many there are. Syncing that number would let a device that has two of
/// three messages mark the third read by opening the chat. A message counts as read only once a
/// device that has it no longer lists it here.
struct DeviceSyncUnread: Codable, Equatable, Sendable {
  var messages: Set<String> = []
  /// The number the app showed when this was worked out.
  var count = 0

  /// Messages that may not be part of `count`, mostly because this device received them so recently that
  /// the app may not have counted them yet. It saves a message a moment before it counts it, and until
  /// then the message is not known to be read.
  private(set) var uncounted: Set<String> = []

  /// Long enough for the app to count what it just saved. Any longer, and a message that arrives right
  /// after the chat was read could no longer be told apart from the ones that were read.
  private static let countingDelay: TimeInterval = 2

  static func mayBeUncounted(_ message: DeviceSyncIncoming, at now: Date) -> Bool {
    message.arrivedAt > now.addingTimeInterval(-countingDelay)
  }

  /// The part of `count` that stands for no message, like a chat the person marked as unread.
  var reminder: Int {
    max(0, count - messages.count)
  }

  init(messages: Set<String> = [], count: Int = 0, uncounted: Set<String> = []) {
    self.messages = messages
    self.count = count
    self.uncounted = uncounted
  }

  /// - Parameters:
  ///   - previous: Nil the first time this conversation is seen.
  ///   - arrived: Records of the messages this device received since then.
  init(_ conversation: DeviceSyncConversation, after previous: DeviceSyncUnread?, arrived: Set<String>, now: Date) {
    let recent = conversation.incoming.filter { message in
      Self.mayBeUncounted(message, at: now)
        && (arrived.contains(message.record) || previous?.uncounted.contains(message.id) == true)
    }.map(\.id)
    let counted = conversation.incoming.filter { message in
      (previous == nil || arrived.contains(message.record)) && !recent.contains(message.id)
    }.map(\.id)
    count = conversation.unreadCount
    uncounted = Set(recent)

    // Nobody knows whether these were counted, or read as they arrived in an open chat.
    let settled = conversation.incoming.map(\.id).filter { id in
      previous?.uncounted.contains(id) == true && !recent.contains(id)
    }
    // If nobody opened the chat, everything unread before is still in the number, and so is what arrived.
    let certain = (previous?.messages ?? []).subtracting(recent).subtracting(settled)
    let spare = count - certain.count - (previous?.reminder ?? 0) - counted.count
    let isUnopened = previous != nil && count > 0 && spare >= 0
    // Opening a chat clears the number, so what it shows now arrived after that.
    let likely = Set(isUnopened ? settled.suffix(spare) : counted.suffix(count))
    messages = isUnopened ? certain.union(counted).union(likely) : likely
    // As long as newer ones may not be counted yet, the number may also stand for those instead.
    if !recent.isEmpty { uncounted.formUnion(likely) }
    messages.formUnion(recent)
  }
}
