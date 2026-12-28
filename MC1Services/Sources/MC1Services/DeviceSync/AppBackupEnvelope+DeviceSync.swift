import Foundation

extension AppBackupEnvelope {
  /// Each radio's shared key by the id this install gave it.
  var deviceSyncRadioKeys: [UUID: String] {
    Dictionary(
      devices.map { ($0.radioID, DeviceSyncKey.radio($0.publicKey)) },
      uniquingKeysWith: { first, _ in first }
    )
  }

  /// Per-conversation settings and read state, by register key.
  func deviceSyncValues() -> [String: String] {
    let radioKeys = deviceSyncRadioKeys
    var values: [String: String] = [:]

    for contact in contacts {
      guard let radio = radioKeys[contact.radioID] else { continue }
      let row = DeviceSyncRow.contact(radio: radio, publicKey: contact.publicKey)
      values[row.registerKey(.nickname)] = contact.nickname ?? ""
      values[row.registerKey(.isBlocked)] = DeviceSyncValue.encode(contact.isBlocked)
      values[row.registerKey(.isMuted)] = DeviceSyncValue.encode(contact.isMuted)
      values[row.registerKey(.isFavorite)] = DeviceSyncValue.encode(contact.isFavorite)
      values[row.registerKey(.isPinned)] = DeviceSyncValue.encode(contact.isPinned)
      values[row.registerKey(.isMyNode)] = DeviceSyncValue.encode(contact.isMyNode)
      values[row.registerKey(.unreadCount)] = String(contact.unreadCount)
      values[row.registerKey(.unreadMentionCount)] = String(contact.unreadMentionCount)
    }
    for channel in channels {
      guard let radio = radioKeys[channel.radioID] else { continue }
      let row = DeviceSyncRow.channel(radio: radio, secret: channel.secret, index: channel.index)
      values[row.registerKey(.notificationLevel)] = String(channel.notificationLevel.rawValue)
      values[row.registerKey(.isPinned)] = DeviceSyncValue.encode(channel.isPinned)
      values[row.registerKey(.floodScope)] = DeviceSyncValue.encode(channel.floodScope)
      values[row.registerKey(.unreadCount)] = String(channel.unreadCount)
      values[row.registerKey(.unreadMentionCount)] = String(channel.unreadMentionCount)
    }
    for session in remoteNodeSessions {
      guard let radio = radioKeys[session.radioID] else { continue }
      let row = DeviceSyncRow.session(radio: radio, publicKey: session.publicKey)
      values[row.registerKey(.notificationLevel)] = String(session.notificationLevel.rawValue)
      values[row.registerKey(.isPinned)] = DeviceSyncValue.encode(session.isPinned)
      values[row.registerKey(.unreadCount)] = String(session.unreadCount)
    }
    return values
  }

  /// Every record that can be deleted, so a deletion shows up as a missing key.
  func deviceSyncRecords() -> Set<String> {
    let keys = DeviceSyncRecordKeys(envelope: self)
    var records = Set(devices.map(keys.device))
    records.formUnion(contacts.compactMap(keys.contact))
    records.formUnion(channels.compactMap(keys.channel))
    records.formUnion(remoteNodeSessions.compactMap(keys.session))
    records.formUnion(messages.compactMap(keys.message))
    records.formUnion(roomMessages.compactMap(keys.roomMessage))
    records.formUnion(savedTracePaths.compactMap(keys.tracePath))
    records.formUnion(blockedChannelSenders.compactMap(keys.blockedSender))
    records.formUnion(discoveredNodes.compactMap(keys.discoveredNode))
    records.formUnion(nodeStatusSnapshots.map(keys.statusSnapshot))
    return records
  }

  /// This envelope cut down to what `local` should import.
  ///
  /// Leaves out records deleted on this device, messages still being sent, and channels whose slot
  /// holds a different channel here. Importing those would move them to a free slot, and the next
  /// radio sync would clear that slot with their messages in it.
  ///
  /// `isComplete` is false when a channel was left out, so the file is read again once the slots agree.
  func preparedForDeviceSync(
    into local: AppBackupEnvelope,
    deleted: Set<String>
  ) -> (envelope: AppBackupEnvelope, isComplete: Bool) {
    let keys = DeviceSyncRecordKeys(envelope: self)
    func isKept(_ key: String?) -> Bool {
      key.map { !deleted.contains($0) } ?? false
    }

    var result = self
    result.userDefaults = nil
    result.devices = devices.filter { isKept(keys.device($0)) }
    let radioIDs = Set(result.devices.map(\.radioID))

    result.contacts = contacts.filter { radioIDs.contains($0.radioID) && isKept(keys.contact($0)) }
    let contactIDs = Set(result.contacts.map(\.id))

    let localSlots = local.deviceSyncChannelSlots()
    let wanted = channels.filter { radioIDs.contains($0.radioID) && isKept(keys.channel($0)) }
    result.channels = wanted.filter { channel in
      guard let radio = keys.radio[channel.radioID], let slots = localSlots[radio] else { return true }
      let identity = DeviceSyncKey.channel(secret: channel.secret, index: channel.index)
      return slots.values.contains(identity) || slots[channel.index] == nil
    }
    let channelSlots = Set(result.channels.map { DeviceSyncChannelSlot(radioID: $0.radioID, index: $0.index) })

    result.messages = messages.filter { message in
      guard radioIDs.contains(message.radioID), message.isSettledForDeviceSync, isKept(keys.message(message)) else {
        return false
      }
      if let index = message.channelIndex {
        return channelSlots.contains(DeviceSyncChannelSlot(radioID: message.radioID, index: index))
      }
      return message.contactID.map(contactIDs.contains) ?? true
    }
    let messageIDs = Set(result.messages.map(\.id))
    result.messageRepeats = messageRepeats.filter { messageIDs.contains($0.messageID) }
    result.reactions = reactions.filter { messageIDs.contains($0.messageID) }

    result.remoteNodeSessions = remoteNodeSessions.filter { radioIDs.contains($0.radioID) && isKept(keys.session($0)) }
    let sessionIDs = Set(result.remoteNodeSessions.map(\.id))
    result.roomMessages = roomMessages.filter { sessionIDs.contains($0.sessionID) && isKept(keys.roomMessage($0)) }

    result.savedTracePaths = savedTracePaths.filter { radioIDs.contains($0.radioID) && isKept(keys.tracePath($0)) }
    result.blockedChannelSenders = blockedChannelSenders.filter {
      radioIDs.contains($0.radioID) && isKept(keys.blockedSender($0))
    }
    result.discoveredNodes = discoveredNodes.filter { radioIDs.contains($0.radioID) && isKept(keys.discoveredNode($0)) }
    result.nodeStatusSnapshots = nodeStatusSnapshots.filter { isKept(keys.statusSnapshot($0)) }

    result.manifest = BackupManifest(from: result)
    return (result, result.channels.count == wanted.count)
  }

