import Foundation

/// A request the watch app sends to the iPhone app as a live WatchConnectivity message, which
/// wakes the iPhone app in the background. The answer comes back in the message's reply.
public enum WatchRequest: WatchConnectivityPayload, Equatable, Sendable {
  /// Answered with the current `WatchSnapshot`.
  case snapshot
  /// Answered with a `WatchConversationState`. While the watch app stays open, the iPhone also sends
  /// it again whenever it changes.
  case conversation(WatchConversationID)
  /// The user has seen the conversation up to this message. Answered with an empty reply.
  case markRead(WatchConversationID, through: UUID)
  /// Answered with a `WatchSendResult`. Safe to repeat with the same message.
  case send(WatchOutgoingMessage)

  public static let payloadKey = "watchRequest"
}
