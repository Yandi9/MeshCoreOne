import Foundation
import MC1Services
import Observation
import os
import UIKit

/// Runs device sync at the right moments and publishes its status to Settings.
///
/// Other devices' messages are imported before the radio reconnects, because importing is refused
/// while a radio is connected. This device's data is saved when the app leaves the screen, and also
/// while it stays open: on a Mac, and in iPad windows, an app the user is done with often keeps running.
@Observable
@MainActor
final class DeviceSyncController {
  @MainActor
  private enum Timing {
    /// Longest wait for one file while the app opens, so a slow download cannot hold up the radio.
    static let launchTimeoutSeconds = 4
    static let timeoutSeconds = 20
    /// Keeps the opening screen from flashing when a sync takes only a moment.
    static let preparingDelay: Duration = .milliseconds(400)
    static let checkInterval: Duration = .seconds(60)
    static let minimumForegroundGap: TimeInterval = 10
    static let minimumBackgroundGap: TimeInterval = 5 * 60

    /// Shortest time between saves while the app stays open. An iPhone app nearly always leaves the
    /// screen when the user is done, so it saves then and can wait longer in between.
    static let minimumOpenGap: TimeInterval = if ProcessInfo.processInfo.isiOSAppOnMac {
      60
    } else {
      UIDevice.current.userInterfaceIdiom == .pad ? 2 * 60 : 5 * 60
    }
  }

  private(set) var folderURL: URL?
  private(set) var isSyncing = false
  /// True while the app waits for another device's data before it connects to the radio.
  private(set) var isPreparing = false
  private(set) var lastSyncDate: Date?
  private(set) var peers: [DeviceSyncEngine.Peer] = []
  private(set) var hasWaitingMessages = false
  private(set) var problem: (any Error)?
  /// Kept until each file is gone or the person hides the warning.
  private(set) var leftovers: [DeviceSyncLeftover] {
    didSet {
      defaults.set(try? JSONEncoder().encode(leftovers), forKey: AppStorageKey.deviceSyncLeftovers.rawValue)
    }
  }

  var isEnabled: Bool {
    defaults.data(forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue) != nil && folderURL != nil
  }

  var folderName: String {
    guard let folderURL else { return "" }
    return FileManager.default.displayName(atPath: folderURL.path)
  }

  /// Records were added. Called only while no radio is connected.
  @ObservationIgnored var onRecordsImported: () -> Void = {}
  /// Settings or read state changed. A radio may be connected.
  @ObservationIgnored var onValuesChanged: () -> Void = {}
  @ObservationIgnored var onChannelSlotsAffected: ([UUID: Set<UInt8>]) -> Void = { _ in }

  @ObservationIgnored private let connectionManager: ConnectionManager
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let stateURL: URL
  @ObservationIgnored private var lastSyncTask: Task<Void, Never>?
  @ObservationIgnored private var repeatTask: Task<Void, Never>?
  @ObservationIgnored private var hasUnsavedChanges = false
  @ObservationIgnored private var lastSyncedPreferences: BackupUserDefaults?
  @ObservationIgnored private let logger = Logger(subsystem: "com.mc1", category: "DeviceSync")

  init(
    connectionManager: ConnectionManager,
    defaults: UserDefaults,
    stateURL: URL = .applicationSupportDirectory.appending(path: "DeviceSync/state.plist")
  ) {
    self.connectionManager = connectionManager
    self.defaults = defaults
    self.stateURL = stateURL
    lastSyncDate = defaults.object(forKey: AppStorageKey.deviceSyncLastDate.rawValue) as? Date
    leftovers = defaults.data(forKey: AppStorageKey.deviceSyncLeftovers.rawValue)
      .flatMap { try? JSONDecoder().decode([DeviceSyncLeftover].self, from: $0) } ?? []
    restoreFolder()
    connectionManager.persistenceStore.setRadioEraseHandler { [weak self] radio in
      Task { @MainActor in self?.noteErasedRadio(radio) }
    }
  }

  // MARK: - Setup

  /// Starts syncing through a folder from the system folder picker.
  func useFolder(_ url: URL) async {
    let isScoped = url.startAccessingSecurityScopedResource()
    defer {
      if isScoped { url.stopAccessingSecurityScopedResource() }
    }
    do {
      let bookmark = try url.bookmarkData()
      let previousBookmark = defaults.data(forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue)
      let previousURL = folderURL
      defaults.set(bookmark, forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue)
      folderURL = url
      if let previousBookmark, previousURL != url {
        await removeFile(from: previousURL, bookmark: previousBookmark, movingTo: url)
      }
      await syncNow()
      startRepeating()
    } catch {
      problem = error
    }
  }

