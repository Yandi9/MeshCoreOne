import Foundation

/// Brings the message store in line with what this device remembers and, optionally, with another
/// device's file.
///
/// The store works out the plan and saves the result without letting go in between. The person can use
/// the app during an import, so nothing they do may fall between reading and saving.
struct DeviceSyncMerge: Sendable {
  struct Peer: Sendable {
    let envelope: AppBackupEnvelope
    let registers: [String: DeviceSyncRegister]
    /// The messages nobody has read there, by conversation.
    let unread: [String: Set<String>]
  }

  /// Nil to only record what changed here.
  var peer: Peer?
  /// False while a radio is connected. Conversations already here still get settings and read state.
  var addsRecords = false
  var settings: [String: String] = [:]
  var isJoining = false
  /// Every file's newest word on who is blocked. A block that was lifted elsewhere must not take effect
  /// here once more and clear what arrived since.
  var newestBlocks: [String: DeviceSyncRegister] = [:]
  var erasedRadios: Set<String> = []
  /// What this device remembered before.
  let state: DeviceSyncState
  let now: Date
  /// Writes down what is about to be saved, right before that happens.
  let remember: @Sendable (DeviceSyncState) throws -> Void

  struct Plan: Sendable {
    /// Nil when no records are added.
    var envelope: AppBackupEnvelope?
    /// False when a channel was left out, so the file is read again once the slots agree.
    var isComplete = true
    var sendStatuses: [UUID: DeviceSyncSendStatus] = [:]
    var addedRecords: Set<String> = []
    let counts: [String: DeviceSyncCounts]
    let state: DeviceSyncState
  }

  func plan(into local: AppBackupEnvelope) -> Plan {
    var state = state
    let here = local.deviceSyncSnapshot()
    state.observe(here, settings: settings, isJoining: isJoining, erasedRadios: erasedRadios, at: now)
    guard let peer else {
      state.merge(newestBlocks)
      let counts = state.mergeUnread(into: here.conversations, from: [:], unread: [:], adding: [:])
      return Plan(counts: counts, state: state)
    }

    state.merge(peer.registers)
    let prepared = addsRecords ? peer.envelope.preparedForDeviceSync(into: local, deleted: state.deletedRecords) : nil
    let added = prepared?.envelope.deviceSyncSnapshot() ?? DeviceSyncSnapshot()
    let counts = state.mergeUnread(
      into: here.conversations, from: peer.envelope.deviceSyncSnapshot().conversations,
      unread: peer.unread, adding: added.conversations
    )
    return Plan(
      envelope: prepared?.envelope,
      isComplete: prepared?.isComplete ?? true,
      sendStatuses: prepared.map { local.deviceSyncSendStatuses(from: $0.envelope) } ?? [:],
      addedRecords: added.records.subtracting(here.records),
      counts: counts,
      state: state
    )
  }
}

struct DeviceSyncMergeResult: Sendable {
  var state: DeviceSyncState
  var isComplete = true
  var imported = ImportResult()
  /// Settings, read state, or send status changed on records already here.
  var didChangeValues = false
  /// The store right after the merge.
  let local: AppBackupEnvelope
}

/// How sending a message turned out, and the send it belongs to.
struct DeviceSyncSendStatus: Equatable, Sendable {
  let status: MessageStatus
  let timestamp: UInt32
}
