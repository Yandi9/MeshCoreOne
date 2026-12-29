import Foundation

/// A request the watch app sends to the iPhone app as a live WatchConnectivity message, which
/// wakes the iPhone app in the background. The answer comes back in the message's reply.
public enum WatchRequest: WatchConnectivityPayload, Equatable, Sendable {
  /// Answered with the current `WatchSnapshot`.
  case snapshot

  public static let payloadKey = "watchRequest"
}
