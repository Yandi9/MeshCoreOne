import Foundation
@testable import MC1
@testable import MC1Services
import MC1WatchShared
import MeshCore
import Testing

@Suite("Watch snapshot from AppState")
@MainActor
struct AppStateWatchSyncTests {
  private final class FakeWatch: WatchSessioning {
    let canDeliver = true
    let isReachable = false
    private(set) var contexts: [WatchSnapshot] = []

    func push(_ message: [String: Any]) {}

    func updateApplicationContext(_ applicationContext: [String: Any]) throws {
      if let snapshot = try WatchSnapshot(payload: applicationContext) {
        contexts.append(snapshot)
      }
    }
  }

  private static let radioID = UUID()
  private let isolated = IsolatedUserDefaults()

  private func makeAppState() throws -> (AppState, ServiceContainer) {
    let appState = try AppState(
      modelContainer: PersistenceStore.createContainer(inMemory: true),
      isPlaceholder: true,
      defaults: isolated.defaults
    )
    let services = ServiceContainer(
      session: MeshCoreSession(transport: MockTransport()),
      dataStore: appState.connectionManager.persistenceStore,
      radioID: Self.radioID
    )
    let device = makeDevice()
    appState.connectionManager.persistConnection(deviceID: device.id, radioID: device.radioID, deviceName: device.nodeName)
    appState.connectionManager.setTestState(connectionState: .ready, services: services, connectedDevice: device)
    return (appState, services)
  }

  private func makeDevice(radioID: UUID = Self.radioID, name: String = "Base Camp") -> DeviceDTO {
    DeviceDTO(from: Device(radioID: radioID, publicKey: Data(repeating: 0x01, count: 32), nodeName: name))
  }

  private func makeContact(
    radioID: UUID = Self.radioID,
    name: String,
    type: ContactType = .chat,
    isBlocked: Bool = false,
    isPinned: Bool = false,
    messageAge: TimeInterval = 0
  ) -> ContactDTO {
    ContactDTO(
      id: UUID(), radioID: radioID, publicKey: Data((0..<32).map { _ in UInt8.random(in: 0...255) }), name: name,
      typeRawValue: type.rawValue, flags: 0, outPathLength: 0, outPath: Data(),
      lastAdvertTimestamp: 0, latitude: 0, longitude: 0, lastModified: 0, lastHeardTimestamp: nil,
      nickname: nil, isBlocked: isBlocked, isMuted: false, isFavorite: false, isPinned: isPinned,
      lastMessageDate: Date(timeIntervalSince1970: 1_700_000_000 - messageAge), unreadCount: 0
    )
  }

  @Test
  func `shows the Chats list's rows in its order`() async throws {
    let (appState, services) = try makeAppState()
    defer { appState.shutdown(); Task { await services.tearDown() } }
    for contact in [
      makeContact(name: "Older", messageAge: 60),
      makeContact(name: "Newer", messageAge: 10),
      makeContact(name: "Pinned", isPinned: true, messageAge: 900),
      makeContact(name: "Blocked", isBlocked: true),
      makeContact(name: "Weather", type: .sensor)
    ] {
      try await services.dataStore.saveContact(contact)
    }

    let snapshot = try await appState.makeWatchSnapshot()

    #expect(snapshot.conversations.map(\.name) == ["Pinned", "Newer", "Older"])
    #expect(snapshot.connection == .connected)
    #expect(snapshot.deviceName == "Base Camp")
  }

  @Test(arguments: [
    (DeviceConnectionState.disconnected, WatchSnapshot.Connection.disconnected),
    (.connecting, .connecting), (.connected, .connecting), (.syncing, .connected), (.ready, .connected)
  ])
  func `shows a radio as connected only once it takes messages`(
    state: DeviceConnectionState,
    shown: WatchSnapshot.Connection
  ) async throws {
    let (appState, services) = try makeAppState()
    defer { appState.shutdown(); Task { await services.tearDown() } }
    appState.connectionManager.setTestState(connectionState: state)

    let snapshot = try await appState.makeWatchSnapshot()

    #expect(snapshot.connection == shown)
    #expect((snapshot.deviceName != nil) == (shown == .connected))
  }

