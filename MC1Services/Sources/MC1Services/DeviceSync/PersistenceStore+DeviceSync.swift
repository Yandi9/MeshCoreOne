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

  func importDeviceSyncEnvelope(_ envelope: AppBackupEnvelope) throws -> ImportResult {
    try importBackupDatabase(envelope)
  }

  func applyDeviceSync(
    _ changes: [DeviceSyncRow: [DeviceSyncField: String]],
    seen: [String: String],
    deliveredMessageIDs: Set<UUID>
  ) throws {
    let radioKeys = try Dictionary(
      modelContext.fetch(FetchDescriptor<Device>()).map { ($0.radioID, DeviceSyncKey.radio($0.publicKey)) },
      uniquingKeysWith: { first, _ in first }
    )
    let kinds = Set(changes.keys.map(\.kind))

    if kinds.contains(.contact) {
      for contact in try modelContext.fetch(FetchDescriptor<Contact>()) {
        guard let radio = radioKeys[contact.radioID] else { continue }
        let row = DeviceSyncRow.contact(radio: radio, publicKey: contact.publicKey)
        for (field, value) in changes[row] ?? [:]
          where isCurrent(field, unread: contact.unreadCount, mentions: contact.unreadMentionCount, row, seen) {
          apply(field, value, to: contact)
        }
      }
    }
    if kinds.contains(.channel) {
      for channel in try modelContext.fetch(FetchDescriptor<Channel>()) {
        guard let radio = radioKeys[channel.radioID] else { continue }
        let row = DeviceSyncRow.channel(radio: radio, secret: channel.secret, index: channel.index)
        for (field, value) in changes[row] ?? [:]
          where isCurrent(field, unread: channel.unreadCount, mentions: channel.unreadMentionCount, row, seen) {
          apply(field, value, to: channel)
        }
      }
    }
    if kinds.contains(.session) {
      for session in try modelContext.fetch(FetchDescriptor<RemoteNodeSession>()) {
        guard let radio = radioKeys[session.radioID] else { continue }
        let row = DeviceSyncRow.session(radio: radio, publicKey: session.publicKey)
        for (field, value) in changes[row] ?? [:]
          where isCurrent(field, unread: session.unreadCount, mentions: 0, row, seen) {
          apply(field, value, to: session)
        }
      }
    }

    let delivered = try fetchInChunks(keys: Array(deliveredMessageIDs)) { chunk in
      try modelContext.fetch(FetchDescriptor(predicate: #Predicate<Message> { chunk.contains($0.id) }))
    }
    for message in delivered {
      message.status = .delivered
    }
    try modelContext.save()
  }

  /// False for an unread count that changed after sync read it.
  private func isCurrent(
    _ field: DeviceSyncField, unread: Int, mentions: Int, _ row: DeviceSyncRow, _ seen: [String: String]
  ) -> Bool {
    switch field {
    case .unreadCount: seen[row.registerKey(field)] == String(unread)
    case .unreadMentionCount: seen[row.registerKey(field)] == String(mentions)
    default: true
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
    case .notificationLevel, .floodScope: break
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
    case .nickname, .isBlocked, .isMuted, .isFavorite, .isMyNode: break
    }
  }

  private func apply(_ field: DeviceSyncField, _ value: String, to session: RemoteNodeSession) {
    switch field {
    case .notificationLevel:
      session.notificationLevel = Int(value).flatMap(NotificationLevel.init) ?? session.notificationLevel
    case .isPinned: session.isPinned = DeviceSyncValue.bool(value)
    case .unreadCount: session.unreadCount = Int(value) ?? session.unreadCount
    case .nickname, .isBlocked, .isMuted, .isFavorite, .isMyNode, .floodScope, .unreadMentionCount: break
    }
  }
}
