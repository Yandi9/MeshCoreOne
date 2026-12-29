import Foundation
import MC1WatchShared
import OSLog
import WatchConnectivity

private let logger = Logger(subsystem: "com.mc1", category: "WatchSyncService")

/// Publishes a `WatchSnapshot` to the paired Apple Watch app through the WatchConnectivity
/// application context, which is latest-wins and reaches the watch even when its app is not running,
/// answers the watch's requests, and keeps the conversation open on the watch up to date.
///
/// One instance lives for the whole process. `MC1App` activates it in `init()` because a request
/// from the watch can launch this app in the background, and such a launch runs only `App.init`.
/// Does no work unless a paired watch has the app installed, so users without a watch pay nothing.
@MainActor
final class WatchSyncService: NSObject {
  /// Pause after each send while the watch app is open. The first change goes out at once, and a
  /// steady stream of changes still reaches the watch at least this often.
  static let openAppInterval: Duration = .seconds(2)
  /// Pause after each send while the watch app is closed. Only the last context before it opens
  /// counts then, so a busy mesh must not wake the watch every few seconds.
  static let closedAppInterval: Duration = .seconds(30)

  private let session: (any WatchSessioning)?
  private let clock: any Clock<Duration>
  private weak var source: (any WatchDataSource)?
  private var publishTask: Task<Void, Never>?
  private var needsPublish = false
  private var lastPublished: WatchSnapshot?
  /// What the watch was told live since `lastPublished`, so it may show that instead.
  private var lastAnswered: WatchSnapshot?
  /// The conversation the watch asked for last. Changes to it are pushed while the watch app is open.
  private var openConversation: WatchConversationID?
  private var lastPushed: WatchConversationState?
  /// Messages from the watch being stored, by id. A repeated request joins the first one.
  private var sends: [UUID: Task<WatchSendResult, Never>] = [:]

  /// Uses the real watch link unless a test passes its own.
  init(
    session: (any WatchSessioning)? = WCSession.isSupported() ? WCSession.default : nil,
    clock: any Clock<Duration> = ContinuousClock()
  ) {
    self.session = session
    self.clock = clock
  }

  func activate() {
    guard WCSession.isSupported() else { return }
    let session = WCSession.default
    session.delegate = self
    session.activate()
  }

  /// Makes `appState` the source of the watch's data. Called wherever `IntentBridge.adopt(_:)` is,
  /// so the before-first-unlock bootstrap state, whose store is a throwaway, never feeds the watch.
  func adopt(_ appState: AppState) {
    appState.watchSyncService = self
    adopt(source: appState)
    appState.observeWatchSnapshotInputs()
  }

  func adopt(source: any WatchDataSource) {
    self.source = source
    setNeedsPublish()
  }

  /// Schedules a send. Cheap to call often. The snapshot is built when the send fires, so it always
  /// reflects the latest data.
  func setNeedsPublish() {
    guard session?.canDeliver == true else { return }
    needsPublish = true
    guard publishTask == nil else { return }
    publishTask = Task { await publishUntilCaughtUp() }
  }

  /// A message moved on in its delivery. Only a conversation open on the watch shows that.
  func messageStatusChanged() {
    guard openConversation != nil else { return }
    setNeedsPublish()
  }

  /// Sends without waiting out the current pause: the watch app just opened, or this app is about to
  /// be suspended with changes the watch has not seen.
  func publishNow() {
    publishTask?.cancel()
    publishTask = nil
    setNeedsPublish()
  }

  /// Answers a request from the watch. An empty reply says that this iPhone cannot tell.
  func answer(_ request: WatchRequest?) async -> [String: Any] {
    guard let request, let source else { return [:] }
    do {
      switch request {
      case .snapshot:
        let snapshot = try await source.makeWatchSnapshot()
        lastAnswered = snapshot
        // The context backs the answer up for the next time the iPhone is out of reach.
        setNeedsPublish()
        return try snapshot.payload()
      case let .conversation(id):
        openConversation = id
        let state = try await conversationState(id, from: source)
        lastPushed = state
        return try state.payload()
      case let .markRead(id, messageID):
        await source.markReadFromWatch(id, through: messageID)
        return [:]
      case let .send(message):
        return try await send(message, through: source).payload()
      }
    } catch {
      logger.error("Failed to answer the watch: \(error.localizedDescription)")
      return [:]
    }
  }