  /// The radio can change at any point of the reads, so this tries many.
  @Test
  func `a switch of radio during the reads never mixes two radios`() async throws {
    let (appState, services) = try makeAppState()
    defer { appState.shutdown(); Task { await services.tearDown() } }
    let otherRadioID = UUID()
    try await services.dataStore.saveContact(makeContact(name: "Alice"))
    try await services.dataStore.saveContact(makeContact(radioID: otherRadioID, name: "Bob"))

    for attempt in 0..<300 {
      appState.connectionManager.setTestState(connectedDevice: makeDevice(name: "Base Camp"))
      let building = Task { try await appState.makeWatchSnapshot() }
      for _ in 0..<(attempt % 4) {
        await Task.yield()
      }
      appState.connectionManager.setTestState(connectedDevice: makeDevice(radioID: otherRadioID, name: "Summit"))

      let snapshot = try await building.value
      #expect(snapshot.conversations.map(\.name) == [snapshot.deviceName == "Summit" ? "Bob" : "Alice"])
    }
  }

  /// The watch is used while the phone app is in the background, when the view versions stand still.
  @Test
  func `changes in the background reach the watch although the view versions wait`() async throws {
    let (appState, services) = try makeAppState()
    defer { appState.shutdown(); Task { await services.tearDown() } }
    appState.scenePhaseOverride = .background
    let watch = FakeWatch()
    let clock = TestClock()
    let service = WatchSyncService(session: watch, clock: clock)
    service.adopt(appState)
    try await waitUntil { watch.contexts.count == 1 && clock.sleeperCount == 1 }
    let versions = [appState.conversationsVersion, appState.contactsVersion]

    let alice = makeContact(name: "Alice")
    try await services.dataStore.saveContact(alice)
    appState.refreshConversations()
    clock.advance(by: WatchSyncService.closedAppInterval)
    try await waitUntil { watch.contexts.last?.conversations.map(\.name) == ["Alice"] && clock.sleeperCount == 1 }

    try await services.dataStore.deleteContact(id: alice.id)
    appState.noteContactsChanged()
    clock.advance(by: WatchSyncService.closedAppInterval)
    try await waitUntil { watch.contexts.last?.conversations.isEmpty == true }

    #expect([appState.conversationsVersion, appState.contactsVersion] == versions)
  }

  @Test
  func `a rename of the radio and its loss reach the watch`() async throws {
    let (appState, services) = try makeAppState()
    defer { appState.shutdown(); Task { await services.tearDown() } }
    let watch = FakeWatch()
    let clock = TestClock()
    let service = WatchSyncService(session: watch, clock: clock)
    service.adopt(appState)
    try await waitUntil { watch.contexts.count == 1 && clock.sleeperCount == 1 }

    appState.connectionManager.setTestState(connectedDevice: makeDevice(name: "Summit"))
    try await waitUntil { appState.connectedDevice?.nodeName == "Summit" }
    try await Task.sleep(for: .milliseconds(50))
    clock.advance(by: WatchSyncService.closedAppInterval)
    try await waitUntil { watch.contexts.last?.deviceName == "Summit" && clock.sleeperCount == 1 }

    appState.connectionManager.setTestState(connectionState: .disconnected)
    try await Task.sleep(for: .milliseconds(50))
    clock.advance(by: WatchSyncService.closedAppInterval)
    try await waitUntil { watch.contexts.last?.connection == .disconnected }
    #expect(watch.contexts.last?.deviceName == nil)
  }

  /// Without a radio the Chats list changes the store without telling `AppState`.
  @Test
  func `putting the phone away sends the list as it is`() async throws {
    let (appState, services) = try makeAppState()
    defer { appState.shutdown(); Task { await services.tearDown() } }
    let watch = FakeWatch()
    let clock = TestClock()
    let service = WatchSyncService(session: watch, clock: clock)
    service.adopt(appState)
    try await waitUntil { watch.contexts.count == 1 && clock.sleeperCount == 1 }

    try await services.dataStore.saveContact(makeContact(name: "Alice"))
    appState.handleEnterBackground()

    try await waitUntil { watch.contexts.last?.conversations.map(\.name) == ["Alice"] }
  }
}
