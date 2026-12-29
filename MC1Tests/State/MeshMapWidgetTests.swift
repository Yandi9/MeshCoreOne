import CoreLocation
import Foundation
@testable import MC1
@testable import MC1Services
import Testing

private typealias Position = MeshMapSnapshot.Position
private typealias Node = MeshMapSnapshot.Node

private let home = Position(latitude: 37.7749, longitude: -122.4194)

private func node(
  _ kind: MeshMapSnapshot.NodeKind = .person,
  north degrees: Double,
  lastHeard: Date? = nil
) -> Node {
  Node(
    kind: kind,
    position: Position(latitude: home.latitude + degrees, longitude: home.longitude),
    lastHeard: lastHeard
  )
}

private let snapshotRadioID = UUID()

private func snapshot(own: Position? = home, _ nodes: [Node]) -> MeshMapSnapshot {
  MeshMapSnapshot(
    radioID: snapshotRadioID,
    radioName: "Radio",
    ownPosition: own,
    isPhonePosition: false,
    candidates: nodes
  )
}

// MARK: - Snapshot

@Suite("Mesh Map snapshot")
struct MeshMapSnapshotTests {
  @Test
  func `keeps only the nearest nodes, nearest first`() {
    let candidates = (1...60).map { node(north: Double($0) * 0.01) }.shuffled()

    let result = snapshot(candidates + [node(north: 5)])

    #expect(result.nodes == (1...MeshMapSnapshot.maximumNodes).map { node(north: Double($0) * 0.01) })
    #expect(result.nodesInRange == candidates.count, "counts what the map has no room for, but not what is out of range")
  }

  @Test
  func `leaves out nodes too far away to share a map`() {
    let near = node(north: 0.5)
    #expect(snapshot([node(north: 5), near]).nodes == [near])
    #expect(snapshot([node(north: 5)]).nodes.isEmpty)
  }

  @Test
  func `without a position of its own, keeps the biggest cluster from its center out`() {
    func cluster(_ count: Int, latitude: Double, longitude: Double) -> [Node] {
      (0..<count).map {
        Node(
          kind: .person,
          position: Position(latitude: latitude + Double($0) * 0.01, longitude: longitude),
          lastHeard: nil
        )
      }
    }
    let florida = cluster(10, latitude: 26, longitude: -80)
    let puertoRico = cluster(11, latitude: 18, longitude: -66)
    // Closest to the median latitude and longitude, but on its own.
    let bermuda = cluster(1, latitude: 32, longitude: -64)

    let result = snapshot(own: nil, florida + bermuda + puertoRico)

    #expect(result.nodes.count == puertoRico.count)
    #expect(puertoRico.allSatisfy(result.nodes.contains))
    #expect(result.nodes.first == puertoRico[5])
    #expect(result.nearestRepeaterMeters == nil)
    #expect(snapshot(own: nil, florida + cluster(10, latitude: 18, longitude: -66)).nodes.count == 10)
    #expect(snapshot(own: nil, []).nodes.isEmpty)
  }

  @Test
  func `measures the distance to the nearest repeater`() throws {
    let result = snapshot([node(.repeater, north: 0.2), node(.repeater, north: 0.1), node(north: 0.01)])

    // A tenth of a degree of latitude is 11.12 km.
    let meters = try #require(result.nearestRepeaterMeters)
    #expect(abs(meters - 11120) < 10)
    #expect(snapshot([node(north: 0.01)]).nearestRepeaterMeters == nil)
  }

  @Test
  func `measures the short way across the 180th meridian`() {
    let west = Position(latitude: 0, longitude: 179.95)
    let east = Position(latitude: 0, longitude: -179.95)
    #expect(abs(west.distance(to: east) - 11120) < 10)
  }

  @Test
  func `looks the same after fresh adverts, but not after a node moves or goes quiet`() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let hourAgo = now.addingTimeInterval(-3600)
    let twoDaysAgo = now.addingTimeInterval(-2 * 24 * 3600)
    let old = snapshot([node(north: 0.01, lastHeard: hourAgo)])

