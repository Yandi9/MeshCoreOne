import Foundation
@testable import MC1
@testable import MC1Services
import SwiftData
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
    #expect(!controller.isEnabled)
    #expect(controller.leftovers.count == 1)
  }

  @Test
  func `stopping stays on and says so when the file cannot be removed`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()
    await controller.useFolder(fixture.folder)

    try fixture.setWritable(false)
    await controller.stop()
    #expect(controller.isEnabled)
    #expect(controller.problem as? DeviceSyncError == .fileNotRemoved)
    #expect(try fixture.syncFiles().count == 1)

    try fixture.setWritable(true)
    await controller.stop()
    #expect(!controller.isEnabled)
    #expect(controller.problem == nil)
    #expect(try fixture.syncFiles().isEmpty)
  }

  @Test
  func `choosing another folder takes this device's file out of the old one`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()
    await controller.useFolder(fixture.folder)

    await controller.useFolder(fixture.otherFolder)
    #expect(controller.leftovers.isEmpty)
    #expect(try fixture.syncFiles().isEmpty)
    #expect(try fixture.syncFiles(in: fixture.otherFolder).count == 1)

    // Moved in Files, then chosen again: the file moved along, so nothing was left behind.
    let moved = fixture.otherFolder.appendingPathExtension("moved")
    try FileManager.default.moveItem(at: fixture.otherFolder, to: moved)
    await controller.useFolder(moved)
    #expect(controller.leftovers.isEmpty)
    #expect(try fixture.syncFiles(in: moved).count == 1)

    try FileManager.default.removeItem(at: moved)
    await controller.useFolder(fixture.folder)
    #expect(controller.leftovers.count == 1)
    #expect(try fixture.syncFiles().count == 1)
    controller.hideLeftoverWarning()
    #expect(fixture.makeController().leftovers.isEmpty)
    await controller.stop()
  }

  @Test
  func `the warning about a file left behind stays until the file is gone`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let controller = fixture.makeController()
    await controller.useFolder(fixture.folder)
    try fixture.setWritable(false)
    await controller.useFolder(fixture.otherFolder)

    await controller.syncNow()
    #expect(controller.problem == nil)
    #expect(controller.leftovers.count == 1)
    let restarted = fixture.makeController()
    await restarted.checkLeftovers()
    #expect(restarted.leftovers.count == 1)

    try fixture.setWritable(true)
    await restarted.checkLeftovers()
    #expect(restarted.leftovers.isEmpty)
    #expect(try fixture.syncFiles().isEmpty)
    #expect(try fixture.syncFiles(in: fixture.otherFolder).count == 1)
    await restarted.stop()
  }

  @Test
  func `erasing the only radio sticks when the app restarts before the next sync`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    _ = try await fixture.saveFileFromAnotherDevice()
    let controller = fixture.makeController()
    await controller.useFolder(fixture.folder)
    let store = fixture.manager.persistenceStore
    let device = try #require(try await store.fetchAllDevices().first)

    try await store.deleteDeviceAndData(id: device.id)
    // The store tells the controller on the main actor.
    try await waitUntil { fixture.hasErasedRadio }
    let restarted = fixture.makeController(afterRestart: true)
    await restarted.syncNow()
    await restarted.syncNow()

    #expect(try await store.fetchAllDevices().isEmpty)
    #expect(!fixture.hasErasedRadio)
    await restarted.stop()
  }

  @Test
  func `messages wait while a radio is still connecting`() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanUp() }
    let messageCount = try await fixture.saveFileFromAnotherDevice()
    let controller = fixture.makeController()
    fixture.manager.setTestState(connectionState: .connecting)

    await controller.useFolder(fixture.folder)
    #expect(controller.hasWaitingMessages)
    #expect(try await fixture.manager.persistenceStore.fetchAllMessagesForBackup().isEmpty)

    fixture.manager.setTestState(connectionState: .disconnected)
    await controller.syncNow()
    #expect(try await fixture.manager.persistenceStore.fetchAllMessagesForBackup().count == messageCount)
    await controller.stop()
  }

  // MARK: - Fixture

  @MainActor
  private struct Fixture {
    let folder: URL
    let otherFolder: URL
    let manager: ConnectionManager
    private let root: URL
    private let suiteName: String
    private let defaults: UserDefaults
    private let container: ModelContainer

    init() throws {
      root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
      folder = root.appendingPathComponent("MeshCore One", isDirectory: true)
      otherFolder = root.appendingPathComponent("Other", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
      suiteName = "device-sync-controller-\(UUID().uuidString)"
      defaults = try #require(UserDefaults(suiteName: suiteName))
      container = try PersistenceStore.createContainer(inMemory: true)
      manager = ConnectionManager(modelContainer: container, defaults: defaults)
    }

    /// - Parameter afterRestart: Uses a new store object, which knows nothing of what happened before.
    func makeController(afterRestart: Bool = false) -> DeviceSyncController {
      DeviceSyncController(
        connectionManager: afterRestart ? ConnectionManager(modelContainer: container, defaults: defaults) : manager,
        defaults: defaults, stateURL: root.appendingPathComponent("state.plist")
      )
    }

    var hasErasedRadio: Bool {
      defaults.stringArray(forKey: AppStorageKey.deviceSyncErasedRadios.rawValue)?.isEmpty == false
    }

    func syncFiles(in directory: URL? = nil) throws -> [String] {
      try FileManager.default.contentsOfDirectory(atPath: (directory ?? folder).path).filter { $0.hasSuffix(".mc1sync") }
    }

    /// A folder that cannot be written to does not let go of its files either.
    func setWritable(_ isWritable: Bool) throws {
      try FileManager.default.setAttributes([.posixPermissions: isWritable ? 0o755 : 0o555], ofItemAtPath: folder.path)
    }

    /// - Returns: How many messages the other device has.
    func saveFileFromAnotherDevice() async throws -> Int {
      let store = try PersistenceStore(modelContainer: PersistenceStore.createContainer(inMemory: true))
      let index = MockDataProvider.bayAreaChannelIndex
      let messages = MockDataProvider.channelMessages(for: index)
      try await store.saveDevice(MockDataProvider.simulatorDevice)
      try await store.saveChannel(#require(MockDataProvider.channels.first { $0.index == index }))
      for message in messages {
        try await store.saveMessage(message)
      }
      let engine = DeviceSyncEngine(
        persistenceStore: store, storage: DeviceSyncFolder(url: folder, timeoutSeconds: 20),
        stateURL: root.appendingPathComponent("other-state.plist"), deviceName: "iPhone", vendorID: UUID()
      )
      _ = try await engine.sync { .nothing }
      return messages.count
    }

    func cleanUp() {
      try? setWritable(true)
      try? FileManager.default.removeItem(at: root)
      defaults.removePersistentDomain(forName: suiteName)
    }
  }
}
