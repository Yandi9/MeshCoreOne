import Foundation
@testable import MC1
@testable import MC1Services
import Testing

/// The controller with a real folder on disk and an in-memory store. No radio is connected.
@Suite("Device sync controller", .serialized)
@MainActor
struct DeviceSyncControllerTests {
  @Test
  func `sync is off until a folder is chosen`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()

    #expect(!controller.isEnabled)
    await controller.syncBeforeConnecting()
    controller.noteChange(isInForeground: true)
    controller.handleEnterBackground()

    #expect(controller.lastSyncDate == nil)
    #expect(try fixture.syncFiles().isEmpty)
  }

  @Test
  func `choosing a folder saves this device's file and is remembered after a restart`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()

    await controller.useFolder(fixture.folder)

    #expect(controller.isEnabled)
    #expect(controller.problem == nil)
    #expect(controller.lastSyncDate != nil)
    #expect(try fixture.syncFiles().count == 1)

    let restarted = fixture.makeController()
    #expect(restarted.isEnabled)
    #expect(restarted.folderURL?.lastPathComponent == fixture.folder.lastPathComponent)
    #expect(restarted.lastSyncDate != nil)
    await restarted.syncNow()
    #expect(restarted.problem == nil)
    #expect(try fixture.syncFiles().count == 1)

    await restarted.stop()
    #expect(!restarted.isEnabled)
    #expect(try fixture.syncFiles().isEmpty)
    await controller.stop()
  }

  @Test
  func `leaving the app saves this device's file`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()
    await controller.useFolder(fixture.folder)
    for name in try fixture.syncFiles() {
      try FileManager.default.removeItem(at: fixture.folder.appendingPathComponent(name))
    }

    controller.handleEnterBackground()

    let deadline = ContinuousClock.now + .seconds(30)
    while try fixture.syncFiles().isEmpty, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(try fixture.syncFiles().count == 1)
    await controller.stop()
  }

  @Test
  func `a deleted folder is reported and the app still opens`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()
    await controller.useFolder(fixture.folder)
    try FileManager.default.removeItem(at: fixture.folder)

    await controller.syncNow()

    #expect(controller.problem as? DeviceSyncError == .folderUnavailable)
    #expect(!controller.isSyncing)
    #expect(!controller.isPreparing)
    await controller.stop()
  }

  // MARK: - Fixture

  @MainActor
  private struct Fixture {
    let folder: URL
    private let root: URL
    private let suiteName: String
    private let defaults: UserDefaults
    private let manager: ConnectionManager

    init() throws {
      root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
      folder = root.appendingPathComponent("MeshCore One", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      suiteName = "device-sync-controller-\(UUID().uuidString)"
      defaults = try #require(UserDefaults(suiteName: suiteName))
      manager = try ConnectionManager(
        modelContainer: PersistenceStore.createContainer(inMemory: true), defaults: defaults
      )
    }

    func makeController() -> DeviceSyncController {
      DeviceSyncController(
        connectionManager: manager, defaults: defaults, stateURL: root.appendingPathComponent("state.plist")
      )
    }

    func syncFiles() throws -> [String] {
      try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".mc1sync") }
    }

    func cleanUp() {
      try? FileManager.default.removeItem(at: root)
      defaults.removePersistentDomain(forName: suiteName)
    }
  }
}