    #expect(MeshMapSnapshot.looksSame(old, snapshot([node(north: 0.01, lastHeard: now)]), at: now))
    #expect(MeshMapSnapshot.looksSame(old, snapshot([node(north: 0.010001, lastHeard: hourAgo)]), at: now))
    #expect(!MeshMapSnapshot.looksSame(old, snapshot([node(north: 0.02, lastHeard: hourAgo)]), at: now))
    #expect(!MeshMapSnapshot.looksSame(old, snapshot([node(north: 0.01, lastHeard: twoDaysAgo)]), at: now))
    #expect(!MeshMapSnapshot.looksSame(old, snapshot([node(.repeater, north: 0.01, lastHeard: hourAgo)]), at: now))
    #expect(!MeshMapSnapshot.looksSame(old, snapshot([]), at: now))
    let full = (1...MeshMapSnapshot.maximumNodes).map { node(north: Double($0) * 0.01) }
    #expect(!MeshMapSnapshot.looksSame(snapshot(full), snapshot(full + [node(north: 1)]), at: now))
    #expect(!MeshMapSnapshot.looksSame(old, nil, at: now))
    #expect(MeshMapSnapshot.looksSame(nil, nil, at: now))
  }

  @Test
  func `reads kind, position and last-heard time from a contact`() {
    let contact = ContactDTO(from: Contact(
      radioID: UUID(),
      publicKey: Data(repeating: 1, count: ProtocolLimits.publicKeySize),
      name: "Hilltop",
      typeRawValue: ContactType.repeater.rawValue,
      lastAdvertTimestamp: 1_750_000_000,
      latitude: 37.77491,
      longitude: -122.41942,
      lastHeardTimestamp: 0
    ))

    let result = Node(contact)

    #expect(result == Node(
      kind: .repeater,
      position: home,
      lastHeard: Date(timeIntervalSince1970: 1_749_999_600)
    ), "to the hour")
  }
}

// MARK: - Viewport

@Suite("Mesh Map viewport")
struct MeshMapViewportTests {
  private let size = CGSize(width: 158, height: 128)

  private func isInside(_ point: CGPoint) -> Bool {
    CGRect(origin: .zero, size: size).insetBy(dx: 11.99, dy: 11.99).contains(point)
  }

  @Test
  func `has nothing to show without positions or room`() {
    #expect(MeshMapViewport(fitting: [], in: size) == nil)
    #expect(MeshMapViewport(fitting: [home], in: .zero) == nil)
  }

  @Test(arguments: [1, 3])
  func `centers nodes that share one place and shows the area around them`(count: Int) throws {
    let viewport = try #require(MeshMapViewport(fitting: Array(repeating: home, count: count), in: size))

    let point = viewport.point(for: home)
    let kilometerEast = viewport.point(for: Position(latitude: home.latitude, longitude: home.longitude + 0.01138))

    #expect(abs(point.x - size.width / 2) < 0.01)
    #expect(isInside(point))
    // Two kilometers fill the width between the side margins.
    #expect(abs(kilometerEast.x - point.x - 67) < 0.5)
  }

  @Test
  func `keeps every node clear of the edges and of the map's attribution`() throws {
    let positions = [(0.0, 0.0), (0.3, 0.1), (-0.2, 0.4), (0.1, -0.9)].map {
      Position(latitude: home.latitude + $0.0, longitude: home.longitude + $0.1)
    }
    let viewport = try #require(MeshMapViewport(fitting: positions, in: size))

    let points = positions.map(viewport.point)

    #expect(points.allSatisfy(isInside))
    #expect(points.allSatisfy { $0.y <= size.height - 21.99 })
    #expect(points[1].y < points[0].y, "north is up")
    #expect(points[3].x < points[0].x, "west is left")
  }

  @Test
  func `keeps a mesh across the 180th meridian together`() throws {
    let positions = [179.9, -179.9, 179.8].map { Position(latitude: -17, longitude: $0) }
    let viewport = try #require(MeshMapViewport(fitting: positions, in: size))

    let points = positions.map(viewport.point)

    #expect(points.allSatisfy(isInside))
    #expect(points[2].x < points[0].x)
    #expect(points[0].x < points[1].x)
    #expect((0..<1).contains(viewport.worldRect.minX))
    #expect(viewport.worldRect.width < 0.01)
  }
}

// MARK: - Store

@Suite("Mesh Map store")
struct MeshMapSnapshotStoreTests {
  @Test
  func `reads back what it wrote until it is cleared`() throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = MeshMapSnapshotStore(directory: directory)
    let saved = snapshot([node(.repeater, north: 0.01, lastHeard: Date(timeIntervalSince1970: 1_750_000_000))])

