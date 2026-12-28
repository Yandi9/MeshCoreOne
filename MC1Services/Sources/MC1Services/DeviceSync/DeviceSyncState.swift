import Foundation

/// One synced value, when it last changed, and on which device. The newest change wins everywhere.
struct DeviceSyncRegister: Codable, Equatable, Sendable {
  var value: String
  var changedAt: Date
  var deviceID: UUID

  func wins(over other: DeviceSyncRegister) -> Bool {
    changedAt == other.changedAt
      ? deviceID.uuidString > other.deviceID.uuidString
      : changedAt > other.changedAt
  }
}

/// What this device remembers between syncs. Changes and deletions are found by comparing the
/// store with this memory, so no code that edits the store has to report to sync.
struct DeviceSyncState: Codable, Equatable, Sendable {
  let deviceID: UUID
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

  init(deviceID: UUID = UUID()) {
    self.deviceID = deviceID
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
      deletedRecords.formUnion(knownRecords.subtracting(records))
      forgetDeletions(revivedBy: records)
    }
    let previousRecords = knownRecords
    knownRecords = records

    let newValueDate = isJoining && !hasObserved ? Date.distantPast : now
    for (key, value) in values {
      guard let current = registers[key] else {
        registers[key] = DeviceSyncRegister(value: value, changedAt: newValueDate, deviceID: deviceID)
        continue
      }
      guard current.value != value, !isUntouchedArrival(key, value, previousRecords) else { continue }
      let changedAt = max(now, current.changedAt.addingTimeInterval(Self.minimumStep))
      registers[key] = DeviceSyncRegister(value: value, changedAt: changedAt, deviceID: deviceID)
    }
    hasObserved = true
  }

  /// True for a conversation the radio just added, still at its defaults. Those are not the user's
  /// choice, so they must not replace a mute or nickname set for it on another device.
  private func isUntouchedArrival(_ key: String, _ value: String, _ previousRecords: Set<String>) -> Bool {
    guard let (row, field) = DeviceSyncRow.parse(registerKey: key) else { return false }
    return !previousRecords.contains(row.key) && value == field.defaultValue
  }

  /// Takes every value another device changed more recently.
  mutating func merge(_ incoming: [String: DeviceSyncRegister]) {
    registers.merge(incoming) { local, remote in remote.wins(over: local) ? remote : local }
  }

  /// Remembers records and values that just arrived, without counting them as local changes.
  mutating func adopt(values: [String: String], records: Set<String>) {
    knownRecords = records
    forgetDeletions(revivedBy: records)
    for (key, value) in values where registers[key] == nil {
      registers[key] = DeviceSyncRegister(value: value, changedAt: .distantPast, deviceID: deviceID)
    }
  }

  private mutating func importAgain() {
    importedRevisions = [:]
    triedRevisions = [:]
  }

  private mutating func forgetDeletions(revivedBy records: Set<String>) {
    // Pairing a removed radio again brings back its history from the other devices.
    let revivedRadios = Set(
      deletedRecords.intersection(records)
        .filter { $0.hasPrefix(DeviceSyncKey.devicePrefix) }
        .map { String($0.dropFirst(DeviceSyncKey.devicePrefix.count)) }
    )
    deletedRecords.subtract(records)
    guard !revivedRadios.isEmpty else { return }
    importAgain()
    deletedRecords = deletedRecords.filter { record in
      let parts = record.split(separator: Character(DeviceSyncKey.separator), maxSplits: 2)
      return parts.count < 2 || !revivedRadios.contains(String(parts[1]))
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
