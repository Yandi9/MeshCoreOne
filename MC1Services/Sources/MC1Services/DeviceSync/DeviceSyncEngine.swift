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
  private let defaults: @Sendable () -> UserDefaults
  private let now: @Sendable () -> Date
  private let logger = PersistentLogger(subsystem: "com.mc1", category: "DeviceSync")

  /// Fixed so an unchanged store always encodes to the same bytes.
  private static let envelopeDate = Date(timeIntervalSince1970: 0)

  /// - Parameter vendorID: Differs between two phones even when one was set up from the other.
  public init(
    persistenceStore: PersistenceStore,
    storage: any DeviceSyncStorage,
    stateURL: URL,
    deviceName: String,
    vendorID: UUID?
  ) {
    self.init(
      store: persistenceStore, storage: storage, stateURL: stateURL, deviceName: deviceName, vendorID: vendorID,
      defaults: { .standard }, now: { .now }
    )
  }

  init(
    store: any DeviceSyncStore,
    storage: any DeviceSyncStorage,
    stateURL: URL,
    deviceName: String,
    vendorID: UUID?,
    defaults: @escaping @Sendable () -> UserDefaults,
    now: @escaping @Sendable () -> Date
  ) {
    self.store = store
    self.storage = storage
    self.stateURL = stateURL
    self.deviceName = deviceName
    self.vendorID = vendorID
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

    var local = try await store.deviceSyncEnvelope()
    let observedValues = try currentValues(local)
    state.observe(
      values: observedValues, records: local.deviceSyncRecords(),
      // A file that is listed but not readable yet still means that others were here first.
      isJoining: fileNames.contains { $0 != ownName }, at: now()
    )

    var isRadioConnected = false
    for peer in peers {
      let importMode = await mode()
      isRadioConnected = isRadioConnected || importMode == .valuesOnly
      guard state.hasNewData(peer.file, named: peer.name, for: importMode) else { continue }
      do {
        if importMode == .everything {
          local = try await importPeer(peer, state: &state, outcome: &outcome)
        } else {
          try mergeValues(from: peer, into: local, state: &state)
        }
      } catch {
        logger.error("Import from \(peer.file.deviceName) failed: \(error.localizedDescription)")
        outcome.problem = outcome.problem ?? error
      }
    }
    if try await applyNewestValues(from: state, over: local, observed: observedValues) {
      outcome.didChangeValues = true
      local = try await store.deviceSyncEnvelope()
    }
    if isRadioConnected {
      // The radio may settle which slot a channel has, so what was held back is worth another try.
      state.triedRevisions = [:]
      outcome.hasWaitingMessages = peers.contains { peer in
        state.hasNewData(peer.file, named: peer.name, for: .everything) && hasMissingMessages(peer, in: local, state: state)
      }
    }
    if outcome.didImportRecords || outcome.didChangeValues {
      try state.adopt(values: currentValues(local), records: local.deviceSyncRecords())
      try saveState(state)
    }

    let file = try DeviceSyncFile(
      deviceID: state.deviceID, deviceName: deviceName, savedAt: now(),
      registers: state.registers, envelope: local
    )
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
  public func stop() async throws {
    try await removeOwnFile()
    try? FileManager.default.removeItem(at: stateURL)
  }

  /// Takes this device's file out of the folder, for one that is no longer used.
  public func removeOwnFile() async throws {
    guard try await hasOwnFile() else { return }
    try await storage.remove(DeviceSyncFile.name(for: loadState().deviceID))
  }

  public func hasOwnFile() async throws -> Bool {
    try await storage.fileNames().contains(DeviceSyncFile.name(for: loadState().deviceID))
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

  /// Takes settings and read state for conversations already here, and leaves the rest for a full import.
  private func mergeValues(
    from peer: PeerFile,
    into local: AppBackupEnvelope,
    state: inout DeviceSyncState
  ) throws {
    let localValues = local.deviceSyncValues()
    try state.merge(peer.file.decodedRegisters().filter { key, register in
      guard let localValue = localValues[key] else { return key.hasPrefix(DeviceSyncKey.settingPrefix) }
      guard DeviceSyncRow.parse(registerKey: key)?.field.isUnread == true else { return true }
      // More unread than here means a message this device does not have yet. Showing the count without
      // the message would let the person clear it everywhere unseen, so it comes with the message.
      return (Int(register.value) ?? 0) <= (Int(localValue) ?? 0)
    })
    state.mergedRevisions[peer.name] = peer.file.savedAt
  }

  private func hasMissingMessages(_ peer: PeerFile, in local: AppBackupEnvelope, state: DeviceSyncState) -> Bool {
    guard let incoming = try? parseBackup(data: peer.file.backup) else { return false }
    return incoming.deviceSyncRecords()
      .subtracting(local.deviceSyncRecords())
      .contains { DeviceSyncKey.isMessage($0) && !state.isDeleted($0) }
  }

  private func importPeer(
    _ peer: PeerFile,
    state: inout DeviceSyncState,
    outcome: inout Outcome
  ) async throws -> AppBackupEnvelope {
    state.triedRevisions[peer.name] = peer.file.savedAt
    let result = try await store.mergeDeviceSync(DeviceSyncMerge(
      incoming: parseBackup(data: peer.file.backup), registers: peer.file.decodedRegisters(),
      state: state, now: now()
    ))
    outcome.channelSlotsAffected.merge(result.imported.channelSlotsAffectedByImport) { $0.union($1) }
    outcome.didImportRecords = outcome.didImportRecords || result.imported.hasRestoredChanges
    outcome.didChangeValues = outcome.didChangeValues || result.didChangeValues

    state = result.state
    state.mergedRevisions[peer.name] = peer.file.savedAt
    if result.isComplete {
      state.importedRevisions[peer.name] = peer.file.savedAt
    } else {
      outcome.hasWaitingMessages = true
    }
    return result.local
  }

  /// Writes every value that is newer than what the store and preferences hold.
  /// - Parameter observed: The values this sync started from. A setting that differs by now was just
  ///   changed by the user, so it stays and counts as a change next time.
  private func applyNewestValues(
    from state: DeviceSyncState,
    over local: AppBackupEnvelope,
    observed: [String: String]
  ) async throws -> Bool {
    let current = try currentValues(local)
    let changes = local.deviceSyncChanges(from: state)
    let settings = state.registers.filter { key, register in
      key.hasPrefix(DeviceSyncKey.settingPrefix) && current[key] != register.value && current[key] == observed[key]
    }.mapValues(\.value)
    if !changes.isEmpty {
      try await store.applyDeviceSync(changes, seen: current)
    }
    BackupUserDefaults.applyDeviceSyncValues(settings, to: defaults())
    return !changes.isEmpty || !settings.isEmpty
  }

  private func currentValues(_ envelope: AppBackupEnvelope) throws -> [String: String] {
    try envelope.deviceSyncValues().merging(
      BackupUserDefaults.snapshot(from: defaults()).deviceSyncValues(),
      uniquingKeysWith: { first, _ in first }
    )
  }

  // MARK: - State

  private func loadState() -> DeviceSyncState {
    var state = savedState()
    if state.claim(vendorID: vendorID) {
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
      return DeviceSyncState()
    }
  }

  private func saveState(_ state: DeviceSyncState) throws {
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