    #expect(store.read() == nil)
    try store.write(nil)
    for _ in 0..<2 {
      try store.write(saved)
      #expect(store.read() == saved)
      let file = try #require(FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.isExcludedFromBackupKey]
      ).first)
      #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
    try store.write(nil)
    #expect(store.read() == nil)
  }

  @Test
  func `does not exist without an App Group`() {
    #expect(MeshMapSnapshotStore(groupIdentifier: nil) == nil)
  }
}

// MARK: - Updater

@Suite("Mesh Map widget updater")
@MainActor
struct MeshMapWidgetUpdaterTests {
  @MainActor
  private final class Fixture {
    let clock = TestClock()
    let store: MeshMapSnapshotStore
    var current: MeshMapSnapshot? = snapshot([node(north: 0.01)])
    var error: (any Error)?
    var isInForeground = true
    private(set) var replaced: MeshMapSnapshot?
    private(set) var snapshotCount = 0
    private(set) var reloadCount = 0
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      store = MeshMapSnapshotStore(directory: directory)
    }

    func makeUpdater() -> MeshMapWidgetUpdater {
      MeshMapWidgetUpdater(
        store: store,
        clock: clock,
        isInForeground: { self.isInForeground },
        makeSnapshot: { published in
          self.replaced = published
          self.snapshotCount += 1
          if let error = self.error { throw error }
          return self.current
        },
        reloadWidget: { self.reloadCount += 1 }
      )
    }

    /// Waits for the updater to park for `duration`, then lets that time pass.
    func pass(_ duration: Duration) async throws {
      try await waitUntil("updater should wait \(duration)") { self.clock.nextSleepDuration == duration }
      clock.advance(by: duration)
    }

    func removeFiles() {
      try? FileManager.default.removeItem(at: directory)
    }
  }

  @Test
  func `gathers a burst into one update, then waits out the interval`() async throws {
    let fixture = try Fixture()
    defer { fixture.removeFiles() }
    let updater = fixture.makeUpdater()

    for _ in 0..<20 {
      updater.setNeedsUpdate()
    }
    try await fixture.pass(MeshMapWidgetUpdater.gatheringDelay)
    try await waitUntil { fixture.clock.nextSleepDuration == MeshMapWidgetUpdater.foregroundInterval }
    #expect(fixture.reloadCount == 1)
    #expect(fixture.store.read() == fixture.current)

    fixture.current = snapshot([node(north: 0.02)])
    fixture.isInForeground = false
    updater.setNeedsUpdate()
    #expect(fixture.snapshotCount == 1)

    try await fixture.pass(MeshMapWidgetUpdater.foregroundInterval)
    try await waitUntil { fixture.clock.nextSleepDuration == MeshMapWidgetUpdater.backgroundInterval }
    #expect(fixture.reloadCount == 2)
    #expect(fixture.store.read() == fixture.current)
  }

  @Test
  func `reloads the widget only when it would look different`() async throws {
    let fixture = try Fixture()
    defer { fixture.removeFiles() }

    await fixture.makeUpdater().updateNow()
    #expect(fixture.reloadCount == 1)

    // A new launch starts from what the last one saved.
    let relaunched = fixture.makeUpdater()
    await relaunched.updateNow()
    #expect(fixture.replaced == fixture.current)
    #expect(fixture.reloadCount == 1)

    fixture.current = snapshot([node(north: 0.02)])
    await relaunched.updateNow()
    #expect(fixture.reloadCount == 2)
  }

  @Test
  func `saves later last-heard times without a reload, so active nodes don't dim early`() async throws {
    let fixture = try Fixture()
    defer { fixture.removeFiles() }
    let updater = fixture.makeUpdater()
    fixture.current = snapshot([node(north: 0.01, lastHeard: .now.addingTimeInterval(-20 * 3600))])
    await updater.updateNow()

    fixture.current = snapshot([node(north: 0.01, lastHeard: .now)])
    await updater.updateNow()

    #expect(fixture.store.read() == fixture.current)
    #expect(fixture.reloadCount == 1)
  }

  @Test
  func `clears the widget with the radio, but keeps it when reading fails`() async throws {
    let fixture = try Fixture()
    defer { fixture.removeFiles() }
    let updater = fixture.makeUpdater()
    await updater.updateNow()

    fixture.error = CancellationError()
    await updater.updateNow()
    #expect(fixture.store.read() == fixture.current)

    fixture.error = nil
    fixture.current = nil
    await updater.updateNow()
    #expect(fixture.store.read() == nil)
    #expect(fixture.reloadCount == 2)
  }
}

