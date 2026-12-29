import OSLog
import WatchConnectivity

private let logger = Logger(subsystem: "com.mc1", category: "WatchSessioning")

/// The part of `WCSession` that `WatchSyncService` sends through, so tests can stand in for a watch.
@MainActor
protocol WatchSessioning: AnyObject {
  /// Whether a paired watch has the app installed and the session can deliver to it.
  var canDeliver: Bool { get }
  /// Whether the watch app is open.
  var isReachable: Bool { get }
  func updateApplicationContext(_ applicationContext: [String: Any]) throws
  /// Sends to the open watch app at once, without waiting for an answer.
  func push(_ message: [String: Any])
}

extension WCSession: WatchSessioning {
  var canDeliver: Bool {
    activationState == .activated && isPaired && isWatchAppInstalled
  }

  func push(_ message: [String: Any]) {
    // Called on WatchConnectivity's own queue, so the handler may not inherit the main actor.
    sendMessage(message, replyHandler: nil) { @Sendable error in
      logger.error("Failed to push to the watch: \(error.localizedDescription)")
    }
  }
}
