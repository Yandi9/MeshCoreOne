import MC1WatchShared
import os
import WatchConnectivity

private let logger = Logger(subsystem: "com.mc1", category: "PhoneLink")

extension PhoneLink: WCSessionDelegate {
  func activate() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  nonisolated func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: (any Error)?
  ) {
    if let error {
      logger.error("WCSession activation failed: \(error.localizedDescription)")
    }
    logger.info("Watch session: activated=\(activationState == .activated), companionAppInstalled=\(session.isCompanionAppInstalled)")
    receiveContext(session.receivedApplicationContext)
    let isReachable = session.isReachable
    Task { @MainActor in phoneReachabilityDidChange(isReachable) }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    let isReachable = session.isReachable
    Task { @MainActor in phoneReachabilityDidChange(isReachable) }
  }

  nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    receiveContext(applicationContext)
  }

  private nonisolated func receiveContext(_ context: [String: Any]) {
    guard let snapshot: WatchSnapshot = Self.decode(context) else { return }
    Task { @MainActor in receivedContext(snapshot) }
  }

  /// Decodes off the main actor so only Sendable values cross over.
  private nonisolated static func decode<Payload: WatchConnectivityPayload>(_ payload: [String: Any]) -> Payload? {
    do {
      return try Payload(payload: payload)
    } catch {
      logger.error("Failed to decode iPhone payload: \(error.localizedDescription)")
      return nil
    }
  }
}
