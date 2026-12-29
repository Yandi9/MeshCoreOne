import Foundation

extension AppBackupEnvelope {
  /// Each radio's shared key by the id this install gave it.
  var deviceSyncRadioKeys: [UUID: String] {
    Dictionary(
      devices.map { ($0.radioID, DeviceSyncKey.radio($0.publicKey)) },
      uniquingKeysWith: { first, _ in first }
    )
  }

  /// What sync compares with the last time.
  func deviceSyncSnapshot() -> DeviceSyncSnapshot {
    let keys = DeviceSyncRecordKeys(envelope: self)
    var conversations: [String: DeviceSyncConversation] = [:]
    var contactRows: [UUID: String] = [:]
    var channelRows: [DeviceSyncChannelSlot: String] = [:]
    var sessionRows: [UUID: String] = [:]
    for contact in contacts {
      guard let row = keys.contact(contact) else { continue }
      contactRows[contact.id] = row
      conversations[row] = DeviceSyncConversation(
        rowID: contact.id, unreadCount: contact.unreadCount, mentionCount: contact.unreadMentionCount
      )
    }
    for channel in channels {
      guard let row = keys.channel(channel) else { continue }
      channelRows[DeviceSyncChannelSlot(radioID: channel.radioID, index: channel.index)] = row
      conversations[row] = DeviceSyncConversation(
        rowID: channel.id, unreadCount: channel.unreadCount, mentionCount: channel.unreadMentionCount
      )
    }
    for session in remoteNodeSessions {
      guard let row = keys.session(session) else { continue }
      sessionRows[session.id] = row
      conversations[row] = DeviceSyncConversation(rowID: session.id, unreadCount: session.unreadCount)
    }

    for message in messages where message.direction == .incoming {
      let slot = message.channelIndex.map { DeviceSyncChannelSlot(radioID: message.radioID, index: $0) }
      guard let row = message.contactID.flatMap({ contactRows[$0] }) ?? slot.flatMap({ channelRows[$0] }),
            let record = keys.message(message) else { continue }
      conversations[row]?.incoming.append(DeviceSyncIncoming(
        id: message.deviceSyncID, record: record, arrivedAt: message.createdAt, isMention: message.containsSelfMention
      ))
    }
    for message in roomMessages where !message.isFromSelf {
      guard let row = sessionRows[message.sessionID], let record = keys.roomMessage(message) else { continue }
      // A room can send the same message to two devices, and each gives it its own row id.
      conversations[row]?.incoming.append(DeviceSyncIncoming(
        id: message.deduplicationKey, record: record, arrivedAt: message.createdAt, isMention: false
      ))
    }
    for row in conversations.keys {
      conversations[row]?.incoming.sort { ($0.arrivedAt, $0.id) < ($1.arrivedAt, $1.id) }
    }
    return DeviceSyncSnapshot(
      radioIDs: Dictionary(grouping: devices, by: keys.device).mapValues { Set($0.map(\.radioID)) },
      values: deviceSyncValues(), records: deviceSyncRecords(), conversations: conversations
    )
  }

