import Foundation

/// Keeps this install in step with the user's other devices through files in a shared folder.
///
/// Each device saves everything it has to its own file and imports the others' files. Messages
/// merge with the backup importer. Settings and read state take the newest change per field.
/// Deleting something affects only the device it was deleted on.
public actor DeviceSyncEngine {
  public struct Peer: Equatable, Sendable {
    public let name: String
    public let savedAt: Date
  }

  /// How much to take from other devices.
  public enum ImportMode: Sendable {
    case everything
    /// Settings and read state of conversations already here. Safe while a radio is connected, when
    /// adding messages and channels is refused for the same reason restoring a backup is.
    case valuesOnly
    /// Only save this device's data.
    case nothing
  }

  public struct Outcome: Sendable {
    public internal(set) var peers: [Peer] = []
    /// Records were added, so every screen must reload.
    public internal(set) var didImportRecords = false
    /// Settings, read state, or delivery marks changed on records already here.
    public internal(set) var didChangeValues = false
    /// Another device has messages that could not be imported yet.
    public internal(set) var hasWaitingMessages = false
    public internal(set) var didSave = false
    public internal(set) var channelSlotsAffected: [UUID: Set<UInt8>] = [:]
    /// The first file or import that failed. The rest of the sync still ran.
    public internal(set) var problem: (any Error)?
  }

  private struct PeerFile {
    let name: String
    let file: DeviceSyncFile
  }

  private let store: any DeviceSyncStore
  private let storage: any DeviceSyncStorage
  private let stateURL: URL
  private let deviceName: String
  private let vendorID: UUID?
  private let erasedRadios: Set<String>
  private let defaults: @Sendable () -> UserDefaults
  private let now: @Sendable () -> Date
  private let logger = PersistentLogger(subsystem: "com.mc1", category: "DeviceSync")

  /// Fixed so an unchanged store always encodes to the same bytes.
  private static let envelopeDate = Date(timeIntervalSince1970: 0)

  /// - Parameters:
  ///   - vendorID: Differs between two phones even when one was set up from the other.
  ///   - erasedRadios: Radios erased here with their data since the last sync, as the store reported them.
  public init(
    persistenceStore: PersistenceStore,
    storage: any DeviceSyncStorage,
    stateURL: URL,
    deviceName: String,
    vendorID: UUID?,
    erasedRadios: Set<String> = []
  ) {
    self.init(
      store: persistenceStore, storage: storage, stateURL: stateURL, deviceName: deviceName,
      vendorID: vendorID, erasedRadios: erasedRadios,
      defaults: { .standard }, now: { .now }
    )
  }

  init(
    store: any DeviceSyncStore,
    storage: any DeviceSyncStorage,
    stateURL: URL,
    deviceName: String,
    vendorID: UUID?,
    erasedRadios: Set<String> = [],
    defaults: @escaping @Sendable () -> UserDefaults,
    now: @escaping @Sendable () -> Date
  ) {
    self.store = store
    self.storage = storage
    self.stateURL = stateURL
    self.deviceName = deviceName
    self.vendorID = vendorID
    self.erasedRadios = erasedRadios
    self.defaults = defaults
    self.now = now
  }

  // MARK: - Sync

  /// Takes what other devices saved, then saves this device's data.
  /// - Parameter mode: Asked right before each import, because a radio can connect at any moment.
  public func sync(mode: @Sendable () async -> ImportMode) async throws -> Outcome {
    var outcome = Outcome()
    var state = loadState()
    let ownName = DeviceSyncFile.name(for: state.deviceID)

    // The slow part comes first, so the store is read and changed in one short stretch afterwards.
    let fileNames = try await storage.fileNames().filter(DeviceSyncFile.isSyncFile)
    let peers = await readPeers(fileNames.filter { $0 != ownName }, outcome: &outcome)

    var newest: [String: DeviceSyncRegister] = [:]
    for peer in peers {
      try? newest.merge(peer.file.decodedRegisters()) { $1.wins(over: $0) ? $1 : $0 }
    }

    // Settings live outside the store, so what this device had at the start is kept to notice when the
    // person changes one during the sync.
    var settings = try currentSettings()
    let own = try await merge(DeviceSyncMerge(
      settings: settings,
      // A file that is listed but not readable yet still means that others were here first.
      isJoining: fileNames.contains { $0 != ownName },
      newestBlocks: newest.filter { DeviceSyncRow.parse(registerKey: $0.key)?.field == .isBlocked },
      erasedRadios: erasedRadios, state: state, now: now(), remember: remember
    ), into: &state, outcome: &outcome)
    var local = own.local
    try applySettings(from: state, over: &settings, outcome: &outcome)

    var isRadioConnected = false
    for peer in peers {
      let importMode = await mode()
      isRadioConnected = isRadioConnected || importMode == .valuesOnly
      guard state.hasNewData(peer.file, named: peer.name, for: importMode) else { continue }
      do {
        if importMode == .everything {
          state.triedRevisions[peer.name] = peer.file.savedAt
        }
        let result = try await merge(DeviceSyncMerge(
          peer: peer.file.contents(withNewest: newest), addsRecords: importMode == .everything,
          state: state, now: now(), remember: remember
        ), into: &state, outcome: &outcome)
        local = result.local
        state.mergedRevisions[peer.name] = peer.file.savedAt
        if importMode == .everything {
          if result.isComplete {
            state.importedRevisions[peer.name] = peer.file.savedAt
          } else {
            outcome.hasWaitingMessages = true
          }
        }
        try applySettings(from: state, over: &settings, outcome: &outcome)
        // After each file, so ending the app repeats as little as possible.
        try saveState(state)
      } catch {
        logger.error("Import from \(peer.file.deviceName) failed: \(error.localizedDescription)")
        outcome.problem = outcome.problem ?? error
      }
    }
    if isRadioConnected {
      // The radio may settle which slot a channel has, so what was held back is worth another try.
      state.triedRevisions = [:]
      outcome.hasWaitingMessages = peers.contains { peer in
        state.hasNewData(peer.file, named: peer.name, for: .everything) && hasMissingMessages(peer, in: local, state: state)
      }
    }
    try saveState(state)

    let file = try DeviceSyncFile(deviceName: deviceName, savedAt: now(), state: state, envelope: local)
    let digest = file.digest
    if digest != state.lastExportDigest || !fileNames.contains(ownName) {
      try await storage.write(file.encoded(), to: ownName)
      state.lastExportDigest = digest
      outcome.didSave = true
    }
    try saveState(state)
    return outcome
  }

  /// Whether another device saved something this one has not taken or tried to take yet.
  public func hasNewData(for mode: ImportMode) async -> Bool {
    let state = loadState()
    let ownName = DeviceSyncFile.name(for: state.deviceID)
    guard let names = try? await storage.fileNames() else { return false }
    for name in names where DeviceSyncFile.isSyncFile(name) && name != ownName {
      guard let file = try? await DeviceSyncFile.decode(storage.read(name)),
            state.hasNewData(file, named: name, for: mode) else { continue }
      if mode != .everything || state.triedRevisions[name] != file.savedAt {
        return true
      }
    }
    return false
  }

  /// Removes this device's file and forgets everything sync remembered. Synced data stays.
  ///
  /// Throws and forgets nothing when the file cannot be removed. It holds messages and channel keys,
  /// and without the memory nobody could tell anymore which file is this device's.
  /// - Returns: The same as `removeOwnFile()`.
  @discardableResult
  public func stop() async throws -> [String] {
    let earlierFiles = try await removeOwnFile()
    try? FileManager.default.removeItem(at: stateURL)
    return earlierFiles
  }

  public var ownFileName: String {
    DeviceSyncFile.name(for: loadState().deviceID)
  }

  /// Takes this device's file out of the folder, for one that is no longer used.
  /// - Returns: Files that may hold this device's data under an identity it had before. The phone this
  ///   one was set up from could also still use them, so they are reported instead of removed.
  @discardableResult
  public func removeOwnFile() async throws -> [String] {
    let earlierFiles = try await earlierFiles()
    if try await hasOwnFile() {
      try await storage.remove(ownFileName)
    }
    return earlierFiles
  }

  public func hasOwnFile() async throws -> Bool {
    try await storage.fileNames().contains(ownFileName)
  }

  private func earlierFiles() async throws -> [String] {
    let names = try await storage.fileNames()
    var earlier: [String] = []
    for (id, date) in loadState().previousIDs {
      let name = DeviceSyncFile.name(for: id)
      guard names.contains(name) else { continue }
      // Another phone that still syncs has saved it since.
      if let file = try? await DeviceSyncFile.decode(storage.read(name)), file.savedAt > date { continue }
      earlier.append(name)
    }
    return earlier
  }

  // MARK: - Import

  private func readPeers(_ names: [String], outcome: inout Outcome) async -> [PeerFile] {
    // All at once, so several files that cannot be downloaded cost one timeout instead of one each.
    let files = await withTaskGroup(of: (String, Result<DeviceSyncFile, any Error>).self) { group in
      for name in names {
        group.addTask { [storage] in
          do {
            return try await (name, .success(DeviceSyncFile.decode(storage.read(name))))
          } catch {
            return (name, .failure(error))
          }
        }
      }
      var files: [String: Result<DeviceSyncFile, any Error>] = [:]
      for await (name, file) in group {
        files[name] = file
      }
      return files
    }

    var peers: [PeerFile] = []
    for name in names.sorted() {
      do {
        guard let file = try files[name]?.get() else { continue }
        peers.append(PeerFile(name: name, file: file))
        outcome.peers.append(Peer(name: file.deviceName, savedAt: file.savedAt))
      } catch {
        logger.warning("Could not read \(name): \(error.localizedDescription)")
        outcome.problem = outcome.problem ?? error
      }
    }
    return peers.sorted { $0.file.savedAt < $1.file.savedAt }
  }

  private func hasMissingMessages(_ peer: PeerFile, in local: AppBackupEnvelope, state: DeviceSyncState) -> Bool {
    guard let theirs = try? parseBackup(data: peer.file.backup) else { return false }
    return theirs.deviceSyncRecords()
      .subtracting(local.deviceSyncRecords())
      .contains { DeviceSyncKey.isMessage($0) && !state.isDeleted($0) }
  }

  private func merge(
    _ merge: DeviceSyncMerge,
    into state: inout DeviceSyncState,
    outcome: inout Outcome
  ) async throws -> DeviceSyncMergeResult {
    let result = try await store.mergeDeviceSync(merge)
    state = result.state
    outcome.channelSlotsAffected.merge(result.imported.channelSlotsAffectedByImport) { $0.union($1) }
    outcome.didImportRecords = outcome.didImportRecords || result.imported.hasRestoredChanges
    outcome.didChangeValues = outcome.didChangeValues || result.didChangeValues
    return result
  }

  // MARK: - Preferences

  private func currentSettings() throws -> [String: String] {
    try BackupUserDefaults.snapshot(from: defaults()).deviceSyncValues()
  }

  /// Writes every preference that changed more recently on another device.
  /// - Parameter seen: The preferences as sync last saw them. One that differs by now was just changed by
  ///   the person, so it stays and counts as a change next time.
  private func applySettings(
    from state: DeviceSyncState,
    over seen: inout [String: String],
    outcome: inout Outcome
  ) throws {
    let current = try currentSettings()
    let newest = state.registers.filter { key, register in
      key.hasPrefix(DeviceSyncKey.settingPrefix) && current[key] != register.value && current[key] == seen[key]
    }.mapValues(\.value)
    guard !newest.isEmpty else { return }
    BackupUserDefaults.applyDeviceSyncValues(newest, to: defaults())
    seen.merge(newest) { $1 }
    outcome.didChangeValues = true
  }

  // MARK: - State

  private func loadState() -> DeviceSyncState {
    var state = savedState()
    if state.claim(vendorID: vendorID, at: now()) {
      // Right away, so a sync that is cut short cannot leave a file behind under a forgotten identity.
      try? saveState(state)
    }
    return state
  }

  private func savedState() -> DeviceSyncState {
    guard let data = try? Data(contentsOf: stateURL) else { return DeviceSyncState() }
    do {
      return try PropertyListDecoder().decode(DeviceSyncState.self, from: data)
    } catch {
      logger.error("Sync state unreadable, starting over: \(error.localizedDescription)")
      // With the same identity if possible, or the old file would stay in the folder as another device's.
      let identity = try? PropertyListDecoder().decode(Identity.self, from: data)
      return DeviceSyncState(deviceID: identity?.deviceID ?? UUID())
    }
  }

  private struct Identity: Decodable {
    let deviceID: UUID
  }

  private var remember: @Sendable (DeviceSyncState) throws -> Void {
    { [stateURL] in try Self.save($0, to: stateURL) }
  }

  private func saveState(_ state: DeviceSyncState) throws {
    try Self.save(state, to: stateURL)
  }

  private static func save(_ state: DeviceSyncState, to stateURL: URL) throws {
    try FileManager.default.createDirectory(
      at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    try encoder.encode(state).write(to: stateURL, options: .atomic)
    // A device restored from another's backup must not take over its identity and file.
    var url = stateURL
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }
}
