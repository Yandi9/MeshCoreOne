import Foundation

/// Names a conversation in what the watch and the iPhone exchange.
public struct WatchConversationID: Codable, Hashable, Sendable {
  public let kind: WatchSnapshot.ConversationSummary.Kind
  /// The iPhone's id of the contact, channel, or room. Unique across radios.
  public let id: UUID
  /// Fingerprint of a channel's secret; nil for contacts and rooms. The iPhone's id stands for a slot
  /// on the radio, and stays the same when another channel takes the slot. A message written for the
  /// first one must never go out on the second.
  public let channelDigest: String?

  public init(kind: WatchSnapshot.ConversationSummary.Kind, id: UUID, channelDigest: String? = nil) {
    self.kind = kind
    self.id = id
    self.channelDigest = channelDigest
  }
}

public extension WatchSnapshot.ConversationSummary {
  var conversationID: WatchConversationID {
    WatchConversationID(kind: kind, id: id, channelDigest: channelDigest)
  }
}

/// How a conversation stands, as the iPhone tells the watch. When the iPhone cannot tell, it answers
/// with an empty reply instead.
public enum WatchConversationState: WatchConnectivityPayload, Equatable, Sendable {
  case open(WatchConversation)
  /// Deleted, blocked, on another radio, or its slot now holds another channel.
  case gone(WatchConversationID)

  public static let payloadKey = "watchConversation"

  public var id: WatchConversationID {
    switch self {
    case let .open(conversation): conversation.id
    case let .gone(id): id
    }
  }
}

/// A conversation's latest messages.
public struct WatchConversation: Codable, Equatable, Sendable {
  /// Messages sent per conversation. Keeps the payload well under the live message limit.
  public static let maxMessages = 20
  public static let maxQuickMessages = 10

  public let id: WatchConversationID
  public let name: String
  /// Oldest first.
  public let messages: [WatchMessage]
  /// Whether the iPhone takes messages from the watch for it.
  public let canReply: Bool
  /// The user's own quick messages, ready to send.
  public let quickMessages: [String]

  /// Keeps the newest `maxMessages`; callers pass them oldest first.
  public init(
    id: WatchConversationID,
    name: String,
    messages: [WatchMessage],
    canReply: Bool = false,
    quickMessages: [String] = []
  ) {
    self.id = id
    self.name = name
    self.messages = messages.suffix(Self.maxMessages)
    self.canReply = canReply
    self.quickMessages = Array(quickMessages.prefix(Self.maxQuickMessages))
  }
}

/// One message as the watch shows it.
public struct WatchMessage: Codable, Equatable, Identifiable, Sendable {
  /// How far a message sent from the user's radio got.
  public enum Status: String, Codable, Sendable {
    /// In the iPhone's queue, not yet given to the radio.
    case queued
    case sending
    case sent
    case delivered
    case failed
  }

  public let id: UUID
  /// Readable text. Drawings, ringtones, and MECP codes arrive as words.
  public let text: String
  public let date: Date
  /// Who wrote it, when that is not clear from the conversation.
  public let sender: String?
  /// Set only on the user's own messages.
  public let status: Status?

  public init(id: UUID, text: String, date: Date, sender: String? = nil, status: Status? = nil) {
    self.id = id
    self.text = text
    self.date = date
    self.sender = sender
    self.status = status
  }

  public var isOutgoing: Bool {
    status != nil
  }
}