  private func send(_ message: WatchOutgoingMessage, through source: any WatchDataSource) async -> WatchSendResult {
    if let send = sends[message.id] { return await send.value }
    let send = Task { await source.sendFromWatch(message) }
    sends[message.id] = send
    defer { sends[message.id] = nil }
    return await send.value
  }

  private func publishUntilCaughtUp() async {
    while needsPublish, !Task.isCancelled {
      needsPublish = false
      await publish()
      await pushOpenConversation()
      let isWatchAppOpen = session?.isReachable == true
      try? await clock.sleep(for: isWatchAppOpen ? Self.openAppInterval : Self.closedAppInterval)
    }
    // A cancelled run was replaced by `publishNow()`, which owns `publishTask` now.
    if !Task.isCancelled {
      publishTask = nil
    }
  }

  private func publish() async {
    do {
      guard let snapshot = try await source?.makeWatchSnapshot(), !Task.isCancelled,
            let session, session.canDeliver else { return }
      let isShown = lastAnswered == nil || snapshot.hasSameContent(as: lastAnswered)
      guard !isShown || !snapshot.hasSameContent(as: lastPublished) else { return }
      try session.updateApplicationContext(snapshot.payload())
      lastPublished = snapshot
      // An answer built after this snapshot is still what the watch shows.
      if let lastAnswered, lastAnswered.date <= snapshot.date {
        self.lastAnswered = nil
      }
      logger.info("Published watch snapshot with \(snapshot.conversations.count) conversations")
    } catch {
      logger.error("Failed to publish watch snapshot: \(error.localizedDescription)")
    }
  }

  private func pushOpenConversation() async {
    guard let id = openConversation, let session, session.isReachable, let source else { return }
    do {
      let state = try await conversationState(id, from: source)
      guard !Task.isCancelled, id == openConversation, session.isReachable, state != lastPushed else { return }
      try session.push(state.payload())
      lastPushed = state
    } catch {
      logger.error("Failed to push a conversation to the watch: \(error.localizedDescription)")
    }
  }

  private func conversationState(
    _ id: WatchConversationID,
    from source: any WatchDataSource
  ) async throws -> WatchConversationState {
    try await source.watchConversation(id).map { .open($0) } ?? .gone(id)
  }

  private func handleReachabilityChange() {
    guard session?.isReachable == true else {
      openConversation = nil
      return
    }
    publishNow()
  }

  private func handleSessionStateChange() {
    // A reinstalled or newly paired watch starts empty, so the next send must not be skipped.
    lastPublished = nil
    publishNow()
  }

  private nonisolated static func request(from message: [String: Any]) -> WatchRequest? {
    do {
      return try WatchRequest(payload: message)
    } catch {
      // A newer watch app can ask for something this version does not know.
      logger.error("Failed to decode watch request: \(error.localizedDescription)")
      return nil
    }
  }
}

extension WatchSyncService: WCSessionDelegate {
  nonisolated func session(
    _ session: WCSession,
    activationDidCompleteWith activationState: WCSessionActivationState,
    error: (any Error)?
  ) {
    if let error {
      logger.error("WCSession activation failed: \(error.localizedDescription)")
    }
    Task { @MainActor in handleSessionStateChange() }
  }

  nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
    Task { @MainActor in handleSessionStateChange() }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    Task { @MainActor in handleReachabilityChange() }
  }

  nonisolated func session(
    _ session: WCSession,
    didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    let request = Self.request(from: message)
    // WatchConnectivity takes the reply on any thread.
    nonisolated(unsafe) let replyHandler = replyHandler
    Task { @MainActor in
      // The watch usually wakes this app in the background, where a suspension could cut the work off.
      await BackgroundTaskRunner.live.run(named: "AnswerWatch") {
        await replyHandler(answer(request))
      }
    }
  }

  nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

  /// Fires when the user switches to another watch; reactivate to talk to the new one.
  nonisolated func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }
}