  /// Stops syncing and removes this device's file. Everything already synced stays on every device.
  ///
  /// Stays on when the file cannot be removed, so the person can try again. A folder that is gone or no
  /// longer shared could never succeed, so then it stops and says that the file may still be there.
  func stop() async {
    repeatTask?.cancel()
    repeatTask = nil
    await enqueue { [self] in
      let bookmark = defaults.data(forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue)
      if let engine = makeEngine(timeoutSeconds: Timing.timeoutSeconds) {
        do {
          let earlierFiles = try await engine.stop()
          leftovers += earlierFiles.map { DeviceSyncLeftover(folderBookmark: bookmark, fileName: $0, isOwn: false) }
        } catch DeviceSyncError.folderUnavailable {
          let fileName = await engine.ownFileName
          leftovers.append(DeviceSyncLeftover(folderBookmark: bookmark, fileName: fileName, isOwn: true))
        } catch {
          logger.error("Sync file could not be removed: \(error.localizedDescription)")
          problem = DeviceSyncError.fileNotRemoved
          startRepeating()
          return
        }
      }
      defaults.removeObject(forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue)
      defaults.removeObject(forKey: AppStorageKey.deviceSyncLastDate.rawValue)
      folderURL = nil
      lastSyncDate = nil
      peers = []
      hasWaitingMessages = false
      problem = nil
    }
  }

  /// Takes this device's file, with its messages and channel keys, out of a folder it no longer uses.
  private func removeFile(from previousURL: URL?, bookmark: Data, movingTo url: URL) async {
    await enqueue { [self] in
      let engine = makeEngine(folderURL: url, timeoutSeconds: Timing.timeoutSeconds)
      do {
        guard let previousURL else { throw DeviceSyncError.folderUnavailable }
        let earlierFiles = try await makeEngine(folderURL: previousURL, timeoutSeconds: Timing.timeoutSeconds).removeOwnFile()
        leftovers += earlierFiles.map { DeviceSyncLeftover(folderBookmark: bookmark, fileName: $0, isOwn: false) }
      } catch {
        logger.error("Sync file could not be removed from the previous folder: \(error.localizedDescription)")
        // Choosing a folder again after it was moved finds the same file in it.
        guard await (try? engine.hasOwnFile()) != true else { return }
        let fileName = await engine.ownFileName
        leftovers.append(DeviceSyncLeftover(folderBookmark: bookmark, fileName: fileName, isOwn: true))
      }
    }
  }

  // MARK: - Files left behind

  /// Tries again to remove files that were left behind, and forgets the ones that are gone.
  func checkLeftovers() async {
    guard !leftovers.isEmpty else { return }
    await enqueue { [self] in await updateLeftovers() }
  }

  func hideLeftoverWarning() {
    leftovers = []
  }

  private func updateLeftovers() async {
    for leftover in leftovers where await isGone(leftover) {
      leftovers.removeAll { $0 == leftover }
    }
  }

