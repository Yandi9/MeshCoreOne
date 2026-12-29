import Foundation

/// The messages written on the watch that the iPhone has not shown in a conversation yet.
///
/// The iPhone's list always wins: once a message is in it, the entry here is gone, and the list
/// tells how far the message got.
public struct WatchOutbox: Codable, Equatable, Sendable {
  public struct Entry: Codable, Equatable, Identifiable, Sendable {
    public let message: WatchOutgoingMessage
    /// Kept here because the conversation can leave the chat list before the message is sent.
    public let conversationName: String
    /// Nil while the message is on its way to the iPhone.
    public fileprivate(set) var failure: WatchSendFailure?
    fileprivate var isAccepted = false
    /// An earlier try left the watch without an answer. Only the iPhone can settle that.
    fileprivate var mayHaveArrived = false

    public var id: UUID {
      message.id
    }
  }

  public private(set) var entries: [Entry] = []

  /// Messages the iPhone has not taken as far as the watch knows, those under way included.
  public var unconfirmed: [Entry] {
    entries.filter { !$0.isAccepted }
  }

  public init() {}

  /// Whether this text is on its way to the conversation right now. Once the iPhone took it, the same
  /// text again is meant as a second message.
  public func isSending(_ text: String, to conversation: WatchConversationID) -> Bool {
    unconfirmed.contains { $0.failure == nil && $0.message.conversation == conversation && $0.message.text == text }
  }

  /// Adds a message that is about to be sent, or starts over one that was not.
  public mutating func begin(_ message: WatchOutgoingMessage, conversationName: String) {
    if let index = entries.firstIndex(where: { $0.id == message.id }) {
      entries[index].failure = nil
    } else {
      entries.append(Entry(message: message, conversationName: conversationName))
    }
  }

  public mutating func finish(_ id: UUID, with result: WatchSendResult) {
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
    switch result {
    case .accepted:
      entries[index].isAccepted = true
    case .failed(.phoneUnreachable) where entries[index].mayHaveArrived:
      // This try never left, but an earlier one may be on the air. "Not sent" could be a lie.
      entries[index].failure = .noAnswer
    case let .failed(failure):
      entries[index].failure = failure
      entries[index].mayHaveArrived = failure == .noAnswer
    }
  }

  public mutating func remove(_ id: UUID) {
    entries.removeAll { $0.id == id }
  }

  /// Drops what the iPhone speaks for: messages in the conversation's list, and those it accepted,
  /// which newer ones may have pushed out of the list or which went with the conversation.
  public mutating func reconcile(with state: WatchConversationState) {
    var shown: Set<UUID> = []
    if case let .open(conversation) = state {
      shown = Set(conversation.messages.map(\.id))
    }
    entries.removeAll { entry in
      entry.message.conversation == state.id && (entry.isAccepted || shown.contains(entry.id))
    }
  }

  /// Call after a relaunch: whatever was on its way has lost its answer.
  public mutating func interrupt() {
    entries.removeAll(where: \.isAccepted)
    for index in entries.indices where entries[index].failure == nil {
      entries[index].failure = .noAnswer
      entries[index].mayHaveArrived = true
    }
  }
}