// MARK: - App

@Suite("Mesh Map widget data from the app", .timeLimit(.minutes(1)))
@MainActor
struct MeshMapWidgetAppTests {
  @MainActor
  private final class Fixture {
    let appState: AppState
    let radioID = UUID()
    let clock = TestClock()
    let store: MeshMapSnapshotStore
    private let isolatedDefaults = IsolatedUserDefaults()
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    var persistenceStore: PersistenceStore {
      appState.connectionManager.persistenceStore
    }

    init() throws {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      store = MeshMapSnapshotStore(directory: directory)
      appState = try AppState(
        modelContainer: PersistenceStore.createContainer(inMemory: true),
        isPlaceholder: true,
        defaults: isolatedDefaults.defaults
      )
      appState.scenePhaseOverride = .active
      appState.setBLELifecycleOverridesForTesting(enterBackground: {}, becomeActive: {})
    }

    func device(name: String = "Radio", at position: Position?) -> DeviceDTO {
      DeviceDTO(from: Device(
        radioID: radioID,
        publicKey: Data(repeating: 1, count: ProtocolLimits.publicKeySize),
        nodeName: name,
        latitude: position?.latitude ?? 0,
        longitude: position?.longitude ?? 0
      ))
    }

    /// Remembers a radio that isn't connected, as after a launch.
    func rememberRadio(at position: Position?) async throws {
      let device = device(at: position)
      try await persistenceStore.saveDevice(device)
      appState.connectionManager.persistConnection(deviceID: device.id, radioID: radioID, deviceName: device.nodeName)
    }

    func saveContact(
      _ byte: UInt8,
      at position: Position?,
      radioID: UUID? = nil,
      isBlocked: Bool = false
    ) async throws {
      try await persistenceStore.saveContact(ContactDTO(from: Contact(
        radioID: radioID ?? self.radioID,
        publicKey: Data(repeating: byte, count: ProtocolLimits.publicKeySize),
        name: "Node \(byte)",
        typeRawValue: ContactType.repeater.rawValue,
        latitude: position?.latitude ?? 0,
        longitude: position?.longitude ?? 0,
        lastHeardTimestamp: 0,
        isBlocked: isBlocked
      )))
    }

    func receiveFix(at position: Position) async throws {
      appState.locationService.locationManager(
        CLLocationManager(),
        didUpdateLocations: [CLLocation(latitude: position.latitude, longitude: position.longitude)]
      )
      try await waitUntil("fix should arrive") { self.appState.locationService.currentLocation != nil }
    }

    /// Starts updates and waits for the first, with one contact.
    func startUpdates() async throws {
      try await rememberRadio(at: nil)
      try await saveContact(1, at: node(north: 0.01).position)
      appState.startMeshMapWidgetUpdates(store: store, clock: clock)
      try await expectSaved { $0.nodesInRange == 1 }
    }

    /// Lets the updater's waits pass until it has saved what `matches` looks for.
    func expectSaved(_ matches: @escaping (MeshMapSnapshot) -> Bool) async throws {
      try await waitUntil(timeout: .seconds(3), "widget data should be saved") {
        self.clock.advanceToNextSleep()
        return self.store.read().map(matches) ?? false
      }
    }

    func stop() {
      appState.shutdown()
      try? FileManager.default.removeItem(at: directory)
    }
  }

  @Test
  func `holds the radio's unblocked contacts`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    let visible = node(.repeater, north: 0.01)
    try await fixture.rememberRadio(at: home)
    try await fixture.saveContact(1, at: visible.position)
    try await fixture.saveContact(2, at: node(north: 0.02).position, isBlocked: true)
    try await fixture.saveContact(3, at: node(north: 0.03).position, radioID: UUID())

    let result = try #require(await fixture.appState.makeMeshMapSnapshot(replacing: nil))