  /// Messages this device sent that are now delivered according to `other`, but not yet here.
  func deviceSyncDeliveries(from other: AppBackupEnvelope) -> Set<UUID> {
    let delivered = Set(other.messages.filter { $0.direction == .outgoing && $0.status == .delivered }.map(\.id))
    guard !delivered.isEmpty else { return [] }
    return Set(messages.filter { $0.status != .delivered && delivered.contains($0.id) }.map(\.id))
  }

  /// The channel in each occupied slot, by radio.
  private func deviceSyncChannelSlots() -> [String: [UInt8: String]] {
    let radioKeys = deviceSyncRadioKeys
    var slots: [String: [UInt8: String]] = [:]
    for channel in channels {
      guard let radio = radioKeys[channel.radioID] else { continue }
      slots[radio, default: [:]][channel.index] = DeviceSyncKey.channel(secret: channel.secret, index: channel.index)
    }
    return slots
  }
}

private struct DeviceSyncChannelSlot: Hashable {
  let radioID: UUID
  let index: UInt8
}

private extension MessageDTO {
  /// False while the sending device may still change the message. It arrives with a later file.
  var isSettledForDeviceSync: Bool {
    switch status {
    case .pending, .sending, .retrying: false
    case .sent, .delivered, .failed: true
    }
  }
}

/// Builds record keys for one envelope. Nil when a record's radio is unknown, since no other
/// device could tell which radio it belongs to.
private struct DeviceSyncRecordKeys {
  let radio: [UUID: String]
  private let sessionRadio: [UUID: String]

  init(envelope: AppBackupEnvelope) {
    let radio = envelope.deviceSyncRadioKeys
    self.radio = radio
    sessionRadio = Dictionary(
      envelope.remoteNodeSessions.compactMap { session in radio[session.radioID].map { (session.id, $0) } },
      uniquingKeysWith: { first, _ in first }
    )
  }

  func device(_ dto: DeviceDTO) -> String {
    DeviceSyncKey.device(radio: DeviceSyncKey.radio(dto.publicKey))
  }

  func contact(_ dto: ContactDTO) -> String? {
    radio[dto.radioID].map { DeviceSyncRow.contact(radio: $0, publicKey: dto.publicKey).key }
  }

  func channel(_ dto: ChannelDTO) -> String? {
    radio[dto.radioID].map { DeviceSyncRow.channel(radio: $0, secret: dto.secret, index: dto.index).key }
  }

  func session(_ dto: RemoteNodeSessionDTO) -> String? {
    radio[dto.radioID].map { DeviceSyncRow.session(radio: $0, publicKey: dto.publicKey).key }
  }

  func message(_ dto: MessageDTO) -> String? {
    radio[dto.radioID].map { DeviceSyncKey.message(radio: $0, id: dto.id) }
  }

  func roomMessage(_ dto: RoomMessageDTO) -> String? {
    sessionRadio[dto.sessionID].map { DeviceSyncKey.roomMessage(radio: $0, id: dto.id) }
  }

  func tracePath(_ dto: SavedTracePathDTO) -> String? {
    radio[dto.radioID].map {
      DeviceSyncKey.record("trace", radio: $0, id: "\(dto.pathBytes.uppercaseHexString())-\(dto.hashSize)")
    }
  }

  func blockedSender(_ dto: BlockedChannelSenderDTO) -> String? {
    radio[dto.radioID].map { DeviceSyncKey.record("blocked", radio: $0, id: dto.name) }
  }

  func discoveredNode(_ dto: DiscoveredNodeDTO) -> String? {
    radio[dto.radioID].map { DeviceSyncKey.record("node", radio: $0, id: dto.publicKey.uppercaseHexString()) }
  }

  func statusSnapshot(_ dto: NodeStatusSnapshotDTO) -> String {
    DeviceSyncKey.record("status", radio: DeviceSyncKey.radio(dto.nodePublicKey), id: dto.id.uuidString)
  }
}
