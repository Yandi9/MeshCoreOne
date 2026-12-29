import Foundation

/// One synced value, when it last changed, and on which device. The newest change wins everywhere.
struct DeviceSyncRegister: Codable, Equatable, Sendable {
  let value: String
  let changedAt: Date
  let deviceID: UUID

  init(value: String, changedAt: Date, deviceID: UUID) {
    self.value = value
    // Files store seconds since 1970, which rounds the last digit. Rounding up front keeps the date equal
    // on every device, or two changes at the same moment could each look newest on their own device.
    self.changedAt = Date(timeIntervalSince1970: changedAt.timeIntervalSince1970)
    self.deviceID = deviceID
  }

  func wins(over other: DeviceSyncRegister) -> Bool {
    changedAt == other.changedAt
      ? deviceID.uuidString > other.deviceID.uuidString
      : changedAt > other.changedAt
  }
}

/// What this device remembers between syncs. Changes and deletions are found by comparing the
/// store with this memory, so no code that edits the store has to report to sync.
struct DeviceSyncState: Codable, Equatable, Sendable {
  /// What a merge was about to save. iOS can end the app before the result is remembered, and what the
  /// merge brought in must not look like changes made here afterwards.
  struct Pending: Codable, Equatable, Sendable {
    let registers: [String: DeviceSyncRegister]
    let unread: [String: DeviceSyncUnread]
    let addedRecords: Set<String>
  }

  private(set) var deviceID: UUID
  /// The phone or tablet this memory was made on, as iOS identifies it to the app.
  private var vendorID: UUID?
  /// Identities this memory had before, and until when. Their files belong to another phone, or to this
  /// one if iOS gave it a new vendor id.
  private(set) var previousIDs: [UUID: Date] = [:]
  private(set) var registers: [String: DeviceSyncRegister] = [:]
  private(set) var unread: [String: DeviceSyncUnread] = [:]
  /// Records present after the last sync.
  private(set) var knownRecords: Set<String> = []
  /// Records removed on this device. They stay removed here even while other devices keep them.
  private(set) var deletedRecords: Set<String> = []
  private var rowIDs: [String: UUID] = [:]
  private var radioIDs: [String: Set<UUID>] = [:]
  /// Conversations that were deleted here at some point. Settings other devices had for them until they
  /// were added again stay away.
  private var freshSince: [String: Date] = [:]
  private var pending: Pending?
  /// Erasures already taken into account. The app reports one again when the sync that saw it failed later on.
  private var handledErasures: Set<String> = []
  /// `savedAt` of the last file fully imported, by file name.
  var importedRevisions: [String: Date] = [:]
  /// `savedAt` of the last file whose settings and read state were taken, by file name.
  var mergedRevisions: [String: Date] = [:]
  /// `savedAt` of the last file a full import was tried for, by file name. Keeps an open app from
  /// importing the same file every minute while part of it is held back.
  var triedRevisions: [String: Date] = [:]
  var lastExportDigest: Data?
  private var observedAt: Date?

  /// Smallest step past a value already seen, so a local change always wins over it even when clocks disagree.
  private static let minimumStep: TimeInterval = 0.001
  /// Messages older than the last look were restored from a backup, not received since.
  private static let arrivalSlack: TimeInterval = 60
  /// Age of a value that was already here when it was first seen, so that nobody knows how old it is.
  /// It loses to any change made since. Of two such values, the preferred one wins.
  private static let unknownAge = Date.distantPast
  private static let preferredUnknownAge = Date.distantPast.addingTimeInterval(1)

  init(deviceID: UUID = UUID()) {
    self.deviceID = deviceID
  }

  /// Ties this memory to the device it is on. Moving to a new phone can copy it there, and two phones
  /// with one identity would keep overwriting the same file and never see each other. The copy starts
  /// a new identity and leaves the first phone's file alone.
  /// - Returns: False when nothing changed.
  mutating func claim(vendorID: UUID?, at now: Date) -> Bool {
    guard let vendorID, vendorID != self.vendorID else { return false }
    if self.vendorID != nil {
      previousIDs[deviceID] = now
      deviceID = UUID()
      lastExportDigest = nil
    }
    self.vendorID = vendorID
    return true
  }

  // MARK: - Local changes

