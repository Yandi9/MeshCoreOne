import Foundation
@testable import MC1
import MC1WatchShared
import Testing

@Suite("WatchSyncService")
@MainActor
struct WatchSyncServiceTests {
  private final class FakeWatch: WatchSessioning {
    var canDeliver = true
    var isReachable = false
    private(set) var contexts: [WatchSnapshot] = []

    func updateApplicationContext(_ applicationContext: [String: Any]) throws {
      if let snapshot = try WatchSnapshot(payload: applicationContext) {
        contexts.append(snapshot)
      }
    }

    var names: [String?] {
      contexts.map(\.deviceName)
    }
  }

  private final class FakeSource: WatchDataSource {
    var name: String? = "A"
    var isReadable = true
    private(set) var reads = 0

    func makeWatchSnapshot() async throws -> WatchSnapshot {
      reads += 1
      guard isReadable else { throw CocoaError(.fileReadUnknown) }
      return WatchSnapshot(connection: .connected, deviceName: name, conversations: [])
    }
  }

  private let watch = FakeWatch()
  private let source = FakeSource()
  private let clock = TestClock()
  private let service: WatchSyncService

  init() {
    service = WatchSyncService(session: watch, clock: clock)
  }

  /// Waits for the send that is under way and the pause after it.
  private func settle() async throws {
    try await waitUntil { clock.sleeperCount == 1 }
  }

  @Test
  func `nothing is read or sent until a watch has the app`() async throws {
    watch.canDeliver = false
    service.adopt(source: source)
    service.publishNow()
    try await Task.sleep(for: .milliseconds(50))

    #expect(source.reads == 0)
    #expect(watch.contexts.isEmpty)
    #expect(clock.sleeperCount == 0)
  }

  @Test
  func `the first change goes out at once and later ones as one send after the pause`() async throws {
    service.adopt(source: source)
    try await settle()
    #expect(watch.names == ["A"])

    source.name = "B"
    service.setNeedsPublish()
    source.name = "C"
    service.setNeedsPublish()
    clock.advance(by: WatchSyncService.closedAppInterval - .seconds(1))
    try await Task.sleep(for: .milliseconds(50))
    #expect(watch.names == ["A"])

    clock.advance(by: .seconds(1))
    try await waitUntil { watch.names == ["A", "C"] }
  }

  @Test
  func `an open watch app hears of changes sooner`() async throws {
    watch.isReachable = true
    service.adopt(source: source)
    try await settle()

    source.name = "B"
    service.setNeedsPublish()
    clock.advance(by: WatchSyncService.openAppInterval)

    try await waitUntil { watch.names == ["A", "B"] }
  }

  @Test
  func `publishing now cuts the pause short`() async throws {
    service.adopt(source: source)
    try await settle()

    source.name = "B"
    service.publishNow()

    try await waitUntil { watch.names == ["A", "B"] }
    // The run it replaced must not end the new one: the next change still waits its turn.
    try await settle()
    source.name = "C"
    service.setNeedsPublish()
    clock.advance(by: WatchSyncService.closedAppInterval)
    try await waitUntil { watch.names == ["A", "B", "C"] }
  }

  @Test
  func `unchanged content is not sent twice, and an unreadable store sends nothing`() async throws {
    service.adopt(source: source)
    try await settle()
    service.publishNow()
    try await waitUntil { source.reads == 2 }
    try await settle()
    source.isReadable = false
    source.name = "B"
    service.publishNow()
    try await waitUntil { source.reads == 3 }
    try await settle()

    #expect(watch.names == ["A"])
  }

  @Test
  func `a snapshot request is answered with the data as it is now`() async throws {
    service.adopt(source: source)
    source.name = "B"

    let answer = try await WatchSnapshot(payload: service.answer(.snapshot))

    #expect(answer?.deviceName == "B")
  }

  /// The watch heard "connecting" live. When that passes within the pause, the state is again the one
  /// published before, but not the one the watch shows.
  @Test
  func `a passing state told to the watch is corrected even when it matches the last context`() async throws {
    service.adopt(source: source)
    try await settle()
    source.name = "Passing"
    _ = await service.answer(.snapshot)
    source.name = "A"
    service.setNeedsPublish()
    clock.advance(by: WatchSyncService.closedAppInterval)
    try await waitUntil { watch.names == ["A", "A"] }

    // The watch has the context now, so nothing more is due.
    try await settle()
    service.publishNow()
    try await waitUntil { source.reads == 4 }
    try await settle()
    #expect(watch.names == ["A", "A"])
  }

  @Test
  func `a request that cannot be answered gets an empty reply instead of silence`() async {
    #expect(await service.answer(.snapshot).isEmpty)
    service.adopt(source: source)
    #expect(await service.answer(nil).isEmpty)
    source.isReadable = false
    #expect(await service.answer(.snapshot).isEmpty)
  }
}