    #expect(result.nodes == [visible])
    #expect(result.radioID == fixture.radioID)
    #expect(result.radioName == "Radio")
    #expect(result.ownPosition == home)
  }

  @Test
  func `leaves out contacts without a location when the radio has none either`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.rememberRadio(at: nil)
    try await fixture.saveContact(1, at: nil)

    let result = try #require(await fixture.appState.makeMeshMapSnapshot(replacing: nil))

    #expect(result.nodes.isEmpty, "zero coordinates mean no location, not a place in the Atlantic")
  }

  @Test
  func `is empty without a radio`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    #expect(try await fixture.appState.makeMeshMapSnapshot(replacing: nil) == nil)
  }

  @Test
  func `takes the connected radio's details over the saved ones`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.rememberRadio(at: nil)
    fixture.appState.connectionManager.setTestState(connectedDevice: fixture.device(name: "Renamed", at: home))

    let result = try #require(await fixture.appState.makeMeshMapSnapshot(replacing: nil))

    #expect(result.radioName == "Renamed")
    #expect(result.ownPosition == home)
  }

  @Test
  func `prefers the radio's position to the phone's`() async throws {
    let phone = node(north: 1).position
    let located = try Fixture()
    defer { located.stop() }
    try await located.rememberRadio(at: home)
    try await located.receiveFix(at: phone)
    let unlocated = try Fixture()
    defer { unlocated.stop() }
    try await unlocated.rememberRadio(at: nil)
    try await unlocated.receiveFix(at: phone)

    let fromRadio = try #require(await located.appState.makeMeshMapSnapshot(replacing: nil))
    let fromPhone = try #require(await unlocated.appState.makeMeshMapSnapshot(replacing: nil))

    #expect(fromRadio.ownPosition == home)
    #expect(!fromRadio.isPhonePosition)
    #expect(fromPhone.ownPosition == phone)
    #expect(fromPhone.isPhonePosition)
  }

  @Test
  func `keeps the phone's saved position until the next fix`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.rememberRadio(at: nil)
    func saved(radioID: UUID, isPhonePosition: Bool) -> MeshMapSnapshot {
      MeshMapSnapshot(
        radioID: radioID, radioName: "Radio", ownPosition: home, isPhonePosition: isPhonePosition, candidates: []
      )
    }
    func position(replacing published: MeshMapSnapshot) async throws -> Position? {
      try await fixture.appState.makeMeshMapSnapshot(replacing: published)?.ownPosition
    }
    let phonePosition = saved(radioID: fixture.radioID, isPhonePosition: true)

    #expect(try await position(replacing: phonePosition) == home)
    #expect(try await position(replacing: saved(radioID: UUID(), isPhonePosition: true)) == nil)
    #expect(
      try await position(replacing: saved(radioID: fixture.radioID, isPhonePosition: false)) == nil,
      "a position removed from the radio should leave the widget"
    )

    let fix = node(north: 1).position
    try await fixture.receiveFix(at: fix)
    #expect(try await position(replacing: phonePosition) == fix)
  }

  @Test
  func `drops the phone's saved position when location access is off`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.rememberRadio(at: nil)
    let published = MeshMapSnapshot(
      radioID: fixture.radioID, radioName: "Radio", ownPosition: home, isPhonePosition: true, candidates: []
    )
    fixture.appState.locationService.handleAuthorizationChange(.denied)

    #expect(try await fixture.appState.makeMeshMapSnapshot(replacing: published)?.ownPosition == nil)
  }

  @Test
  func `a contact change reaches the widget`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.startUpdates()

    try await fixture.saveContact(2, at: node(north: 0.02).position)
    fixture.appState.noteContactsChanged()

    try await fixture.expectSaved { $0.nodesInRange == 2 }
  }

  @Test
  func `a connection change reaches the widget`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.startUpdates()

    try await fixture.saveContact(2, at: node(north: 0.02).position)
    fixture.appState.bumpServicesVersion()

    try await fixture.expectSaved { $0.nodesInRange == 2 }
  }

  @Test
  func `a location fix reaches the widget`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.startUpdates()

    try await fixture.receiveFix(at: home)

    try await fixture.expectSaved { $0.ownPosition == home }
  }

  @Test
  func `leaving the app updates the widget at once`() async throws {
    let fixture = try Fixture()
    defer { fixture.stop() }
    try await fixture.startUpdates()

    try await fixture.saveContact(2, at: node(north: 0.02).position)
    fixture.appState.handleEnterBackground()

    // The clock stands still, so only an update that doesn't wait can save this.
    try await waitUntil(timeout: .seconds(3), "update should not wait") {
      fixture.store.read()?.nodesInRange == 2
    }
  }
}
