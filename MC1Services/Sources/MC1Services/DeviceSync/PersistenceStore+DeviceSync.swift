import Foundation
import SwiftData

extension PersistenceStore: DeviceSyncStore {
  func deviceSyncEnvelope() throws -> AppBackupEnvelope {
    let snapshot = try fetchBackupExportSnapshot()
    var envelope = AppBackupEnvelope(
      exportDate: Date(timeIntervalSince1970: 0),
      appVersion: Bundle.main.appVersion,
      appBuild: Bundle.main.appBuild,
      // Export mints a new device id every time. A stable one keeps unchanged data byte-identical.
      devices: snapshot.devices.map { device in device.copy { $0.id = device.radioID } },
      contacts: snapshot.contacts,
      channels: snapshot.channels,
      messages: snapshot.messages,
      messageRepeats: snapshot.messageRepeats,
      reactions: snapshot.reactions,
      roomMessages: snapshot.roomMessages,
      remoteNodeSessions: snapshot.remoteNodeSessions,
      savedTracePaths: snapshot.savedTracePaths,
      blockedChannelSenders: snapshot.blockedChannelSenders,
      nodeStatusSnapshots: snapshot.nodeStatusSnapshots,
      discoveredNodes: snapshot.discoveredNodes
    )
    envelope.manifest = BackupManifest(from: envelope)
    return envelope
  }

  func mergeDeviceSync(_ merge: DeviceSyncMerge) throws -> DeviceSyncMergeResult {
    var merge = merge
    merge.erasedRadios.formUnion(erasedRadios)
    let before = try deviceSyncEnvelope()
    let plan = merge.plan(into: before)
    var didChangeValues = false

    var result: DeviceSyncMergeResult
    if let envelope = plan.envelope {
      // The importer never unmutes, unblocks, or marks anything read, so its result must not be saved
      // without the newest values. Otherwise a crash right after would spread the old ones as if they were new.
      let imported = try importBackupDatabase(envelope) {
        didChangeValues = try stageNewestValues(of: plan, from: merge)
      }
      result = try DeviceSyncMergeResult(state: plan.state, imported: imported, local: deviceSyncEnvelope())
    } else {
      try commitDeferredWrites()
      do {
        didChangeValues = try stageNewestValues(of: plan, from: merge)
        if didChangeValues { try modelContext.save() }
      } catch {
        modelContext.rollback()
        throw error
      }
      result = try DeviceSyncMergeResult(state: plan.state, local: didChangeValues ? deviceSyncEnvelope() : before)
    }
    erasedRadios = []
    result.isComplete = plan.isComplete
    result.didChangeValues = didChangeValues
    result.state.adopt(result.local.deviceSyncSnapshot())
    return result
  }

  /// Stages the settings, read state, and send statuses that `plan` brings, without saving them.
  /// - Returns: Whether any of them differ from what the store holds.
  private func stageNewestValues(of plan: DeviceSyncMerge.Plan, from merge: DeviceSyncMerge) throws -> Bool {
    let changes = try deviceSyncConversations().deviceSyncChanges(for: plan)
    try stageDeviceSync(changes)
    try stageSendStatuses(plan.sendStatuses)
    let didChangeValues = !changes.isEmpty || !plan.sendStatuses.isEmpty
    if didChangeValues || plan.envelope != nil {
      try merge.remember(merge.state.expecting(plan.state, addedRecords: plan.addedRecords))
    }
    return didChangeValues
  }

  /// Conversations without their messages, for comparing settings and read state.
  private func deviceSyncConversations() throws -> AppBackupEnvelope {
    try AppBackupEnvelope(
      appVersion: Bundle.main.appVersion,
      appBuild: Bundle.main.appBuild,
      devices: fetchAllDevices(),
      contacts: fetchAllContacts(),
      channels: fetchAllChannels(),
      remoteNodeSessions: fetchAllRemoteNodeSessions()
    )
  }

