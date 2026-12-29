import WatchConnectivity

/// The part of `WCSession` that `WatchSyncService` sends through, so tests can stand in for a watch.
@MainActor
protocol WatchSessioning: AnyObject {
  /// Whether a paired watch has the app installed and the session can deliver to it.
  var canDeliver: Bool { get }
  /// Whether the watch app is open.
  var isReachable: Bool { get }
  func updateApplicationContext(_ applicationContext: [String: Any]) throws
}

extension WCSession: WatchSessioning {
  var canDeliver: Bool {
    activationState == .activated && isPaired && isWatchAppInstalled
  }
}