  private func isGone(_ leftover: DeviceSyncLeftover) async -> Bool {
    var isStale = false
    guard let bookmark = leftover.folderBookmark,
          let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return false }
    // Sync uses that folder again, and the file with it.
    if leftover.isOwn, url.standardizedFileURL == folderURL?.standardizedFileURL { return true }
    let folder = DeviceSyncFolder(url: url, timeoutSeconds: Timing.launchTimeoutSeconds)
    guard let names = try? await folder.fileNames() else { return false }
    guard names.contains(leftover.fileName) else { return true }
    guard leftover.isOwn else { return false }
    return await (try? folder.remove(leftover.fileName)) != nil
  }

  // MARK: - Triggers

  func syncNow() async {
    await enqueueSync(timeoutSeconds: Timing.timeoutSeconds)
  }

  /// Picks up other devices' data before the radio connects. Returns at once when sync is off.
  func syncBeforeConnecting() async {
    guard isEnabled else { return }
    startRepeating()
    guard importMode == .everything, hasElapsed(Timing.minimumForegroundGap) else { return }
    let reveal = Task {
      try await Task.sleep(for: Timing.preparingDelay)
      // The sync may have finished while this was waiting for its turn, and nothing would hide the screen again.
      try Task.checkCancellation()
      isPreparing = true
    }
    await enqueueSync(timeoutSeconds: Timing.launchTimeoutSeconds)
    reveal.cancel()
    isPreparing = false
  }

  /// Saves this device's data as the app leaves the screen.
  func handleEnterBackground() {
    repeatTask?.cancel()
    repeatTask = nil
    guard isEnabled else { return }
    saveInBackground()
  }

  /// Marks this device's data for saving. In the background it saves right away, a few minutes apart
  /// at most, because the system may not let the app run again.
  func noteChange(isInForeground: Bool) {
    guard isEnabled else { return }
    hasUnsavedChanges = true
    if !isInForeground, hasElapsed(Timing.minimumBackgroundGap) {
      saveInBackground()
    }
  }

  private func saveInBackground() {
    Task {
      await BackgroundTaskRunner.live.run(named: "DeviceSync") {
        // Importing would rebuild screens the user is not looking at. It waits for the next open.
        await enqueueSync(timeoutSeconds: Timing.launchTimeoutSeconds, isSaveOnly: true)
      }
    }
  }

  private func startRepeating() {
    guard repeatTask == nil else { return }
    repeatTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: Timing.checkInterval)
        guard !Task.isCancelled, let self else { return }
        await syncIfNeeded()
      }
    }
  }

  /// Syncs an open app when either side has something new.
  private func syncIfNeeded() async {
    guard isEnabled, let engine = makeEngine(timeoutSeconds: Timing.timeoutSeconds) else { return }
    let hasChanges = hasUnsavedChanges || lastSyncedPreferences != BackupUserDefaults.snapshot(from: defaults)
    if hasChanges, hasElapsed(Timing.minimumOpenGap) {
      await syncNow()
    } else if await engine.hasNewData(for: importMode) {
      await syncNow()
    }
  }

  // MARK: - Sync

  private var importMode: DeviceSyncEngine.ImportMode {
    // A radio that is still connecting can start changing contacts and channels at any moment.
    connectionManager.connectionState == .disconnected ? .everything : .valuesOnly
  }

  private func hasElapsed(_ interval: TimeInterval) -> Bool {
    lastSyncDate.map { abs($0.timeIntervalSinceNow) >= interval } ?? true
  }

  private func enqueueSync(timeoutSeconds: Int, isSaveOnly: Bool = false) async {
    await enqueue { [self] in
      await performSync(timeoutSeconds: timeoutSeconds, isSaveOnly: isSaveOnly)
    }
  }

  /// Runs one piece of folder work at a time, in the order it was asked for.
  private func enqueue<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
    let previous = lastSyncTask
    let task = Task {
      await previous?.value
      isSyncing = true
      defer { isSyncing = false }
      return await work()
    }
    lastSyncTask = Task { _ = await task.value }
    return await task.value
  }

  /// Kept until a sync has seen it. An erased radio must not fill up again from the other devices.
  private func noteErasedRadio(_ erasure: String) {
    erasedRadios.insert(erasure)
  }

  private var erasedRadios: Set<String> {
    get { Set(defaults.stringArray(forKey: AppStorageKey.deviceSyncErasedRadios.rawValue) ?? []) }
    set { defaults.set(newValue.sorted(), forKey: AppStorageKey.deviceSyncErasedRadios.rawValue) }
  }

  private func performSync(timeoutSeconds: Int, isSaveOnly: Bool) async {
    let erased = erasedRadios
    guard let engine = makeEngine(timeoutSeconds: timeoutSeconds) else { return }
    // Cleared first, so a change made during the sync is saved by the next one.
    hasUnsavedChanges = false
    do {
      let outcome = try await engine.sync { [weak self] in
        guard !isSaveOnly else { return .nothing }
        return await self?.importMode ?? .nothing
      }
      peers = outcome.peers
      if !isSaveOnly {
        hasWaitingMessages = outcome.hasWaitingMessages
      }
      problem = outcome.problem
      if !erased.isEmpty {
        erasedRadios.subtract(erased)
      }
      lastSyncDate = .now
      defaults.set(Date.now, forKey: AppStorageKey.deviceSyncLastDate.rawValue)
      if !outcome.channelSlotsAffected.isEmpty {
        onChannelSlotsAffected(outcome.channelSlotsAffected)
      }
      if outcome.didImportRecords {
        onRecordsImported()
      } else if outcome.didChangeValues {
        onValuesChanged()
      }
      lastSyncedPreferences = BackupUserDefaults.snapshot(from: defaults)
      if !isSaveOnly {
        await updateLeftovers()
      }
    } catch {
      hasUnsavedChanges = true
      logger.error("Device sync failed: \(error.localizedDescription)")
      problem = error
    }
  }

  private func makeEngine(timeoutSeconds: Int) -> DeviceSyncEngine? {
    folderURL.map { makeEngine(folderURL: $0, timeoutSeconds: timeoutSeconds) }
  }

  private func makeEngine(folderURL: URL, timeoutSeconds: Int) -> DeviceSyncEngine {
    DeviceSyncEngine(
      persistenceStore: connectionManager.persistenceStore,
      storage: DeviceSyncFolder(url: folderURL, timeoutSeconds: timeoutSeconds),
      stateURL: stateURL,
      deviceName: Self.deviceName,
      vendorID: UIDevice.current.identifierForVendor,
      erasedRadios: erasedRadios
    )
  }

  /// An iPad app on a Mac would otherwise call itself an iPad.
  private static var deviceName: String {
    ProcessInfo.processInfo.isiOSAppOnMac ? "Mac" : UIDevice.current.name
  }

  private func restoreFolder() {
    guard let bookmark = defaults.data(forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue) else { return }
    do {
      var isStale = false
      let url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
      folderURL = url
      if isStale {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
          if isScoped { url.stopAccessingSecurityScopedResource() }
        }
        try defaults.set(url.bookmarkData(), forKey: AppStorageKey.deviceSyncFolderBookmark.rawValue)
      }
    } catch {
      logger.error("Sync folder could not be restored: \(error.localizedDescription)")
      problem = DeviceSyncError.folderUnavailable
    }
  }
}
