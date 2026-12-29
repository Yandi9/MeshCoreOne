import Foundation

/// Latest-wins summary the iPhone app publishes to its Apple Watch app.
///
/// Carried in a WatchConnectivity application context, so it stays a small payload and holds only
/// what the watch shows.
public struct WatchSnapshot: WatchConnectivityPayload, Equatable, Sendable {
  /// Radio link state as the watch shows it.
  public enum Connection: String, Codable, Sendable {
    case connected
    case connecting
    case disconnected
  }

  /// One chat-list row.
  public struct ConversationSummary: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
      case direct
      case channel
      case room
    }

    public let id: UUID
    public let kind: Kind
    public let name: String
    public let lastMessageDate: Date?
    public let unreadCount: Int
    public let unreadMentionCount: Int
    public let notificationLevel: WatchNotificationLevel
    /// See `WatchConversationID.channelDigest`.
    public let channelDigest: String?

    public init(
      id: UUID,
      kind: Kind,
      name: String,
      lastMessageDate: Date?,
      unreadCount: Int,
      unreadMentionCount: Int = 0,
      notificationLevel: WatchNotificationLevel = .all,
      channelDigest: String? = nil
    ) {
      self.id = id
      self.kind = kind
      self.name = name
      self.lastMessageDate = lastMessageDate
      self.unreadCount = unreadCount
      self.unreadMentionCount = unreadMentionCount
      self.notificationLevel = notificationLevel
      self.channelDigest = channelDigest
    }

    public var isMuted: Bool {
      notificationLevel == .muted
    }

    public var hasUnread: Bool {
      unreadCount > 0 || unreadMentionCount > 0
    }
  }

  /// Rows sent to the watch. Keeps the payload well under the application context limit.
  public static let maxConversations = 20

  public static let payloadKey = "watchSnapshot"

  /// When the iPhone built this. The watch may show it hours later, so it says how old it is.
  public var date: Date
  public var connection: Connection
  public var deviceName: String?
  public var conversations: [ConversationSummary]

  /// Truncates `conversations` to `maxConversations`; callers pass them already sorted.
  public init(
    date: Date = .now,
    connection: Connection,
    deviceName: String?,
    conversations: [ConversationSummary]
  ) {
    self.date = date
    self.connection = connection
    self.deviceName = deviceName
    self.conversations = Array(conversations.prefix(Self.maxConversations))
  }

  /// Whether both show the same thing, whenever they were built. Lets the publisher skip a
  /// redundant send.
  public func hasSameContent(as other: WatchSnapshot?) -> Bool {
    guard var other else { return false }
    other.date = date
    return self == other
  }
}
