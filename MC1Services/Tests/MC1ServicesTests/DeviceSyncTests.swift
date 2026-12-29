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

    try await tablet.edit(isMuted: false, isRead: true)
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

    try await phone.edit(isRead: true)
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

    try await phone.edit(isRead: true)
    try await phone.sync()
    _ = try await tablet.engine.sync {
      try? await tablet.receive("new")
      return .valuesOnly
    }

    #expect(try await tablet.contact.unreadCount == 1)
  }

  @Test
  func `a conversation the radio adds at its defaults takes the settings made elsewhere`() {
    let row = DeviceSyncRow.channel(radio: "radio", secret: Self.channelSecret, index: 1)
    let key = row.registerKey(.notificationLevel)
    let muted = String(NotificationLevel.muted.rawValue)
    var state = DeviceSyncState()
    state.observe(DeviceSyncSnapshot(records: ["device|radio"]), at: .now)
    state.merge([key: DeviceSyncRegister(value: muted, changedAt: .now - 60, deviceID: UUID())])

    state.observe(DeviceSyncSnapshot(
      values: [key: DeviceSyncField.notificationLevel.defaultValue], records: ["device|radio", row.key],
      conversations: [row.key: DeviceSyncConversation(rowID: UUID())]
    ), at: .now)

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
    state.observe(DeviceSyncSnapshot(values: ["key": "a"], records: ["record"]), isJoining: true, at: phoneTime)
    state.merge(["key": DeviceSyncRegister(value: "b", changedAt: phoneTime, deviceID: phone)])

    state.observe(DeviceSyncSnapshot(values: ["key": "c"], records: ["record"]), at: phoneTime - 7200)

    #expect(state.registers["key"]?.value == "c")
    #expect(state.registers["key"].map { $0.changedAt > phoneTime } == true)
  }

  @Test
  func `an emptied store does not count as deleting everything unless its radio was erased`() {
    var state = DeviceSyncState()
    state.observe(DeviceSyncSnapshot(records: ["device|radio", "message|radio|1"]), at: .now)
    var erased = state

    state.observe(DeviceSyncSnapshot(), at: .now)
    #expect(state.deletedRecords.isEmpty)

    erased.observe(DeviceSyncSnapshot(), erasedRadios: ["radio"], at: .now)
    erased.observe(DeviceSyncSnapshot(), at: .now)
    #expect(erased.isDeleted("message|radio|1"))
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

    try await phone.receive("new")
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
  func `reading one of two messages leaves the other unread everywhere`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    try await phone.receive("first", isMention: true)
    try await phone.sync()
    try await tablet.sync()
    try await phone.receive("second", isMention: true)
    try await phone.sync(mode: .nothing)

    // Connected to a radio, the iPad has only the first one.
    try await tablet.edit(isRead: true)
    try await tablet.sync(mode: .valuesOnly)
    for install in [phone, tablet, phone] {
      try await install.sync()
    }

    for install in [phone, tablet] {
      #expect(try await install.contact.unreadCount == 1)
      #expect(try await install.contact.unreadMentionCount == 1)
    }
  }

  @Test
  func `marking a chat as unread and reading it again both sync`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    try await phone.sync()
    try await tablet.sync()

    try await tablet.edit(isRead: false)
    try await tablet.sync()
    try await phone.sync()
    #expect(try await phone.contact.unreadCount == 1)

    try await phone.edit(isRead: true)
    try await phone.sync()
    try await tablet.sync()
    #expect(try await tablet.contact.unreadCount == 0)
  }

  @Test(arguments: [20.0, 3])
  func `only what arrived after a chat was read is unread`(secondsAgo: TimeInterval) {
    let now = Date.now
    let first = DeviceSyncIncoming(id: "1", record: "1", arrivedAt: now - 60, isMention: false)
    let second = DeviceSyncIncoming(id: "2", record: "2", arrivedAt: now - secondsAgo, isMention: false)
    let before = DeviceSyncUnread(
      DeviceSyncConversation(rowID: UUID(), unreadCount: 1, incoming: [first]), after: nil, arrived: ["1"], now: now - 30
    )
    // Opened, which clears the number, and then one more arrived. The number is the same as before.
    let after = DeviceSyncUnread(
      DeviceSyncConversation(rowID: UUID(), unreadCount: 1, incoming: [first, second]), after: before, arrived: ["2"], now: now
    )
    #expect(before.messages == ["1"])
    #expect(after.messages == ["2"])
  }

  @Test
  func `a message the app has saved but not counted yet is not taken as read`() {
    let now = Date.now
    let message = DeviceSyncIncoming(id: "1", record: "1", arrivedAt: now, isMention: false)
    let uncounted = DeviceSyncUnread(
      DeviceSyncConversation(rowID: UUID(), incoming: [message]), after: DeviceSyncUnread(), arrived: ["1"], now: now
    )
    let counted = DeviceSyncUnread(
      DeviceSyncConversation(rowID: UUID(), unreadCount: 1, incoming: [message]), after: uncounted, arrived: [], now: now + 60
    )
    let read = DeviceSyncUnread(
      DeviceSyncConversation(rowID: UUID(), incoming: [message]), after: uncounted, arrived: [], now: now + 60
    )
    #expect(uncounted.messages == ["1"])
    #expect(counted.messages == ["1"])
    #expect(read.messages.isEmpty)
  }

  @Test
  func `a chat read between two arrivals does not hide the last one`() {
    let now = Date.now
    let incoming = [("1", 100.0), ("2", 50), ("3", 1), ("4", 0)].map { id, ago in
      DeviceSyncIncoming(id: id, record: id, arrivedAt: now - ago, isMention: false)
    }
    func look(_ count: Int) -> DeviceSyncConversation {
      DeviceSyncConversation(rowID: UUID(), unreadCount: count, incoming: incoming)
    }
    // Read after the second message. The third is counted already, the fourth not yet.
    let before = DeviceSyncUnread(
      look(1), after: DeviceSyncUnread(messages: ["1"], count: 1), arrived: ["2", "3", "4"], now: now
    )
    // Sync looks again for every file it takes in.
    let again = DeviceSyncUnread(look(1), after: before, arrived: [], now: now)
    let after = DeviceSyncUnread(look(2), after: again, arrived: [], now: now + 60)
    #expect(again.messages.isSuperset(of: ["3", "4"]))
    #expect(after.messages == ["3", "4"])
  }

  @Test(arguments: [(2, ["3", "4"]), (3, ["2", "3", "4"]), (4, ["1", "2", "3", "4"])] as [(Int, Set<String>)])
  func `a message read as it arrived does not make others look read`(count: Int, expected: Set<String>) {
    let now = Date.now
    let incoming = (1...4).map { number in
      DeviceSyncIncoming(id: "\(number)", record: "\(number)", arrivedAt: now - 100 + Double(number), isMention: false)
    }
    // Sync saw the first two before they were counted, and then brought in the other two unread.
    let before = DeviceSyncUnread(messages: ["1", "2", "3", "4"], count: 2, uncounted: ["1", "2"])
    let after = DeviceSyncUnread(
      DeviceSyncConversation(rowID: UUID(), unreadCount: count, incoming: incoming), after: before, arrived: [], now: now
    )
    #expect(after.messages == expected)
  }

  @Test
  func `a message both devices received counts once, is read everywhere, and stays deleted`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    // Each has its own row for the contact and for the message.
    for install in [phone, tablet] {
      try await install.seed(unreadCount: 0)
      try await install.receive("twice", ago: 20, timestamp: 1_700_000_000)
    }
    for install in [phone, tablet, phone, tablet] {
      try await install.sync()
    }
    for install in [phone, tablet] {
      #expect(try await !install.sync().didSave)
      #expect(try await install.contact.unreadCount == 1)
    }

    try await phone.edit(isRead: true)
    for install in [phone, tablet, phone] {
      try await install.sync()
    }
    for install in [phone, tablet] {
      #expect(try await install.contact.unreadCount == 0)
    }

    let copy = try #require(try await phone.store.fetchAllMessagesForBackup().first { $0.text == "twice" })
    try await phone.store.deleteMessage(id: copy.id)
    try await phone.sync()
    try await tablet.edit(nickname: "Rob")
    for install in [tablet, phone] {
      try await install.sync()
    }
    #expect(try await !phone.store.fetchAllMessagesForBackup().contains { $0.text == "twice" })
    #expect(try await tablet.store.fetchAllMessagesForBackup().contains { $0.text == "twice" })
  }

  @Test
  func `the same text from two people in the same second is two messages`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    let other = ContactDTO.testContact(radioID: phone.radioID, publicKey: Data(repeating: 0xC0, count: 32))
    let copies = try await [phone.contact.id, other.id].map { contactID in
      MessageDTO.testDirectMessage(
        radioID: phone.radioID, contactID: contactID, text: "73", timestamp: 1_700_000_000,
        direction: .incoming, status: .delivered
      )
    }
    try await phone.store.saveContact(other)
    for copy in copies {
      try await phone.store.saveMessage(copy)
    }
    try await phone.sync()
    try await tablet.sync()

    try await phone.store.deleteMessage(id: copies[1].id)
    try await phone.sync()
    try await tablet.edit(nickname: "Rob")
    for install in [tablet, phone] {
      try await install.sync()
    }

    #expect(try await phone.store.fetchAllMessagesForBackup().filter { $0.text == "73" }.map(\.id) == [copies[0].id])
    #expect(try await tablet.store.fetchAllMessagesForBackup().count { $0.text == "73" } == 2)
  }

  @Test
  func `deleting one of two copies of a channel picture keeps the other and sticks`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    let first = try phone.picture(ago: 3600), second = try phone.picture(ago: 60)
    #expect(first.deduplicationKey == second.deduplicationKey)
    for picture in [first, second] {
      try await phone.store.saveMessage(picture)
    }
    try await phone.sync()
    try await tablet.sync()

    try await phone.store.deleteMessage(id: first.id)
    try await phone.sync()
    try await tablet.edit(nickname: "Rob")
    for install in [tablet, phone] {
      try await install.sync()
    }

    #expect(try await phone.store.fetchAllMessagesForBackup().filter { $0.text == first.text }.map(\.id) == [second.id])
    #expect(try await tablet.store.fetchAllMessagesForBackup().count { $0.text == first.text } == 2)
  }

  @Test(arguments: [true, false])
  func `a message read elsewhere right after it arrived does not hide another one`(isCounted: Bool) {
    let now = Date.now, row = Self.contactRow.key
    let old = DeviceSyncIncoming(id: "1", record: "1", arrivedAt: now - 100, isMention: false)
    let new = DeviceSyncIncoming(id: "2", record: "2", arrivedAt: now, isMention: false)
    func look(_ count: Int, _ messages: [DeviceSyncIncoming]) -> DeviceSyncSnapshot {
      DeviceSyncSnapshot(records: Set([row] + messages.map(\.record)), conversations: [
        row: DeviceSyncConversation(rowID: Self.contactRowID, unreadCount: count, incoming: messages)
      ])
    }
    var state = DeviceSyncState()
    state.observe(look(1, [old]), at: now - 50)
    var count = isCounted ? 2 : 1
    // Two other devices have read it.
    for _ in 1...2 {
      let local = look(count, [old, new])
      state.observe(local, at: now)
      let theirs = [row: DeviceSyncConversation(rowID: UUID(), incoming: [new])]
      count = state.mergeUnread(into: local.conversations, from: theirs, unread: [:], adding: [:])[row]?.unread ?? 0
    }
    state.observe(look(count, [old, new]), at: now)
    #expect(count == 1)
    #expect(state.unread[row]?.messages == ["1"])
  }

  @Test
  func `a message the importer skips is not counted again on every merge`() {
    let row = Self.contactRow.key
    let theirs = [row: DeviceSyncConversation(rowID: UUID(), incoming: [
      DeviceSyncIncoming(id: "1", record: "1", arrivedAt: .now, isMention: false)
    ])]
    let local = [row: DeviceSyncConversation(rowID: Self.contactRowID)]
    var state = DeviceSyncState()
    let counts = (1...3).map { _ in
      state.mergeUnread(into: local, from: theirs, unread: [row: ["1"]], adding: theirs)[row]?.unread
    }
    #expect(counts == [1, 1, 1])
  }

  @Test(arguments: [true, false])
  func `a contact added again starts fresh, stays blocked, and changes nothing elsewhere`(syncsBetween: Bool) async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.edit(isBlocked: true)
    try await phone.sync()
    try await tablet.sync()

    try await phone.store.deleteContact(id: phone.contact.id)
    if syncsBetween {
      try await phone.sync()
    }
    try await phone.store.saveContact(.testContact(radioID: phone.radioID, publicKey: Self.contactKey))
    try await phone.sync()
    // Something new from the iPad, so its file is read again.
    try await tablet.store.setContactPinned(tablet.contact.id, isPinned: true)
    for install in [tablet, phone, tablet, phone] {
      try await install.sync()
    }

    let added = try await phone.contact
    #expect(added.nickname == nil)
    #expect(!added.isMuted)
    #expect(added.unreadCount == 0)
    #expect(added.isBlocked)
    let other = try await tablet.contact
    #expect(other.nickname == "Bobby")
    #expect(other.isMuted)
    #expect(other.isBlocked)
  }

  @Test
  func `a block that was lifted again does not clear unread messages on its way`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let mac = try await Install(name: "Mac", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    try await phone.sync()
    try await mac.sync()
    try await tablet.sync()
    try await phone.edit(isBlocked: true)
    try await phone.sync()
    try await mac.sync()
    try await phone.edit(isBlocked: false)
    try await phone.sync(mode: .nothing)
    try await tablet.receive("new")

    // The Mac's file still says blocked, the iPhone's no longer does.
    for install in [tablet, mac, phone] {
      try await install.sync()
    }

    for install in [phone, mac, tablet] {
      #expect(try await !install.contact.isBlocked)
      #expect(try await install.contact.unreadCount == 1)
    }
  }

  @Test
  func `a block that was lifted again does not clear what a contact added again sends`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    try await phone.edit(isBlocked: true)
    try await phone.sync()
    try await tablet.sync()
    try await phone.edit(isBlocked: false)
    try await phone.sync(mode: .nothing)

    // It starts out unblocked here, before sync says that it was blocked.
    try await tablet.store.deleteContact(id: tablet.contact.id)
    try await tablet.store.saveContact(.testContact(radioID: tablet.radioID, publicKey: Self.contactKey))
    try await tablet.receive("new")
    try await tablet.sync()

    #expect(try await !tablet.contact.isBlocked)
    #expect(try await tablet.contact.unreadCount == 1)
  }

  @Test
  func `lifting a block does not lift one set elsewhere in the meantime`() {
    let key = Self.contactRow.registerKey(.isBlocked)
    let snapshot = { (value: String) in
      DeviceSyncSnapshot(
        values: [key: value], records: [Self.contactRow.key],
        conversations: [Self.contactRow.key: DeviceSyncConversation(rowID: Self.contactRowID)]
      )
    }
    let start = Date.now
    var state = DeviceSyncState()
    state.observe(snapshot("1"), at: start)
    state.observe(snapshot("0"), at: start + 100)
    #expect(state.registers[key]?.value == "0")

    state.merge([key: DeviceSyncRegister(value: "1", changedAt: start + 50, deviceID: UUID())])
    #expect(state.registers[key]?.value == "1")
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
        try? await tablet.edit(isMuted: false, isRead: true)
        change.finish()
      }
    }

    // One change right before the import, and one that has to wait until it is done.
    try await tablet.store.saveContact(.testContact(radioID: tablet.radioID, publicKey: Self.contactKey))
    _ = try await tablet.engine.sync {
      try? await tablet.edit(nickname: "Rob")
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
    try await tablet.edit(isMuted: false, isRead: true)
    try await tablet.sync(mode: .nothing)
    // The iPhone has not seen that yet when it saves again.
    try await phone.receive("new")
    try await phone.sync(mode: .nothing)

    try await tablet.mergeAndEnd(phone, in: folder)
    for install in [tablet, phone, tablet] {
      try await install.sync()
    }

    for install in [phone, tablet] {
      #expect(try await !install.contact.isMuted)
      #expect(try await install.contact.unreadCount == 1)
    }
  }

  @Test
  func `the app ending right after an import does not make its values newer than later changes`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()
    try await phone.edit(nickname: "Early")
    try await phone.sync(mode: .nothing)
    try await tablet.mergeAndEnd(phone, in: folder)
    #expect(try await tablet.contact.nickname == "Early")

    try await phone.edit(nickname: "Late")
    try await phone.sync(mode: .nothing)
    for install in [tablet, phone, tablet] {
      try await install.sync()
    }

    for install in [phone, tablet] {
      #expect(try await install.contact.nickname == "Late")
    }
  }

  @Test(arguments: [true, false])
  func `a message that arrives after the app ended in an import does not mark others read`(isCounted: Bool) async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed(unreadCount: 0)
    try await phone.sync()
    try await tablet.sync()
    try await phone.receive("both", ago: 20)
    try await phone.sync()
    try await tablet.sync()
    try await tablet.receive("only here", ago: 20)
    try await tablet.sync(mode: .nothing)
    try await phone.edit(isRead: true)
    try await phone.sync(mode: .nothing)

    try await tablet.mergeAndEnd(phone, in: folder)
    #expect(try await tablet.contact.unreadCount == 1)
    if isCounted {
      try await tablet.receive("later", ago: 20)
    } else {
      // Sync runs between saving and counting it. Dated ahead, so a slow test machine cannot make it look long counted.
      try await tablet.receive("later", isCounted: false, ago: -60)
      try await tablet.sync(mode: .nothing)
      try await tablet.store.incrementUnreadCount(contactID: tablet.contact.id)
    }
    for install in [tablet, phone, tablet] {
      try await install.sync()
    }

    for install in [phone, tablet] {
      #expect(try await install.contact.unreadCount == 2)
      // The number alone would also be right if one of them had turned into a chat marked as unread.
      #expect(try install.state.unread[Self.contactRow.key]?.messages.count == 2)
    }
  }

  @Test
  func `a message deleted while an import runs stays deleted`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()
    let message = try #require(try await tablet.store.fetchAllMessagesForBackup().first).id
    let (isDeleted, deletion) = AsyncStream.makeStream(of: Void.self)
    await tablet.store.setBackupImportPostCommitHook {
      Task {
        try? await tablet.store.deleteMessage(id: message)
        deletion.finish()
      }
    }

    try await phone.edit(nickname: "Rob")
    try await phone.sync()
    try await tablet.sync()
    for await _ in isDeleted {}
    await tablet.store.setBackupImportPostCommitHook(nil)
    try await phone.edit(nickname: "Robert")
    try await phone.sync()
    try await tablet.sync()

    #expect(try await !tablet.store.fetchAllMessagesForBackup().contains { $0.id == message })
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
    var state = DeviceSyncState()
    state.merge(registers)
    let file = try DeviceSyncFile(
      deviceName: "", savedAt: .now, state: state, envelope: AppBackupEnvelope(appVersion: "", appBuild: "")
    )
    #expect(try file.decodedRegisters() == registers)
  }

  @Test
  func `pairing a removed radio again does not bring back a message deleted before`() {
    var state = DeviceSyncState()
    let kept: Set = ["device|other", "device|radio", "message|radio|kept"]
    state.observe(DeviceSyncSnapshot(records: kept.union(["message|radio|deleted"])), at: .now)
    state.observe(DeviceSyncSnapshot(records: kept), at: .now)
    state.observe(DeviceSyncSnapshot(records: ["device|other"]), at: .now)
    #expect(state.isDeleted("message|radio|kept"))

    state.observe(DeviceSyncSnapshot(records: ["device|other", "device|radio"]), at: .now)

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

  @Test
  func `an old delivery does not replace a newer send that failed`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    let sent = try #require(try await phone.store.fetchAllMessagesForBackup().first { $0.text == "direct" })
    try await phone.store.updateMessageStatus(id: sent.id, status: .delivered)
    try await phone.sync()
    try await tablet.sync()

    try await phone.store.updateMessageTimestamp(id: sent.id, timestamp: sent.timestamp + 60)
    try await phone.store.updateMessageStatus(id: sent.id, status: .failed)
    for install in [phone, tablet, phone] {
      try await install.sync()
    }

    for install in [phone, tablet] {
      let message = try #require(try await install.store.fetchMessage(id: sent.id))
      #expect(message.status == .failed)
      #expect(message.timestamp == sent.timestamp + 60)
    }
  }

  @Test
  func `a radio erased and paired again before a sync gets its history back`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()

    try await tablet.store.deleteDeviceAndData(id: #require(tablet.store.fetchAllDevices().first).id)
    try await tablet.store.saveDevice(.testDevice(id: UUID(), radioID: UUID(), publicKey: Self.radioKey))
    try await tablet.sync()

    let messages = try await tablet.store.fetchAllMessagesForBackup()
    #expect(Set(messages.map(\.text)) == ["direct", "channel"])
    #expect(try await tablet.contact.nickname == "Bobby")
    #expect(await tablet.store.erasedRadios.isEmpty)
  }

  @Test
  func `restoring an older backup of an erased radio brings the rest back too`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()
    let backup = try await tablet.store.deviceSyncEnvelope()
    try await phone.receive("newer")
    try await phone.sync()
    try await tablet.sync()

    try await tablet.store.deleteDeviceAndData(id: #require(tablet.store.fetchAllDevices().first).id)
    _ = try await tablet.store.importBackupDatabase(backup)
    try await tablet.sync()

    let messages = try await tablet.store.fetchAllMessagesForBackup()
    #expect(Set(messages.map(\.text)) == ["direct", "channel", "newer"])
  }

  @Test
  func `an erasure reported again after a failed sync does not undo what changed since`() {
    let radio = "device|radio", rowID = UUID()
    func look(_ messages: Set<String>) -> DeviceSyncSnapshot {
      DeviceSyncSnapshot(radioIDs: [radio: [rowID]], records: messages.union([radio]))
    }
    var state = DeviceSyncState()
    state.observe(look(["message|radio|1", "message|radio|2"]), at: .now)
    // Erased, and restored from a backup without the second message.
    state.observe(look(["message|radio|1"]), erasedRadios: ["radio|first"], at: .now)
    #expect(!state.isDeleted("message|radio|2"))

    state.observe(look(["message|radio|3"]), erasedRadios: ["radio|first"], at: .now)
    #expect(state.isDeleted("message|radio|1"))

    state.observe(look([]), erasedRadios: ["radio|first", "radio|second"], at: .now)
    #expect(!state.isDeleted("message|radio|3"))

    // With both taken into account, an empty store means that it was lost, so the others may fill it again.
    state.observe(DeviceSyncSnapshot(), erasedRadios: ["radio|first", "radio|second"], at: .now)
    #expect(!state.isDeleted(radio))
  }

  @Test
  func `erasing the only radio sticks here and leaves the other device alone`() async throws {
    let folder = MemorySyncFolder()
    let phone = try await Install(name: "iPhone", folder: folder)
    let tablet = try await Install(name: "iPad", folder: folder)
    try await phone.seed()
    try await phone.sync()
    try await tablet.sync()

    try await tablet.store.deleteDeviceAndData(id: #require(tablet.store.fetchAllDevices().first).id)
    try await tablet.sync()
    try await phone.edit(nickname: "Rob")
    try await phone.sync()
    try await tablet.sync()

    #expect(try await tablet.store.fetchAllDevices().isEmpty)
    #expect(try await tablet.store.fetchAllMessagesForBackup().isEmpty)
    #expect(try await phone.store.fetchAllMessagesForBackup().count == 2)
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
  func `a file from an earlier identity is reported and never removed`() async throws {
    let folder = MemorySyncFolder()
    let old = try await Install(name: "iPhone", folder: folder)
    try await old.seed()
    try await old.sync()
    let new = try await Install(name: "New iPhone", folder: folder, copying: old)
    try await new.sync()
    let newer = try await Install(name: "Newest iPhone", folder: folder, copying: old)
    try await newer.sync()

    // The first phone has not saved since, so its file may be this phone's own from before.
    #expect(try await new.engine.stop() == [old.fileName])
    #expect(try await folder.fileNames().contains(old.fileName))

    // By now it has, so it is another phone that still syncs.
    try await old.edit(nickname: "Rob")
    try await old.sync()
    #expect(try await newer.engine.stop().isEmpty)
    #expect(try await folder.fileNames() == [old.fileName])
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

  private static let contactRowID = UUID()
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

    var contact: ContactDTO {
      get async throws { try #require(try await store.fetchAllContacts().first) }
    }

    /// Changes the contact the way the app does.
    func edit(
      nickname: String? = nil, isBlocked: Bool? = nil, isMuted: Bool? = nil, isRead: Bool? = nil
    ) async throws {
      let id = try await contact.id
      _ = try await store.updateContactLocalPreferences(
        contactID: id, nickname: nickname.map(ContactNicknameUpdate.set) ?? .unchanged,
        isBlocked: isBlocked, isFavorite: nil, clearRemoteCLI: false
      )
      if let isMuted {
        try await store.setContactMuted(id, isMuted: isMuted)
      }
      if let isRead {
        try await store.setContactReadState(id, isRead: isRead)
      }
    }

    /// Saves a message and then counts it, like the app.
    func receive(
      _ text: String, isMention: Bool = false, isCounted: Bool = true, ago: TimeInterval = 0,
      timestamp: UInt32 = UInt32(Date.now.timeIntervalSince1970)
    ) async throws {
      let id = try await contact.id
      try await store.saveMessage(.testDirectMessage(
        radioID: radioID, contactID: id, text: text, timestamp: timestamp, createdAt: .now - ago, direction: .incoming, status: .delivered,
        containsSelfMention: isMention
      ))
      guard isCounted else { return }
      try await store.incrementUnreadCount(contactID: id)
      if isMention {
        try await store.incrementUnreadMentionCount(contactID: id)
      }
    }

    /// A channel picture as the radio hands it over, without the time it was sent.
    func picture(ago: TimeInterval) throws -> MessageDTO {
      let createdAt = Date.now - ago, sender = "Ada"
      let text = try MCOImageCodec.text(fromAppPayload: Data([0x14, 0, 0, 0, 0]))
      var picture = MessageDTO.testChannelMessage(
        radioID: radioID, channelIndex: 1, text: text, timestamp: UInt32(createdAt.timeIntervalSince1970),
        createdAt: createdAt, direction: .incoming, status: .delivered, senderNodeName: sender
      )
      picture.senderTimestamp = 0
      picture.deduplicationKey = try DeduplicationKey.channelMCOImage(
        channelIndex: 1, dataField: MCOImageTransport.dataField(text: text, senderName: sender)
      )
      return picture
    }

    /// Takes the other device's file, but the app ends before sync remembers that it did.
    func mergeAndEnd(_ other: Install, in folder: MemorySyncFolder) async throws {
      let file = try await DeviceSyncFile.decode(folder.read(other.fileName))
      _ = try await store.mergeDeviceSync(DeviceSyncMerge(
        peer: file.contents(withNewest: file.decodedRegisters()), addsRecords: true, state: state, now: .now,
        remember: { [stateURL] in try PropertyListEncoder().encode($0).write(to: stateURL) }
      ))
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
