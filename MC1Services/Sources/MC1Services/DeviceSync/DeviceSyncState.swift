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
  private(set) var deviceID: UUID
  /// The phone or tablet this memory was made on, as iOS identifies it to the app.
  private var vendorID: UUID?
  private(set) var registers: [String: DeviceSyncRegister] = [:]
  /// Records present after the last sync.
  private(set) var knownRecords: Set<String> = []
  /// Records removed on this device. They stay removed here even while other devices keep them.
  private(set) var deletedRecords: Set<String> = []
  /// `savedAt` of the last file fully imported, by file name.
  var importedRevisions: [String: Date] = [:]
  /// `savedAt` of the last file whose settings and read state were taken, by file name.
  var mergedRevisions: [String: Date] = [:]
  /// `savedAt` of the last file a full import was tried for, by file name. Keeps an open app from
  /// importing the same file every minute while part of it is held back.
  var triedRevisions: [String: Date] = [:]
  var lastExportDigest: Data?
  private(set) var hasObserved = false

  /// Smallest step past a value already seen, so a local change always wins over it even when clocks disagree.
  private static let minimumStep: TimeInterval = 0.001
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
  mutating func claim(vendorID: UUID?) -> Bool {
    guard let vendorID, vendorID != self.vendorID else { return false }
    if self.vendorID != nil {
      deviceID = UUID()
      lastExportDigest = nil
    }
    self.vendorID = vendorID
    return true
  }

  /// Records local changes and deletions since the last sync.
  /// - Parameter isJoining: True on this device's first sync when others already sync. Its existing
  ///   values then count as oldest, so it takes the settings already in use.
  mutating func observe(values: [String: String], records: Set<String>, isJoining: Bool, at now: Date) {
    if records.isEmpty {
      // An empty store is a reset or a new install, not a decision to delete everything.
      deletedRecords = []
      importAgain()
    } else {
      rememberDeletions(knownRecords.subtracting(records))
      forgetDeletions(revivedBy: records)
    }
    let previousRecords = knownRecords
    knownRecords = records

    let isFirstJoin = isJoining && !hasObserved
    for (key, value) in values {
      guard let current = registers[key] else {
        registers[key] = DeviceSyncRegister(
          value: value, changedAt: firstSeenDate(key, value, isFirstJoin: isFirstJoin, now: now), deviceID: deviceID
        )
        continue
      }
      guard current.value != value, !isUntouchedArrival(key, value, previousRecords) else { continue }
      let changedAt = max(now, current.changedAt.addingTimeInterval(Self.minimumStep))
      registers[key] = DeviceSyncRegister(value: value, changedAt: changedAt, deviceID: deviceID)
    }
    hasObserved = true
  }

  /// When a value counts as changed the first time it is seen. A default was not chosen here, so it must
  /// not replace a nickname, block, or mute set for the same contact on another device, whose file may
  /// not have arrived yet.
  private func firstSeenDate(_ key: String, _ value: String, isFirstJoin: Bool, now: Date) -> Date {
    let field = DeviceSyncRow.parse(registerKey: key)?.field
    let isDefault = value == field?.defaultValue
    guard isDefault || isFirstJoin else { return now }
    // With nothing to tell which is newer, a choice wins over no choice, and read wins over unread.
    let isPreferred = field?.isUnread == true ? isDefault : !isDefault
    return isPreferred ? Self.preferredUnknownAge : Self.unknownAge
  }

  /// True for a conversation the radio just added, still at its defaults. Those are not the user's
  /// choice, so they must not replace a mute or nickname set for it on another device.
  private func isUntouchedArrival(_ key: String, _ value: String, _ previousRecords: Set<String>) -> Bool {
    guard let (row, field) = DeviceSyncRow.parse(registerKey: key) else { return false }
    return !previousRecords.contains(row.key) && value == field.defaultValue
  }

  /// Takes every value another device changed more recently.
  mutating func merge(_ incoming: [String: DeviceSyncRegister]) {
    // A conversation deleted here starts fresh if it is ever added again.
    let kept = incoming.filter { key, _ in
      DeviceSyncRow.parse(registerKey: key).map { !isDeleted($0.row.key) } ?? true
    }
    registers.merge(kept) { local, remote in remote.wins(over: local) ? remote : local }
  }

  /// Remembers records and values that just arrived, without counting them as local changes.
  mutating func adopt(values: [String: String], records: Set<String>) {
    // Keeps what is gone by now, so the next sync finds it missing and remembers the deletion.
    knownRecords.formUnion(records)
    forgetDeletions(revivedBy: records)
    for (key, value) in values where registers[key] == nil {
      registers[key] = DeviceSyncRegister(value: value, changedAt: Self.unknownAge, deviceID: deviceID)
    }
  }

  /// Whether `record` was removed here, by itself or with its radio.
  func isDeleted(_ record: String) -> Bool {
    deletedRecords.contains(record) || deletedRecords.contains(DeviceSyncKey.device(ofRecord: record))
  }

  private mutating func importAgain() {
    importedRevisions = [:]
    triedRevisions = [:]
  }

  private mutating func rememberDeletions(_ removed: Set<String>) {
    guard !removed.isEmpty else { return }
    // What went away together with its radio is not listed by itself, so pairing that radio again brings
    // its history back from the other devices, but not what was deleted before.
    let removedRadios = Set(removed.filter { $0.hasPrefix(DeviceSyncKey.devicePrefix) })
    deletedRecords.formUnion(removed.filter { record in
      removedRadios.contains(record) || !removedRadios.contains(DeviceSyncKey.device(ofRecord: record))
    })
    registers = registers.filter { key, _ in
      DeviceSyncRow.parse(registerKey: key).map { !removed.contains($0.row.key) } ?? true
    }
  }

  private mutating func forgetDeletions(revivedBy records: Set<String>) {
    let revived = deletedRecords.intersection(records)
    deletedRecords.subtract(revived)
    if revived.contains(where: { $0.hasPrefix(DeviceSyncKey.devicePrefix) }) {
      importAgain()
    }
  }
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