  /// Records what changed and what was deleted here since the last look.
  /// - Parameters:
  ///   - settings: The app's preferences, or empty to leave them out this time.
  ///   - isJoining: True when others already sync. On this device's first sync its values then count as
  ///     oldest, so it takes the settings already in use.
  ///   - erasedRadios: Every time the person erased a radio here together with its data, by `DeviceSyncKey.erasure`.
  mutating func observe(
    _ local: DeviceSyncSnapshot,
    settings: [String: String] = [:],
    isJoining: Bool = false,
    erasedRadios: Set<String> = [],
    at now: Date
  ) {
    takePending(local, settings: settings, at: now)
    observeRecords(local, erasures: erasedRadios)
    let previousRecords = knownRecords
    knownRecords = local.records
    var arrivals = Set(local.conversations.keys).subtracting(previousRecords)
    for (row, conversation) in local.conversations {
      if let rowID = rowIDs[row], rowID != conversation.rowID {
        // Deleted and added again before sync could see it missing.
        forgetConversation(row)
        arrivals.insert(row)
      }
      if arrivals.contains(row), freshSince[row] != nil {
        ignoreValues(of: row, until: now)
      }
    }
    rowIDs = local.conversations.mapValues(\.rowID)
    unread = unread.filter { rowIDs[$0.key] != nil }

    let isFirstJoin = isJoining && observedAt == nil
    let received = receivedRecords(local, known: previousRecords)
    for (row, conversation) in local.conversations {
      // The app never counts what a blocked contact sends.
      let isBlocked = local.values[DeviceSyncKey.register(.isBlocked, of: row)].map(DeviceSyncValue.bool) == true
      let current = isBlocked
        ? DeviceSyncUnread()
        : DeviceSyncUnread(conversation, after: unread[row], arrived: received, now: now)
      unread[row] = current
      observe(String(current.reminder), forKey: DeviceSyncKey.register(.unreadReminder, of: row), arrivals, isFirstJoin, now)
    }
    for (key, value) in local.values.merging(settings, uniquingKeysWith: { first, _ in first }) {
      observe(value, forKey: key, arrivals, isFirstJoin, now)
    }
    observedAt = now
  }

  private mutating func observe(
    _ value: String, forKey key: String, _ arrivals: Set<String>, _ isFirstJoin: Bool, _ now: Date
  ) {
    let row = DeviceSyncRow.parse(registerKey: key)
    guard let current = registers[key] else {
      registers[key] = DeviceSyncRegister(
        value: value, changedAt: firstSeenDate(value, row?.field, isFirstJoin: isFirstJoin, now: now), deviceID: deviceID
      )
      return
    }
    guard current.value != value else { return }
    if let row, arrivals.contains(row.row.key), value == row.field.defaultValue {
      // A conversation that was just added is still at its defaults. Nobody chose those, so they must not
      // replace a mute or nickname set for it on another device.
      return
    }
    let next = current.changedAt.addingTimeInterval(Self.minimumStep)
    // An unblock is only as new as the block it lifts. A block set elsewhere in the meantime stays.
    let isUnblock = row?.field == .isBlocked && !DeviceSyncValue.bool(value)
    registers[key] = DeviceSyncRegister(value: value, changedAt: isUnblock ? next : max(now, next), deviceID: deviceID)
  }

  /// When a value counts as changed the first time it is seen. A default was not chosen here, so it must
  /// not replace a nickname, block, or mute set for the same contact on another device, whose file may
  /// not have arrived yet.
  private func firstSeenDate(_ value: String, _ field: DeviceSyncField?, isFirstJoin: Bool, now: Date) -> Date {
    let isDefault = value == field?.defaultValue
    guard isDefault || isFirstJoin else { return now }
    // With nothing to tell which is newer, a choice wins over no choice, and read wins over unread.
    let isPreferred = field == .unreadReminder ? isDefault : !isDefault
    return isPreferred ? Self.preferredUnknownAge : Self.unknownAge
  }

  private mutating func observeRecords(_ local: DeviceSyncSnapshot, erasures: Set<String>) {
    let erased = Set(erasures.map(DeviceSyncKey.device(ofErasure:)))
    let erasedSince = Set(erasures.subtracting(handledErasures).map(DeviceSyncKey.device(ofErasure:)))
    handledErasures.formUnion(erasures)
    // A radio that was erased and is here again was gone in between, with all it had. Pairing gives it a new
    // row id, and restoring a backup gives it the one it had.
    let returned = Set(local.radioIDs.filter { radio, rowIDs in
      radioIDs[radio].map { erasedSince.contains(radio) || $0.isDisjoint(with: rowIDs) } ?? false
    }.keys)
    if !returned.isEmpty {
      let others = local.records.filter { !returned.contains(DeviceSyncKey.device(ofRecord: $0)) }
      observeRecords(others, erased: erased.union(returned))
      knownRecords = others
    }
    radioIDs = local.radioIDs
    observeRecords(local.records, erased: erased)
  }

