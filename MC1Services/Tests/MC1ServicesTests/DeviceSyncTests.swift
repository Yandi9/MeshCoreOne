import Foundation
@testable import MC1Services
import Testing

/// Two installs syncing through one folder, on real in-memory stores.
@Suite("DeviceSync")
struct DeviceSyncTests {
  private static let radioKey = Data(repeating: 0xAB, count: 32)
  private static let contactKey = Data(repeating: 0xB0, count: 32)
  private static let channelSecret = Data(repeating: 0x01, count: 16)
  private static let otherSecret = Data(repeating: 0x02, count: 16)

  @Test
  func `a second device gets messages, conversation settings, and preferences`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    phone.defaults.set("satellite", forKey: AppStorageKey.mapStyleSelection.rawValue)
    tablet.defaults.set("topo", forKey: AppStorageKey.mapStyleSelection.rawValue)

    try await phone.sync()
    let outcome = try await tablet.sync()

    #expect(outcome.didImportRecords)
    #expect(outcome.peers.map(\.name) == ["iPhone"])
    let messages = try await tablet.store.fetchAllMessagesForBackup()
    #expect(messages.count == 2)
    #expect(messages.allSatisfy { $0.radioID == tablet.radioID })
    let contact = try #require(try await tablet.store.fetchAllContacts().first)
    #expect(contact.nickname == "Bobby")
    #expect(contact.isMuted)
    #expect(tablet.defaults.string(forKey: AppStorageKey.mapStyleSelection.rawValue) == "satellite")
  }

  @Test
  func `reading and unmuting on one device reaches the other and does not bounce back`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()

    let row = DeviceSyncRow.contact(radio: DeviceSyncKey.radio(Self.radioKey), publicKey: Self.contactKey)
    try await tablet.change(row, [.unreadCount: "0", .isMuted: DeviceSyncValue.encode(false)])
    try await tablet.sync()
    try await phone.sync()
    try await tablet.sync()

    for install in [phone, tablet] {
      let contact = try #require(try await install.store.fetchAllContacts().first)
      #expect(contact.unreadCount == 0)
      #expect(!contact.isMuted)
    }
  }

  @Test
  func `nothing is saved again when nothing changed`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    for _ in 0..<3 {
      try await phone.sync()
      try await tablet.sync()
    }
    let writes = await folder.writeCount
    try await phone.sync()
    try await tablet.sync()
    #expect(await folder.writeCount == writes)
  }

  @Test
  func `a message deleted here stays deleted here and stays on the other device`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()

    let deleted = try #require(try await phone.store.fetchAllMessagesForBackup().first).id
    try await phone.store.deleteMessage(id: deleted)
    tablet.defaults.set("topo", forKey: AppStorageKey.mapStyleSelection.rawValue)
    try await tablet.sync()
    try await phone.sync()

    #expect(try await !phone.store.fetchAllMessagesForBackup().contains { $0.id == deleted })
    #expect(try await tablet.store.fetchAllMessagesForBackup().contains { $0.id == deleted })
  }

  @Test
  func `messages wait while a radio is connected but read state does not`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()

    let waiting = try await tablet.sync(mode: .valuesOnly)
    #expect(waiting.hasWaitingMessages)
    #expect(!waiting.didImportRecords)
    #expect(try await tablet.store.fetchAllMessagesForBackup().isEmpty)

    let imported = try await tablet.sync()
    #expect(!imported.hasWaitingMessages)
    #expect(try await tablet.store.fetchAllMessagesForBackup().count == 2)

    let row = DeviceSyncRow.contact(radio: DeviceSyncKey.radio(Self.radioKey), publicKey: Self.contactKey)
    try await phone.change(row, [.unreadCount: "0"])
    try await phone.sync()
    let live = try await tablet.sync(mode: .valuesOnly)
    #expect(live.didChangeValues)
    #expect(try await tablet.store.fetchAllContacts().first?.unreadCount == 0)
  }

  @Test
  func `two devices sync through a folder on disk`() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("device-sync-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let folder = DeviceSyncFolder(url: url, timeoutSeconds: 20)
    let phone = try await Install(name: "iPhone", folder: folder)
    let mac = try await Install(name: "Mac", folder: folder)
    try await phone.seed()

    try await phone.sync()
    let outcome = try await mac.sync()

    #expect(outcome.problem == nil)
    #expect(outcome.peers.map(\.name) == ["iPhone"])
    #expect(try await mac.store.fetchAllMessagesForBackup().count == 2)
    let names = try await folder.fileNames()
    #expect(names.count == 2)
    #expect(names.allSatisfy(DeviceSyncFile.isSyncFile))

    try await mac.engine.stop()
    #expect(try await folder.fileNames().count == 1)
  }

  @Test
  func `a missing folder is reported and changes nothing`() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("device-sync-\(UUID().uuidString)")
    let phone = try await Install(name: "iPhone", folder: DeviceSyncFolder(url: url, timeoutSeconds: 1))
    try await phone.seed()

    await #expect(throws: DeviceSyncError.folderUnavailable) { try await phone.sync() }
    #expect(try await phone.store.fetchAllMessagesForBackup().count == 2)
  }

  @Test(arguments: [
    ("MC1-A.mc1sync", "MC1-A.mc1sync"),
    (".MC1-A.mc1sync.icloud", "MC1-A.mc1sync"),
    (".DS_Store", ".DS_Store")
  ])
  func `a file iCloud has not downloaded yet is listed by its real name`(listed: String, expected: String) {
    #expect(DeviceSyncFolder.downloadedName(listed) == expected)
  }

  @Test
  func `a message that arrives during a sync keeps its unread count`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()

    let row = DeviceSyncRow.contact(radio: DeviceSyncKey.radio(Self.radioKey), publicKey: Self.contactKey)
    try await phone.change(row, [.unreadCount: "0"])
    try await phone.sync()
    _ = try await tablet.engine.sync {
      try? await tablet.change(row, [.unreadCount: "3"])
      return .valuesOnly
    }

    #expect(try await tablet.store.fetchAllContacts().first?.unreadCount == 3)
  }

  @Test
  func `a conversation the radio adds at its defaults takes the settings made elsewhere`() {
    let row = DeviceSyncRow.channel(radio: "radio", secret: Self.channelSecret, index: 1)
    let key = row.registerKey(.notificationLevel)
    let muted = String(NotificationLevel.muted.rawValue)
    var state = DeviceSyncState()
    state.observe(values: [:], records: ["device|radio"], isJoining: false, at: .now)
    state.merge([key: DeviceSyncRegister(value: muted, changedAt: .now - 60, deviceID: UUID())])

    state.observe(
      values: [key: DeviceSyncField.notificationLevel.defaultValue], records: ["device|radio", row.key],
      isJoining: false, at: .now
    )

    #expect(state.registers[key]?.value == muted)
  }

  @Test
  func `a channel waits while its slot holds a different channel here`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await tablet.store.saveChannel(.testChannel(radioID: tablet.radioID, index: 1, secret: Self.otherSecret))
    try await phone.sync()

    let outcome = try await tablet.sync()

    #expect(outcome.hasWaitingMessages)
    #expect(try await tablet.store.fetchAllChannels().map(\.secret) == [Self.otherSecret])
    #expect(try await tablet.store.fetchAllMessagesForBackup().allSatisfy { $0.channelIndex == nil })
  }

  @Test
  func `a newer file format is reported and does not stop this device from saving`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    try await phone.seed()
    let newer = try PropertyListEncoder().encode(["formatVersion": DeviceSyncFile.currentVersion + 1])
    await folder.write(newer, to: DeviceSyncFile.name(for: UUID()))

    let outcome = try await phone.sync()

    #expect(outcome.problem as? DeviceSyncError == .newerVersion)
    #expect(outcome.didSave)
  }

  @Test
  func `a local change wins over one already seen even when this clock is behind`() {
    let phone = UUID()
    var state = DeviceSyncState()
    let phoneTime = Date(timeIntervalSince1970: 2_000_000)
    state.observe(values: ["key": "a"], records: ["record"], isJoining: true, at: phoneTime)
    state.merge(["key": DeviceSyncRegister(value: "b", changedAt: phoneTime, deviceID: phone)])

    state.observe(values: ["key": "c"], records: ["record"], isJoining: false, at: phoneTime - 7200)

    #expect(state.registers["key"]?.value == "c")
    #expect(state.registers["key"].map { $0.changedAt > phoneTime } == true)
  }

  @Test
  func `an emptied store does not count as deleting everything`() {
    var state = DeviceSyncState()
    state.observe(values: [:], records: ["message|radio|1"], isJoining: false, at: .now)
    state.observe(values: [:], records: [], isJoining: false, at: .now)
    #expect(state.deletedRecords.isEmpty)
  }

  @Test
  func `files still in iCloud are listed under their real name`() {
    #expect(DeviceSyncFolder.downloadedName(".MC1-1.mc1sync.icloud") == "MC1-1.mc1sync")
    #expect(DeviceSyncFolder.downloadedName("MC1-1.mc1sync") == "MC1-1.mc1sync")
  }

  // MARK: - Settings and read state

  @Test
  func `a contact the radio hands over later does not clear its name and mute on the other device`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    for install in [phone, tablet, phone, tablet] {
      try await install.sync()
    }
    try await phone.seed()
    try await phone.sync()
    // Connected to the same radio, the iPad reads the file first and only then gets the contact.
    try await tablet.sync(mode: .valuesOnly)
    try await tablet.store.saveContact(.testContact(radioID: tablet.radioID, publicKey: Self.contactKey))

    for install in [tablet, phone, tablet] {
      try await install.sync(mode: .valuesOnly)
    }

    for install in [phone, tablet] {
      let contact = try #require(try await install.store.fetchAllContacts().first)
      #expect(contact.nickname == "Bobby")
      #expect(contact.isMuted)
    }
  }

  @Test
  func `a new device takes the settings in use even when the other file cannot be read at first`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    phone.defaults.set("satellite", forKey: AppStorageKey.mapStyleSelection.rawValue)
    tablet.defaults.set("topo", forKey: AppStorageKey.mapStyleSelection.rawValue)
    try await tablet.store.saveContact(.testContact(radioID: tablet.radioID, publicKey: Self.contactKey))
    try await phone.sync()

    await folder.setReadable(false)
    #expect(try await tablet.sync().problem != nil)
    await folder.setReadable(true)
    try await tablet.sync()
    try await phone.sync()

    for install in [phone, tablet] {
      #expect(install.defaults.string(forKey: AppStorageKey.mapStyleSelection.rawValue) == "satellite")
      #expect(try await install.store.fetchAllContacts().first?.nickname == "Bobby")
    }
  }

  @Test
  func `an unread count waits for its message`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    try await phone.sync()
    try await tablet.sync()

    let contact = try #require(try await phone.store.fetchAllContacts().first)
    try await phone.store.saveMessage(.testDirectMessage(
      radioID: phone.radioID, contactID: contact.id, text: "new", direction: .incoming, status: .delivered
    ))
    try await phone.change(Self.contactRow, [.unreadCount: "1"])
    try await phone.sync()

    // Shown without its message, the person would open the chat, see nothing new, and clear it everywhere.
    #expect(try await tablet.sync(mode: .valuesOnly).hasWaitingMessages)
    #expect(try await tablet.store.fetchAllContacts().first?.unreadCount == 0)

    try await tablet.sync()
    try await phone.sync()
    for install in [phone, tablet] {
      #expect(try await install.store.fetchAllContacts().first?.unreadCount == 1)
      #expect(try await install.store.fetchAllMessagesForBackup().contains { $0.text == "new" })
    }
  }

  @Test
  func `a contact deleted and added again starts fresh`() async throws {
    let phone = try await Install(name: "iPhone", folder: MemorySyncFolder())
    try await phone.seed()
    try await phone.sync()
    let contact = try #require(try await phone.store.fetchAllContacts().first)
    try await phone.store.deleteContact(id: contact.id)
    try await phone.sync()

    try await phone.store.saveContact(.testContact(radioID: phone.radioID, publicKey: Self.contactKey))
    try await phone.sync()

    let added = try #require(try await phone.store.fetchAllContacts().first)
    #expect(added.nickname == nil)
    #expect(!added.isMuted)
    #expect(added.unreadCount == 0)
  }

  // MARK: - Changes and crashes during an import

  @Test
  func `a change made while messages are added is kept`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    let (isChanged, change) = AsyncStream.makeStream(of: Void.self)
    await tablet.store.setBackupImportPostCommitHook {
      Task {
        try? await tablet.change(Self.contactRow, [.isMuted: "0", .unreadCount: "0"])
        change.finish()
      }
    }

    // One change right before the import, and one that has to wait until it is done.
    try await tablet.store.saveContact(.testContact(radioID: tablet.radioID, publicKey: Self.contactKey))
    _ = try await tablet.engine.sync {
      try? await tablet.change(Self.contactRow, [.nickname: "Rob"])
      return .everything
    }
    for await _ in isChanged {}
    await tablet.store.setBackupImportPostCommitHook(nil)
    try await tablet.sync()
    try await phone.sync()

    for install in [phone, tablet] {
      let contact = try #require(try await install.store.fetchAllContacts().first)
      #expect(contact.nickname == "Rob")
      #expect(!contact.isMuted)
      #expect(contact.unreadCount == 0)
    }
  }

  @Test
  func `the app ending right after an import does not bring back a mute`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()
    try await tablet.change(Self.contactRow, [.isMuted: "0", .unreadCount: "0"])
    try await tablet.sync(mode: .nothing)
    // The iPhone has not seen that yet when it saves again.
    phone.defaults.set("topo", forKey: AppStorageKey.mapStyleSelection.rawValue)
    try await phone.sync(mode: .nothing)

    let file = try await DeviceSyncFile.decode(folder.read(phone.fileName))
    _ = try await tablet.store.mergeDeviceSync(DeviceSyncMerge(
      incoming: parseBackup(data: file.backup), registers: file.decodedRegisters(), state: tablet.state, now: .now
    ))
    // The app ends here, before sync saves what it remembers.
    for install in [tablet, phone, tablet] {
      try await install.sync()
    }

    for install in [phone, tablet] {
      let contact = try #require(try await install.store.fetchAllContacts().first)
      #expect(!contact.isMuted)
      #expect(contact.unreadCount == 0)
    }
  }

  @Test
  func `a radio that connects during a sync stops the next import`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let mac = try await Install(name: "Mac", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync(mode: .nothing)
    try await mac.seed()
    try await mac.sync(mode: .nothing)
    let radio = FakeRadio()

    let outcome = try await tablet.engine.sync { await radio.connectAfterFirstCheck() }

    #expect(outcome.hasWaitingMessages)
    #expect(try await tablet.store.fetchAllMessagesForBackup().count == 2)
    #expect(try await !tablet.sync().hasWaitingMessages)
    #expect(try await tablet.store.fetchAllMessagesForBackup().count == 4)
  }

  @Test
  func `changes made at the same moment are equally old on every device`() throws {
    let moments = (0..<100).map { Date(timeIntervalSinceReferenceDate: 800_000_000 + Double($0) / 997) }
    let registers = Dictionary(uniqueKeysWithValues: moments.enumerated().map { index, moment in
      ("\(index)", DeviceSyncRegister(value: "", changedAt: moment, deviceID: UUID()))
    })
    let file = try DeviceSyncFile(
      deviceID: UUID(), deviceName: "", savedAt: .now, registers: registers,
      envelope: AppBackupEnvelope(appVersion: "", appBuild: "")
    )
    #expect(try file.decodedRegisters() == registers)
  }

  @Test
  func `a deletion made during a sync is remembered`() {
    var state = DeviceSyncState()
    state.observe(values: [:], records: ["device|radio", "message|radio|1"], isJoining: false, at: .now)
    state.adopt(values: [:], records: ["device|radio"])
    state.observe(values: [:], records: ["device|radio"], isJoining: false, at: .now)
    #expect(state.isDeleted("message|radio|1"))
  }

  @Test
  func `pairing a removed radio again does not bring back a message deleted before`() {
    var state = DeviceSyncState()
    let kept: Set = ["device|other", "device|radio", "message|radio|kept"]
    state.observe(values: [:], records: kept.union(["message|radio|deleted"]), isJoining: false, at: .now)
    state.observe(values: [:], records: kept, isJoining: false, at: .now)
    state.observe(values: [:], records: ["device|other"], isJoining: false, at: .now)
    #expect(state.isDeleted("message|radio|kept"))

    state.observe(values: [:], records: ["device|other", "device|radio"], isJoining: false, at: .now)

    #expect(!state.isDeleted("message|radio|kept"))
    #expect(state.isDeleted("message|radio|deleted"))
  }

  @Test
  func `a failed send reaches the other device and an old failure does not undo a retry`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()
    let sent = try #require(try await phone.store.fetchAllMessagesForBackup().first { $0.text == "direct" })

    try await phone.store.updateMessageStatus(id: sent.id, status: .failed)
    try await phone.sync()
    try await tablet.sync()
    #expect(try await tablet.store.fetchMessage(id: sent.id)?.status == .failed)

    // Sending again moves the timestamp. The iPad's file still says that it failed.
    try await phone.store.updateMessageTimestamp(id: sent.id, timestamp: sent.timestamp + 60)
    try await phone.store.updateMessageStatus(id: sent.id, status: .sent)
    try await phone.sync()
    try await tablet.sync()
    for install in [phone, tablet] {
      #expect(try await install.store.fetchMessage(id: sent.id)?.status == .sent)
    }
  }

  // MARK: - Files and identity

  @Test
  func `a phone set up from another one keeps its own file`() async throws {
    let folder = MemorySyncFolder()
    let old = try await Install(name: "iPhone", folder: folder)
    try await old.seed()
    try await old.sync()
    let new = try await Install(name: "New iPhone", folder: folder, copying: old)

    let outcome = try await new.sync()

    #expect(outcome.peers.map(\.name) == ["iPhone"])
    #expect(try new.fileName != old.fileName)
    #expect(await folder.fileNames().count == 2)
    #expect(try await old.sync().peers.map(\.name) == ["New iPhone"])
  }

  @Test
  func `a file that cannot be removed is reported and can be removed later`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    try await phone.seed()
    try await phone.sync()

    await folder.setRemovable(false)
    await #expect(throws: CocoaError.self) { try await phone.engine.stop() }
    #expect(try await folder.fileNames() == [phone.fileName])

    await folder.setRemovable(true)
    try await phone.engine.stop()
    #expect(await folder.fileNames().isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func `files that cannot be downloaded are waited for together`() async throws {
    let phone = try await Install(name: "iPhone", folder: StuckFolder(count: 3))
    #expect(try await phone.sync().problem != nil)
  }

  // MARK: - Fixtures

  private static let contactRow = DeviceSyncRow.contact(
    radio: DeviceSyncKey.radio(radioKey), publicKey: contactKey
  )

  /// One device: its own store, preferences, and radio id for the same physical radio.
  private struct Install {
    let store: PersistenceStore
    let radioID = UUID()
    let suiteName = "device-sync-\(UUID().uuidString)"
    let stateURL: URL
    let engine: DeviceSyncEngine

    var defaults: UserDefaults {
      UserDefaults(suiteName: suiteName) ?? .standard
    }

    /// What sync remembers between runs. Every sync saves it.
    var state: DeviceSyncState {
      get throws { try PropertyListDecoder().decode(DeviceSyncState.self, from: Data(contentsOf: stateURL)) }
    }

    var fileName: String {
      get throws { try DeviceSyncFile.name(for: state.deviceID) }
    }

    /// - Parameter copying: Starts with that device's messages and memory, as a phone set up from it can.
    init(name: String, folder: any DeviceSyncStorage, copying other: Install? = nil) async throws {
      store = try PersistenceStore(modelContainer: PersistenceStore.createContainer(inMemory: true))
      if let other {
        _ = try await store.importBackupDatabase(other.store.deviceSyncEnvelope())
      } else {
        try await store.saveDevice(.testDevice(id: radioID, radioID: radioID, publicKey: DeviceSyncTests.radioKey))
      }
      stateURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suiteName)/state.plist")
      if let other {
        try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: other.stateURL, to: stateURL)
      }
      engine = DeviceSyncEngine(
        store: store, storage: folder, stateURL: stateURL, deviceName: name, vendorID: UUID(),
        defaults: { [suiteName] in UserDefaults(suiteName: suiteName) ?? .standard },
        now: { .now }
      )
    }

    func seed(unreadCount: Int = 2) async throws {
      let contact = ContactDTO.testContact(
        radioID: radioID, publicKey: DeviceSyncTests.contactKey, nickname: "Bobby", isMuted: true, unreadCount: unreadCount
      )
      try await store.saveContact(contact)
      try await store.saveChannel(
        .testChannel(radioID: radioID, index: 1, secret: DeviceSyncTests.channelSecret)
      )
      try await store.saveMessage(
        .testDirectMessage(radioID: radioID, contactID: contact.id, text: "direct", status: .sent)
      )
      try await store.saveMessage(
        .testChannelMessage(radioID: radioID, channelIndex: 1, text: "channel", status: .sent)
      )
    }

    /// Changes a conversation the way the user would, outside of sync.
    func change(_ row: DeviceSyncRow, _ fields: [DeviceSyncField: String]) async throws {
      let current = try await store.deviceSyncEnvelope().deviceSyncValues()
      try await store.applyDeviceSync([row: fields], seen: current)
    }

    @discardableResult
    func sync(mode: DeviceSyncEngine.ImportMode = .everything) async throws -> DeviceSyncEngine.Outcome {
      try await engine.sync { mode }
    }
  }
}