  private func stageSendStatuses(_ statuses: [UUID: DeviceSyncSendStatus]) throws {
    let messages = try fetchInChunks(keys: Array(statuses.keys)) { chunk in
      try modelContext.fetch(FetchDescriptor(predicate: #Predicate<Message> { chunk.contains($0.id) }))
    }
    for message in messages {
      guard let update = statuses[message.id] else { continue }
      message.status = update.status
      message.timestamp = update.timestamp
    }
  }

  private func stageDeviceSync(_ changes: [DeviceSyncRow: [DeviceSyncField: String]]) throws {
    let radioKeys = try Dictionary(
      modelContext.fetch(FetchDescriptor<Device>()).map { ($0.radioID, DeviceSyncKey.radio($0.publicKey)) },
      uniquingKeysWith: { first, _ in first }
    )
    let kinds = Set(changes.keys.map(\.kind))

    if kinds.contains(.contact) {
      for contact in try modelContext.fetch(FetchDescriptor<Contact>()) {
        guard let radio = radioKeys[contact.radioID] else { continue }
        let row = DeviceSyncRow.contact(radio: radio, publicKey: contact.publicKey)
        for (field, value) in changes[row] ?? [:] {
          apply(field, value, to: contact)
        }
      }
    }
    if kinds.contains(.channel) {
      for channel in try modelContext.fetch(FetchDescriptor<Channel>()) {
        guard let radio = radioKeys[channel.radioID] else { continue }
        let row = DeviceSyncRow.channel(radio: radio, secret: channel.secret, index: channel.index)
        for (field, value) in changes[row] ?? [:] {
          apply(field, value, to: channel)
        }
      }
    }
    if kinds.contains(.session) {
      for session in try modelContext.fetch(FetchDescriptor<RemoteNodeSession>()) {
        guard let radio = radioKeys[session.radioID] else { continue }
        let row = DeviceSyncRow.session(radio: radio, publicKey: session.publicKey)
        for (field, value) in changes[row] ?? [:] {
          apply(field, value, to: session)
        }
      }
    }
  }

  private func apply(_ field: DeviceSyncField, _ value: String, to contact: Contact) {
    switch field {
    case .nickname: contact.nickname = value.isEmpty ? nil : value
    case .isBlocked: contact.isBlocked = DeviceSyncValue.bool(value)
    case .isMuted: contact.isMuted = DeviceSyncValue.bool(value)
    case .isFavorite: contact.isFavorite = DeviceSyncValue.bool(value)
    case .isPinned: contact.isPinned = DeviceSyncValue.bool(value)
    case .isMyNode: contact.isMyNode = DeviceSyncValue.bool(value)
    case .unreadCount: contact.unreadCount = Int(value) ?? contact.unreadCount
    case .unreadMentionCount: contact.unreadMentionCount = Int(value) ?? contact.unreadMentionCount
    case .notificationLevel, .floodScope, .unreadReminder: break
    }
  }

  private func apply(_ field: DeviceSyncField, _ value: String, to channel: Channel) {
    switch field {
    case .notificationLevel:
      channel.notificationLevel = Int(value).flatMap(NotificationLevel.init) ?? channel.notificationLevel
    case .isPinned: channel.isPinned = DeviceSyncValue.bool(value)
    case .floodScope: channel.floodScope = DeviceSyncValue.floodScope(value)
    case .unreadCount: channel.unreadCount = Int(value) ?? channel.unreadCount
    case .unreadMentionCount: channel.unreadMentionCount = Int(value) ?? channel.unreadMentionCount
    case .nickname, .isBlocked, .isMuted, .isFavorite, .isMyNode, .unreadReminder: break
    }
  }

  private func apply(_ field: DeviceSyncField, _ value: String, to session: RemoteNodeSession) {
    switch field {
    case .notificationLevel:
      session.notificationLevel = Int(value).flatMap(NotificationLevel.init) ?? session.notificationLevel
    case .isPinned: session.isPinned = DeviceSyncValue.bool(value)
    case .unreadCount: session.unreadCount = Int(value) ?? session.unreadCount
    case .nickname, .isBlocked, .isMuted, .isFavorite, .isMyNode, .floodScope, .unreadReminder, .unreadMentionCount: break
    }
  }
}
