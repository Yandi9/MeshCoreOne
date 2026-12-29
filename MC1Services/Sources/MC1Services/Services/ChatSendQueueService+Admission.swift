import Foundation

public extension ChatSendQueueService {
  /// Creates and queues a DM. Creation errors throw; enqueue errors retain the saved Message.
  /// A caller that may repeat a request passes its own `messageID` and first checks that no Message has it.
  /// The synchronous callback publishes the Message before queue status events can arrive.
  func enqueueDirectMessage(
    text: String,
    to contact: ContactDTO,
    messageID: UUID = UUID(),
    onMessageCreated: (@MainActor (MessageDTO) -> Void)? = nil
  ) async throws -> ChatSendAdmission {
    guard contact.radioID == radioID, beginAdmission() else {
      throw ChatSendQueueServiceError.notConnected
    }
    defer { finishAdmission() }

    let message = try await messageService.createPendingMessage(text: text, to: contact, messageID: messageID)
    onMessageCreated?(message)
    do {
      try await enqueueDM(DirectMessageEnvelope(messageID: message.id, contactID: contact.id))
      return .queued(message)
    } catch {
      return await recordAdmissionFailure(message: message, error: error)
    }
  }

  /// Creates and queues a channel Message with the same failure and publication contract as a DM.
  func enqueueChannelMessage(
    text: String,
    to channel: ChannelDTO,
    localNodeName: String?,
    messageID: UUID = UUID(),
    onMessageCreated: (@MainActor (MessageDTO) -> Void)? = nil
  ) async throws -> ChatSendAdmission {
    guard channel.radioID == radioID, beginAdmission() else {
      throw ChatSendQueueServiceError.notConnected
    }
    defer { finishAdmission() }

    let message = try await messageService.createPendingChannelMessage(
      text: text, channelIndex: channel.index, radioID: channel.radioID, messageID: messageID
    )
    // The slot may have been emptied or given to another channel since `channel` was read, and the
    // message is stored by slot. A rewrite from here on takes the stored message with it.
    // A failed lookup proves nothing, so the message goes ahead.
    let isTakenOver = try? await channelService.getChannel(
      radioID: channel.radioID, index: channel.index
    )?.secret != channel.secret
    if isTakenOver == true {
      try await dataStore.deleteMessage(id: message.id)
      throw MessageServiceError.channelNotFound
    }
    onMessageCreated?(message)
    do {
      try await enqueueChannel(ChannelMessageEnvelope(
        messageID: message.id,
        channelIndex: channel.index,
        isResend: false,
        messageText: message.text,
        messageTimestamp: message.timestamp,
        localNodeName: localNodeName
      ))
      return .queued(message)
    } catch {
      return await recordAdmissionFailure(message: message, error: error)
    }
  }

  private func recordAdmissionFailure(message: MessageDTO, error: any Error) async -> ChatSendAdmission {
    // A PendingSend saved before retirement remains available to reconnect hydration.
    _ = try? await dataStore.updateMessageStatusUnlessDelivered(id: message.id, status: .failed)
    return .enqueueFailed(message, error: error)
  }
}
