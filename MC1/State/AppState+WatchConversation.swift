import Foundation
import MC1Services
import MC1WatchShared

extension AppState {
  /// The latest messages of a conversation on the current radio. Nil when it is gone, blocked, on
  /// another radio, or its slot now holds another channel. Throws when it cannot be read.
  func watchConversation(_ id: WatchConversationID) async throws -> WatchConversation? {
    guard let store = offlineDataStore, let radioID = currentRadioID,
          let conversation = try await storedConversation(id, radioID: radioID, in: store) else { return nil }
    // The timeline hides some rows, so fetch more than the watch shows.
    let limit = WatchConversation.maxMessages * 2
    let messages: [WatchMessage] = switch conversation {
    case let .direct(contact):
      try await store.fetchMessages(contactID: contact.id, limit: limit)
        .filter { !$0.isHiddenOutgoingReaction(isDM: true) }
        .map { WatchMessage($0) }
    case let .channel(channel):
      try await store.fetchMessages(radioID: radioID, channelIndex: channel.index, limit: limit)
        .filter { !$0.isHiddenOutgoingReaction(isDM: false) }
        .map { WatchMessage($0) }
    case let .room(session):
      try await store.fetchRecentRoomMessages(sessionID: session.id, limit: limit)
        .map { WatchMessage($0) }
    }
    // The radio, or the channel in the slot, can change during the reads.
    guard currentRadioID == radioID,
          try await storedConversation(id, radioID: radioID, in: store) != nil else {
      return try await watchConversation(id)
    }
    return WatchConversation(
      id: id,
      name: conversation.displayName,
      messages: messages,
      canReply: conversation.messageRecipient != nil,
      quickMessages: watchQuickMessages
    )
  }

  /// Queues a message from the watch, unless this iPhone took it before.
  func sendFromWatch(_ message: WatchOutgoingMessage) async -> WatchSendResult {
    let acceptedSends = WatchAcceptedSends(defaults: defaults)
    guard !acceptedSends.contains(message.id) else { return .accepted }
    let result = await queueFromWatch(message)
    if result == .accepted {
      acceptedSends.insert(message.id)
    }
    return result
  }

  /// Uses the Send Message shortcut's durable path, so the message shows in the iPhone chat with the
  /// usual status and retries.
  private func queueFromWatch(_ message: WatchOutgoingMessage) async -> WatchSendResult {
    // Stored before this app could note that it took it, for example because it was ended.
    let store = connectionManager.persistenceStore
    do {
      guard try await store.fetchMessage(id: message.id) == nil else { return .accepted }
    } catch {
      return .failed(.noAnswer)
    }
    // The watch cannot bring the iPhone app forward, so every rung that needs that fails here.
    switch SendMessageIntent.route(for: connectionState) {
    case .headlessQueue, .queueAfterSync: break
    case .foregroundEscalate, .notConnected: return .failed(.radioNotConnected)
    }
    guard let radioID = currentRadioID else { return .failed(.radioNotConnected) }
    do {
      guard let recipient = try await storedConversation(
        message.conversation, radioID: radioID, in: store
      )?.messageRecipient else { return .failed(.recipientUnavailable) }
      switch try await SendMessageIntent.performSend(
        message: message.text, recipient: recipient, messageID: message.id, in: self
      ) {
      case .queued: return .accepted
      case .mustForeground: return .failed(.radioNotConnected)
      }
    } catch {
      return await watchResult(of: message, after: error, in: store)
    }
  }

  /// A send can fail after the message was stored. The conversation then shows it as failed, and the
  /// iPhone can retry it.
  private func watchResult(
    of message: WatchOutgoingMessage,
    after error: any Error,
    in store: PersistenceStore
  ) async -> WatchSendResult {
    do {
      guard try await store.fetchMessage(id: message.id) == nil else { return .accepted }
      return .failed(WatchSendFailure(SendMessageIntent.mapToIntentError(error)))
    } catch {
      return .failed(.noAnswer)
    }
  }

  /// Marks a conversation read once the watch has shown it. Does nothing when a newer message
  /// arrived since: the user has not seen that one.
  func markReadFromWatch(_ id: WatchConversationID, through messageID: UUID) async {
    guard let shown = try? await watchConversation(id), shown.messages.last?.id == messageID,
          let store = offlineDataStore, let radioID = currentRadioID,
          let conversation = try? await storedConversation(id, radioID: radioID, in: store) else { return }
    await markNotificationAsRead(systemOperations: .live) { store in
      switch conversation {
      case let .direct(contact):
        try? await store.setContactReadState(contact.id, isRead: true)
        return await NotificationService.deliveredNotificationIdentifiers(forContactID: contact.id)
      case let .channel(channel):
        try? await store.setChannelReadState(channel.id, isRead: true)
        return await NotificationService.deliveredNotificationIdentifiers(forChannelIndex: channel.index, radioID: radioID)
      case let .room(session):
        try? await store.setRoomReadState(session.id, isRead: true)
        return await NotificationService.deliveredNotificationIdentifiers(forRoomSessionID: session.id)
      }
    }
  }

  /// Quick messages without placeholders, which only the iPhone can fill in.
  private var watchQuickMessages: [String] {
    var seen: Set<String> = []
    return quickRepliesStore.standaloneTemplates
      .filter { !$0.hasContextTokens }
      .map { $0.plainText.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }
  }

  /// The chat-list row behind `id`, by the Chats list's own rules.
  private func storedConversation(
    _ id: WatchConversationID,
    radioID: UUID,
    in store: PersistenceStore
  ) async throws -> Conversation? {
    let rows: [Conversation]
    switch id.kind {
    case .direct:
      guard let contact = try await store.fetchContact(id: id.id), contact.radioID == radioID else { return nil }
      rows = Conversation.chatListRows(contacts: [contact], channels: [], rooms: [])
    case .channel:
      guard let channel = try await store.fetchChannel(id: id.id), channel.radioID == radioID else { return nil }
      rows = Conversation.chatListRows(contacts: [], channels: [channel], rooms: [])
    case .room:
      guard let session = try await store.fetchRemoteNodeSession(id: id.id),
            session.radioID == radioID, session.isRoom else { return nil }
      rows = Conversation.chatListRows(contacts: [], channels: [], rooms: [session])
    }
    return rows.first { $0.watchID == id }
  }
}

extension Conversation {
  /// What the watch calls this conversation.
  var watchID: WatchConversationID {
    switch self {
    case let .direct(contact):
      WatchConversationID(kind: .direct, id: contact.id)
    case let .channel(channel):
      WatchConversationID(
        kind: .channel,
        id: channel.id,
        channelDigest: channelSecretDigestHex(radioID: channel.radioID, secret: channel.secret)
      )
    case let .room(session):
      WatchConversationID(kind: .room, id: session.id)
    }
  }
}

private extension Conversation {
  /// Where a message from the watch goes. Nil for rooms, whose messages do not use the send queue.
  var messageRecipient: MessageRecipient? {
    switch self {
    case let .direct(contact): contact.type == .chat ? .contact(contact) : nil
    case let .channel(channel): .channel(channel)
    case .room: nil
    }
  }
}

private extension WatchSendFailure {
  init(_ error: IntentError) {
    switch error {
    case .notConnected: self = .radioNotConnected
    case .invalidRecipient: self = .recipientUnavailable
    case .messageTooLong: self = .messageTooLong
    case .sendFailed, .advertFailed, .sessionError: self = .notQueued
    }
  }
}
