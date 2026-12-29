import Foundation

/// Another device's file, ready to merge into the message store.
///
/// The store works out the plan and saves the result without letting go in between. The person can use
/// the app during an import, and iOS can end it, so neither may fall between reading and saving.
struct DeviceSyncMerge: Sendable {
  let incoming: AppBackupEnvelope
  let registers: [String: DeviceSyncRegister]
  /// What this device remembered when the sync began.
  let state: DeviceSyncState
  let now: Date

  struct Plan: Sendable {
    let envelope: AppBackupEnvelope
    /// False when a channel was left out, so the file is read again once the slots agree.
    let isComplete: Bool
    let sendStatuses: [UUID: DeviceSyncSendStatus]
    let state: DeviceSyncState
  }

  func plan(into local: AppBackupEnvelope) -> Plan {
    var state = state
    // Once more, because the person may have read, renamed, or deleted something since the sync began.
    state.observe(values: local.deviceSyncValues(), records: local.deviceSyncRecords(), isJoining: false, at: now)
    state.merge(registers)
    let prepared = incoming.preparedForDeviceSync(into: local, deleted: state.deletedRecords)
    return Plan(
      envelope: prepared.envelope,
      isComplete: prepared.isComplete,
      sendStatuses: local.deviceSyncSendStatuses(from: prepared.envelope),
      state: state
    )
  }
}

struct DeviceSyncMergeResult: Sendable {
  let state: DeviceSyncState
  let isComplete: Bool
  let imported: ImportResult
  /// Settings, read state, or send status changed on records already here.
  let didChangeValues: Bool
  /// The store right after the merge.
  let local: AppBackupEnvelope
}

/// How sending a message turned out, and the send it belongs to.
struct DeviceSyncSendStatus: Equatable, Sendable {
  let status: MessageStatus
  let timestamp: UInt32
}