/// Says that no radio is connected when first asked, and that one is from then on.
private actor FakeRadio {
  private var isConnected = false

  func connectAfterFirstCheck() -> DeviceSyncEngine.ImportMode {
    defer { isConnected = true }
    return isConnected ? .valuesOnly : .everything
  }
}

/// Lists files that never arrive. A read gives up only once all of them are being read.
private actor StuckFolder: DeviceSyncStorage {
  private let count: Int
  private var waiting: [CheckedContinuation<Void, Never>] = []

  init(count: Int) {
    self.count = count
  }

  func fileNames() -> [String] {
    (0..<count).map { "MC1-\($0).mc1sync" }
  }

  func read(_: String) async throws -> Data {
    await withCheckedContinuation { continuation in
      waiting.append(continuation)
      if waiting.count == count {
        waiting.forEach { $0.resume() }
      }
    }
    throw CocoaError(.userCancelled)
  }

  func write(_: Data, to _: String) {}
  func remove(_: String) {}
}

private actor MemorySyncFolder: DeviceSyncStorage {
  private var files: [String: Data] = [:]
  private var isReadable = true
  private var isRemovable = true
  private(set) var writeCount = 0

  func setReadable(_ isReadable: Bool) {
    self.isReadable = isReadable
  }

  func setRemovable(_ isRemovable: Bool) {
    self.isRemovable = isRemovable
  }

  func fileNames() -> [String] {
    files.keys.sorted()
  }

  func read(_ name: String) throws -> Data {
    guard isReadable, let data = files[name] else { throw CocoaError(.fileReadNoSuchFile) }
    return data
  }

  func write(_ data: Data, to name: String) {
    files[name] = data
    writeCount += 1
  }

  func remove(_ name: String) throws {
    guard isRemovable else { throw CocoaError(.fileWriteNoPermission) }
    files[name] = nil
  }
}