  /// Per-conversation settings, by register key.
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
    }
    for channel in channels {
      guard let radio = radioKeys[channel.radioID] else { continue }
      let row = DeviceSyncRow.channel(radio: radio, secret: channel.secret, index: channel.index)
      values[row.registerKey(.notificationLevel)] = String(channel.notificationLevel.rawValue)
      values[row.registerKey(.isPinned)] = DeviceSyncValue.encode(channel.isPinned)
      values[row.registerKey(.floodScope)] = DeviceSyncValue.encode(channel.floodScope)
    }
    for session in remoteNodeSessions {
      guard let radio = radioKeys[session.radioID] else { continue }
      let row = DeviceSyncRow.session(radio: radio, publicKey: session.publicKey)
      values[row.registerKey(.notificationLevel)] = String(session.notificationLevel.rawValue)
      values[row.registerKey(.isPinned)] = DeviceSyncValue.encode(session.isPinned)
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

  /// How sent messages turned out according to `other`, where that is news here.
  func deviceSyncSendStatuses(from other: AppBackupEnvelope) -> [UUID: DeviceSyncSendStatus] {
    let theirs = Dictionary(
      other.messages.filter { $0.direction == .outgoing }.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    var statuses: [UUID: DeviceSyncSendStatus] = [:]
    for message in messages {
      guard let other = theirs[message.id], other.isLaterSendStatus(than: message) else { continue }
      statuses[message.id] = DeviceSyncSendStatus(status: other.status, timestamp: other.timestamp)
    }
    return statuses
  }

  /// What has to change here for every conversation to have its newest settings and read state.
  func deviceSyncChanges(for plan: DeviceSyncMerge.Plan) -> [DeviceSyncRow: [DeviceSyncField: String]] {
    let here = deviceSyncSnapshot()
    var wanted = plan.state.registers.filter { here.values[$0.key] != nil }.mapValues(\.value)
    var current = here.values
    for (row, conversation) in here.conversations {
      guard let counts = plan.counts[row] else { continue }
      let unread = DeviceSyncKey.register(.unreadCount, of: row), mentions = DeviceSyncKey.register(.unreadMentionCount, of: row)
      wanted[unread] = String(counts.unread)
      wanted[mentions] = String(counts.mentions)
      current[unread] = String(conversation.unreadCount)
      current[mentions] = String(conversation.mentionCount)
    }

    var changes: [DeviceSyncRow: [DeviceSyncField: String]] = [:]
    for (key, value) in wanted where current[key] != value {
      guard let (row, field) = DeviceSyncRow.parse(registerKey: key) else { continue }
      changes[row, default: [:]][field] = value
    }
    return changes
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
  /// The same on every device that has the message, and different from the others in its conversation.
  var deviceSyncID: String {
    deviceSyncContentID ?? id.uuidString
  }

  /// Two devices that each received a message gave it their own row id, and the importer recognizes it by this
  /// key. The contact or slot in front differs between devices. Nil where the row id has to do: for sent
  /// messages, which keep it everywhere, and for pictures, whose key is the same each time one is sent.
  var deviceSyncContentID: String? {
    let conversation = channelIndex.map { "\(DeduplicationKey.channelPrefix)\($0)-" }
      ?? "\(DeduplicationKey.directMessagePrefix)\(contactID?.uuidString ?? DeduplicationKey.unknownContactPlaceholder)-"
    guard direction == .incoming, hasWireSendTime, let key = deduplicationKey, key.hasPrefix(conversation) else {
      return nil
    }
    return String(key.dropFirst(conversation.count))
  }

  /// False while the sending device may still change the message. It arrives with a later file.
  var isSettledForDeviceSync: Bool {
    switch status {
    case .pending, .sending, .retrying: false
    case .sent, .delivered, .failed: true
    }
  }

  /// Whether this copy of a sent message knows more than `other`. Sending again moves the timestamp, so
  /// how an earlier attempt ended never replaces a later one.
  func isLaterSendStatus(than other: MessageDTO) -> Bool {
    guard isSettledForDeviceSync, other.isSettledForDeviceSync else { return false }
    return timestamp == other.timestamp ? sendProgress > other.sendProgress : timestamp > other.timestamp
  }

  private var sendProgress: Int {
    switch status {
    case .pending, .sending, .retrying: 0
    case .sent: 1
    case .failed: 2
    case .delivered: 3
    }
  }
}

/// Builds record keys for one envelope. Nil when a record's radio is unknown, since no other
/// device could tell which radio it belongs to.
private struct DeviceSyncRecordKeys {
  let radio: [UUID: String]
  private let sessionRadio: [UUID: String]
  private let senders: [UUID: String]
  private let channels: [DeviceSyncChannelSlot: String]

  init(envelope: AppBackupEnvelope) {
    let radio = envelope.deviceSyncRadioKeys
    self.radio = radio
    sessionRadio = Dictionary(
      envelope.remoteNodeSessions.compactMap { session in radio[session.radioID].map { (session.id, $0) } },
      uniquingKeysWith: { first, _ in first }
    )
    senders = Dictionary(
      envelope.contacts.map { ($0.id, DeviceSyncKey.sender($0.publicKey)) }, uniquingKeysWith: { first, _ in first }
    )
    channels = Dictionary(
      envelope.channels.map { channel in
        (DeviceSyncChannelSlot(radioID: channel.radioID, index: channel.index),
         DeviceSyncKey.channel(secret: channel.secret, index: channel.index))
      },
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
    radio[dto.radioID].map { radio in
      // The same text can arrive in two conversations in the same second.
      let conversation = dto.contactID.flatMap { senders[$0] }
        ?? dto.channelIndex.flatMap { channels[DeviceSyncChannelSlot(radioID: dto.radioID, index: $0)] }
      let id = conversation.flatMap { conversation in dto.deviceSyncContentID.map { "\(conversation)-\($0)" } }
      return DeviceSyncKey.message(radio: radio, id: id ?? dto.id.uuidString)
    }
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