  private mutating func observeRecords(_ records: Set<String>, erased: Set<String>) {
    let removed = knownRecords.subtracting(records)
    let removedRadios = Set(removed.filter { $0.hasPrefix(DeviceSyncKey.devicePrefix) })
    if records.isEmpty, removedRadios.isDisjoint(with: erased) {
      // Everything is gone and nobody erased it, so the store was lost. It fills up again from the others.
      guard !removed.isEmpty else { return }
      deletedRecords = []
      freshSince = [:]
      importAgain()
      return
    }
    // What went away together with its radio is not listed by itself, so pairing that radio again brings
    // its history back from the other devices, but not what was deleted before.
    deletedRecords.formUnion(removed.filter { record in
      removedRadios.contains(record) || !removedRadios.contains(DeviceSyncKey.device(ofRecord: record))
    })
    for record in removed where rowIDs[record] != nil {
      forgetConversation(record)
      if removedRadios.contains(DeviceSyncKey.device(ofRecord: record)) {
        // Its settings come back with the radio, like its history.
        freshSince[record] = nil
      }
    }
    forgetDeletions(revivedBy: records)
  }

  /// Starts over with a conversation that was deleted here. A block stays, because deleting someone who is
  /// blocked is not a decision to hear from them again.
  private mutating func forgetConversation(_ row: String) {
    ignoreValues(of: row, until: .distantPast)
    rowIDs[row] = nil
    unread[row] = nil
  }

  private mutating func ignoreValues(of row: String, until date: Date) {
    var latest = max(date, freshSince[row] ?? .distantPast)
    for field in DeviceSyncField.allCases where field != .isBlocked {
      if let register = registers.removeValue(forKey: DeviceSyncKey.register(field, of: row)) {
        latest = max(latest, register.changedAt)
      }
    }
    freshSince[row] = latest
  }

  private func receivedRecords(_ local: DeviceSyncSnapshot, known: Set<String>) -> Set<String> {
    let oldest = observedAt?.addingTimeInterval(-Self.arrivalSlack) ?? .distantPast
    return Set(local.conversations.values.flatMap(\.incoming).filter {
      !known.contains($0.record) && $0.arrivedAt > oldest
    }.map(\.record))
  }

  // MARK: - Merging

  /// Takes every value another device changed more recently.
  mutating func merge(_ incoming: [String: DeviceSyncRegister]) {
    for (key, register) in incoming {
      if let (row, field) = DeviceSyncRow.parse(registerKey: key), field != .isBlocked {
        if field == .unreadCount || field == .unreadMentionCount { continue }
        if deletedRecords.contains(row.key) {
          // It starts fresh if it is ever added again.
          freshSince[row.key] = max(freshSince[row.key] ?? .distantPast, register.changedAt)
        }
        if isDeleted(row.key) { continue }
        if let date = freshSince[row.key], register.changedAt <= date { continue }
      }
      if let current = registers[key], !register.wins(over: current) { continue }
      registers[key] = register
    }
  }

  /// Marks messages read that were read on a device that has them, and adds what arrives with its file.
  /// - Parameters:
  ///   - local: The conversations here, before anything is added.
  ///   - theirUnread: The messages nobody has read there.
  ///   - added: The part of `theirs` that is being added here.
  /// - Returns: What each conversation should show.
  mutating func mergeUnread(
    into local: [String: DeviceSyncConversation],
    from theirs: [String: DeviceSyncConversation],
    unread theirUnread: [String: Set<String>],
    adding added: [String: DeviceSyncConversation]
  ) -> [String: DeviceSyncCounts] {
    var counts: [String: DeviceSyncCounts] = [:]
    for row in Set(local.keys).union(added.keys) {
      if registers[DeviceSyncKey.register(.isBlocked, of: row)].map({ DeviceSyncValue.bool($0.value) }) == true {
        // Blocking someone clears what they sent, here as on the device where it happened.
        unread[row] = DeviceSyncUnread()
        counts[row] = DeviceSyncCounts(unread: 0, mentions: 0)
        continue
      }
      let here = local[row], before = unread[row] ?? DeviceSyncUnread()
      let known = Set(here?.incoming.map(\.id) ?? [])
      let unreadThere = theirUnread[row] ?? []
      let read = before.messages.intersection(theirs[row]?.incoming.map(\.id) ?? []).subtracting(unreadThere)
      let new = Set(added[row]?.incoming.map(\.id) ?? []).subtracting(known).subtracting(before.messages)
        .intersection(unreadThere)

      let reminder = registers[DeviceSyncKey.register(.unreadReminder, of: row)].flatMap { Int($0.value) } ?? 0
      let messages = before.messages.subtracting(read).union(new)
      // What the app has not counted yet cannot come off the number either, or another message would be hidden.
      let uncountedRead = min(max(0, before.messages.count - before.count), read.intersection(before.uncounted).count)
      let count = max(0, before.count - before.reminder - read.count + uncountedRead) + new.count + reminder
      unread[row] = DeviceSyncUnread(messages: messages, count: count, uncounted: before.uncounted.subtracting(read))

      let mentionsRead = here?.incoming.count { $0.isMention && read.contains($0.id) } ?? 0
      let newMentions = added[row]?.incoming.count { $0.isMention && new.contains($0.id) } ?? 0
      counts[row] = DeviceSyncCounts(
        unread: count, mentions: max(0, (here?.mentionCount ?? 0) - mentionsRead) + newMentions
      )
    }
    return counts
  }

