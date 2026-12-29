import WatchConnectivity

/// The part of `WCSession` that `PhoneLink` asks through, so tests can stand in for an iPhone.
@MainActor
protocol PhoneSessioning: AnyObject {
  /// Whether a message sent now can reach the iPhone app, which it wakes in the background.
  var canReachPhone: Bool { get }
  func sendMessage(
    _ message: [String: Any],
    replyHandler: (([String: Any]) -> Void)?,
    errorHandler: ((any Error) -> Void)?
  )
}

extension WCSession: PhoneSessioning {
  var canReachPhone: Bool {
    activationState == .activated && isReachable
  }
}