  /// Remembers what is here after a merge, without counting it as a local change.
  mutating func adopt(_ local: DeviceSyncSnapshot) {
    knownRecords = local.records
    radioIDs = local.radioIDs
    rowIDs = local.conversations.mapValues(\.rowID)
    forgetDeletions(revivedBy: local.records)
    for (key, value) in local.values where registers[key] == nil {
      registers[key] = DeviceSyncRegister(value: value, changedAt: Self.unknownAge, deviceID: deviceID)
    }
  }

  // MARK: - Crashes

  /// This memory with a note of what is about to be saved.
  func expecting(_ next: DeviceSyncState, addedRecords: Set<String>) -> DeviceSyncState {
    var state = self
    state.pending = Pending(
      registers: next.registers.filter { registers[$0.key] != $0.value },
      unread: next.unread.filter { unread[$0.key] != $0.value },
      addedRecords: addedRecords
    )
    return state
  }

  /// Catches up when the app ended between saving a merge and remembering it.
  private mutating func takePending(_ local: DeviceSyncSnapshot, settings: [String: String], at now: Date) {
    guard let pending else { return }
    self.pending = nil
    let isSaved = !pending.addedRecords.isDisjoint(with: local.records)
    guard isSaved || pending.addedRecords.isEmpty else { return }
    knownRecords.formUnion(pending.addedRecords)
    for (key, register) in pending.registers {
      // Preferences are not part of that save, so for them only a matching value is proof.
      let isConversation = DeviceSyncRow.parse(registerKey: key) != nil
      if (isSaved && isConversation) || (local.values[key] ?? settings[key]) == register.value {
        registers[key] = register
      }
    }
    let received = receivedRecords(local, known: knownRecords)
    for (row, value) in pending.unread {
      // Messages can arrive before the app is opened again. The number then shows them as well, except the
      // ones it may not count yet.
      let arrived = local.conversations[row]?.incoming.filter { received.contains($0.record) } ?? []
      let fewest = value.count + arrived.count { !DeviceSyncUnread.mayBeUncounted($0, at: now) }
      let most = value.count + value.uncounted.count + arrived.count
      let isExpected = local.conversations[row].map { (fewest...most).contains($0.unreadCount) } ?? false
      guard isSaved || isExpected else { continue }
      unread[row] = value
      let reminder = DeviceSyncKey.register(.unreadReminder, of: row)
      registers[reminder] = pending.registers[reminder] ?? registers[reminder]
    }
  }

  // MARK: - Deletions

  /// Whether `record` was removed here, by itself or with its radio.
  func isDeleted(_ record: String) -> Bool {
    deletedRecords.contains(record) || deletedRecords.contains(DeviceSyncKey.device(ofRecord: record))
  }

  private mutating func importAgain() {
    importedRevisions = [:]
    triedRevisions = [:]
  }

  private mutating func forgetDeletions(revivedBy records: Set<String>) {
    let revived = deletedRecords.intersection(records)
    deletedRecords.subtract(revived)
    if revived.contains(where: { $0.hasPrefix(DeviceSyncKey.devicePrefix) }) {
      importAgain()
    }
  }
}

/// The numbers the app shows for a conversation.
struct DeviceSyncCounts: Equatable, Sendable {
  let unread: Int
  let mentions: Int
}

extension DeviceSyncState {
  /// Whether `file` holds something `mode` would take and has not yet.
  func hasNewData(_ file: DeviceSyncFile, named name: String, for mode: DeviceSyncEngine.ImportMode) -> Bool {
    switch mode {
    case .everything: importedRevisions[name] != file.savedAt
    case .valuesOnly: mergedRevisions[name] != file.savedAt
    case .nothing: false
    }
  }
}
