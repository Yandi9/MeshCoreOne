import Foundation
@testable import MC1
@testable import MC1Services
import MC1WatchShared
import MeshCore
import Testing

@Suite("Watch conversations from AppState")
@MainActor
struct AppStateWatchConversationTests {
  private static let radioID = UUID()
  private let isolated = IsolatedUserDefaults()
  private let appState: AppState
  private let services: ServiceContainer
  private let store: PersistenceStore

  init() throws {
    appState = try AppState(
      modelContainer: PersistenceStore.createContainer(inMemory: true),
      isPlaceholder: true,
      defaults: isolated.defaults
    )
    store = appState.connectionManager.persistenceStore
    services = ServiceContainer(session: MeshCoreSession(transport: MockTransport()), dataStore: store, radioID: Self.radioID)
    let device = DeviceDTO(from: Device(radioID: Self.radioID, publicKey: Data(repeating: 0x01, count: 32), nodeName: "Base Camp"))
    appState.connectionManager.persistConnection(deviceID: device.id, radioID: device.radioID, deviceName: device.nodeName)
    appState.connectionManager.setTestState(connectionState: .ready, services: services, connectedDevice: device)
  }

  private func tearDown() {
    appState.shutdown()
    Task { [services] in await services.tearDown() }
  }

  private func saveContact(radioID: UUID = Self.radioID, isBlocked: Bool = false, unreadCount: Int = 0) async throws -> ContactDTO {
    let contact = ContactDTO(
      id: UUID(), radioID: radioID, publicKey: Data((0..<32).map { _ in UInt8.random(in: 0...255) }), name: "Alice",
      typeRawValue: ContactType.chat.rawValue, flags: 0, outPathLength: 0, outPath: Data(),
      lastAdvertTimestamp: 0, latitude: 0, longitude: 0, lastModified: 0, lastHeardTimestamp: nil,
      nickname: nil, isBlocked: isBlocked, isMuted: false, isFavorite: false,
      lastMessageDate: Date(), unreadCount: unreadCount
    )
    try await store.saveContact(contact)
    return contact
  }

  /// Puts a channel into slot 3 the way a sync with the radio does.
  private func saveChannel(name: String, secret: Data) async throws -> ChannelDTO {
    let id = try await store.saveChannel(radioID: Self.radioID, from: ChannelInfo(index: 3, name: name, secret: secret))
    return try #require(try await store.fetchChannel(id: id))
  }

  private func saveMessage(
    _ text: String,
    contactID: UUID? = nil,
    channelIndex: UInt8? = nil,
    age: TimeInterval,
    direction: MessageDirection = .incoming
  ) async throws -> UUID {
    let message = makeMessage(text, contactID: contactID, channelIndex: channelIndex, age: age, direction: direction)
    try await store.saveMessage(message)
    return message.id
  }

  private func makeMessage(
    _ text: String,
    contactID: UUID? = nil,
    channelIndex: UInt8? = nil,
    age: TimeInterval,
    direction: MessageDirection = .incoming
  ) -> MessageDTO {
    let date = Date(timeIntervalSince1970: 1_700_000_000 - age)
    return MessageDTO(
      id: UUID(), radioID: Self.radioID, contactID: contactID, channelIndex: channelIndex, text: text,
      timestamp: UInt32(date.timeIntervalSince1970), createdAt: date, direction: direction, status: .sent,
      textType: .plain, ackCode: nil, pathLength: 0, snr: nil, senderKeyPrefix: nil, senderNodeName: nil,
      isRead: false, replyToID: nil, roundTripTime: nil, heardRepeats: 0, retryAttempt: 0, maxRetryAttempts: 0
    )
  }

  @Test
  func `gives the newest messages, oldest first, without the reactions the iPhone hides`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    for age in 1...WatchConversation.maxMessages + 5 {
      _ = try await saveMessage("\(age)", contactID: contact.id, age: TimeInterval(age * 10))
    }
    let reaction = ReactionParser.buildDMReactionText(emoji: "👍", targetText: "1", targetTimestamp: 1_699_999_990)
    _ = try await saveMessage(reaction, contactID: contact.id, age: 1, direction: .outgoing)

    let conversation = try #require(try await appState.watchConversation(WatchConversationID(kind: .direct, id: contact.id)))

    #expect(conversation.messages.map(\.text) == (1...WatchConversation.maxMessages).reversed().map(String.init))
  }

  @Test
  func `gives a channel's and a room's messages`() async throws {
    defer { tearDown() }
    let channel = ChannelDTO(
      id: UUID(), radioID: Self.radioID, index: 3, name: "Ops", secret: Data(repeating: 0x5A, count: 16),
      isEnabled: true, lastMessageDate: Date(), unreadCount: 0
    )
    try await store.saveChannel(channel)
    _ = try await saveMessage("Here", channelIndex: 3, age: 5)
    _ = try await saveMessage("Elsewhere", channelIndex: 4, age: 1)
    let room = RemoteNodeSessionDTO(
      radioID: Self.radioID, publicKey: Data(repeating: 0xCD, count: 32), name: "Basecamp",
      role: .roomServer, unreadCount: 0, notificationLevel: .all
    )
    try await store.saveRemoteNodeSessionDTO(room)
    for index in 1...45 {
      try await store.saveRoomMessage(RoomMessageDTO(
        sessionID: room.id, authorKeyPrefix: Data([1]), authorName: "Ada", text: "\(index)", timestamp: UInt32(index)
      ))
    }

    let channelMessages = try await appState.watchConversation(Conversation.channel(channel).watchID)?.messages
    let basecamp = try await appState.watchConversation(Conversation.room(room).watchID)

    #expect(channelMessages?.map(\.text) == ["Here"])
    #expect(basecamp?.messages.map(\.text) == (26...45).map(String.init))
    #expect(basecamp?.canReply == false)
  }

  @Test
  func `a blocked, deleted, or foreign conversation stays closed`() async throws {
    defer { tearDown() }
    let blocked = try await saveContact(isBlocked: true)
    let foreign = try await saveContact(radioID: UUID())

    for id in [blocked.id, foreign.id, UUID()] {
      #expect(try await appState.watchConversation(WatchConversationID(kind: .direct, id: id)) == nil)
    }
  }

  @Test
  func `a slot that another channel took is not the channel the watch had open`() async throws {
    defer { tearDown() }
    let family = try await saveChannel(name: "Family", secret: Data(repeating: 0x11, count: 16))
    let id = Conversation.channel(family).watchID
    #expect(try await appState.watchConversation(id)?.name == "Family")

    let replaced = try await saveChannel(name: "Public", secret: Data(repeating: 0x22, count: 16))

    #expect(replaced.id == family.id)
    #expect(try await appState.watchConversation(id) == nil)
    let snapshot = try await appState.makeWatchSnapshot()
    #expect(snapshot.conversations.map(\.conversationID) == [Conversation.channel(replaced).watchID])
    #expect(snapshot.conversations.first?.conversationID != id)
  }

  /// The slot can change hands at any point of the reads, so this tries many.
  @Test
  func `messages of the next channel in a slot are never shown as the last one's`() async throws {
    defer { tearDown() }
    let message = makeMessage("For everyone", channelIndex: 3, age: 1)
    let taker = ChannelInfo(index: 3, name: "Public", secret: Data(repeating: 0x22, count: 16))
    for attempt in 0..<300 {
      let family = try await saveChannel(name: "Family", secret: Data(repeating: 0x11, count: 16))
      let reading = Task { try await appState.watchConversation(Conversation.channel(family).watchID) }
      for _ in 0..<(attempt % 4) {
        await Task.yield()
      }
      // Off the main actor, so both steps can fit between two of the reads.
      try await Task.detached { [store] in
        _ = try await store.saveChannel(radioID: Self.radioID, from: taker)
        try await store.saveMessage(message)
      }.value

      let shown = try await reading.value
      #expect(shown?.messages.isEmpty != false)
    }
  }

  @Test
  func `a conversation counts as read only up to its newest message`() async throws {
    defer { tearDown() }
    let contact = try await saveContact(unreadCount: 2)
    let id = WatchConversationID(kind: .direct, id: contact.id)
    let seen = try await saveMessage("Seen", contactID: contact.id, age: 10)
    let missed = try await saveMessage("Arrived since", contactID: contact.id, age: 1)

    await appState.markReadFromWatch(id, through: seen)
    #expect(try await store.fetchContact(id: contact.id)?.unreadCount == 2)

    await appState.markReadFromWatch(id, through: missed)
    #expect(try await store.fetchContact(id: contact.id)?.unreadCount == 0)
  }

  // MARK: - Sending

  @Test
  func `a message goes through the send queue under its own id, and only once`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    let message = WatchOutgoingMessage(conversation: WatchConversationID(kind: .direct, id: contact.id), text: "On my way")

    #expect(await appState.sendFromWatch(message) == .accepted)
    // The answer was lost and the watch asks again.
    #expect(await appState.sendFromWatch(message) == .accepted)
    appState.connectionManager.setTestState(connectionState: .disconnected)
    #expect(await appState.sendFromWatch(message) == .accepted)

    #expect(try await store.fetchMessages(contactID: contact.id).map(\.id) == [message.id])
    #expect(try await store.fetchPendingSends(radioID: Self.radioID).count == 1)
  }

  @Test
  func `without a radio nothing is stored, and trying again later works`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    let message = WatchOutgoingMessage(conversation: WatchConversationID(kind: .direct, id: contact.id), text: "On my way")

    for state in [DeviceConnectionState.disconnected, .connecting, .connected] {
      appState.connectionManager.setTestState(connectionState: state)
      #expect(await appState.sendFromWatch(message) == .failed(.radioNotConnected))
    }
    #expect(try await store.fetchMessages(contactID: contact.id).isEmpty)

    appState.connectionManager.setTestState(connectionState: .ready)
    #expect(await appState.sendFromWatch(message) == .accepted)
  }

  @Test
  func `refuses what cannot be sent and says why`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    let blocked = try await saveContact(isBlocked: true)
    let foreign = try await saveContact(radioID: UUID())
    func send(_ text: String, to id: UUID, kind: WatchSnapshot.ConversationSummary.Kind = .direct) async -> WatchSendResult {
      await appState.sendFromWatch(WatchOutgoingMessage(conversation: WatchConversationID(kind: kind, id: id), text: text))
    }

    #expect(await send("Hi", to: blocked.id) == .failed(.recipientUnavailable))
    #expect(await send("Hi", to: foreign.id) == .failed(.recipientUnavailable))
    #expect(await send("Hi", to: contact.id, kind: .channel) == .failed(.recipientUnavailable))
    #expect(await send(String(repeating: "x", count: 500), to: contact.id) == .failed(.messageTooLong))
    #expect(try await store.fetchPendingSends(radioID: Self.radioID).isEmpty)
  }

  @Test
  func `offers a reply with the user's plain quick messages`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    let quickReplies = appState.quickRepliesStore
    quickReplies.add(QuickReplyTemplate(kind: .quickMessage, segments: [.text(" On my way ")]))
    quickReplies.add(QuickReplyTemplate(kind: .quickMessage, segments: [.text("On my way")]))
    quickReplies.add(QuickReplyTemplate(kind: .quickMessage, segments: [.text("At "), .token(.time)]))
    quickReplies.add(QuickReplyTemplate(kind: .messageReply, segments: [.text("ack")]))

    let conversation = try #require(try await appState.watchConversation(WatchConversationID(kind: .direct, id: contact.id)))

    #expect(conversation.canReply)
    #expect(conversation.quickMessages == ["test", "On my way"])
  }

  /// The slot keeps its id when the radio puts another channel into it.
  @Test
  func `a message for a channel never goes out on the one that took its slot`() async throws {
    defer { tearDown() }
    let family = try await saveChannel(name: "Family", secret: Data(repeating: 0x11, count: 16))
    let message = WatchOutgoingMessage(conversation: Conversation.channel(family).watchID, text: "The door code is 4711")
    appState.connectionManager.setTestState(connectionState: .disconnected)
    #expect(await appState.sendFromWatch(message) == .failed(.radioNotConnected))

    _ = try await saveChannel(name: "Public", secret: Data(repeating: 0x22, count: 16))
    appState.connectionManager.setTestState(connectionState: .ready)

    #expect(await appState.sendFromWatch(message) == .failed(.recipientUnavailable))
    #expect(try await store.fetchMessages(radioID: Self.radioID, channelIndex: 3).isEmpty)
    #expect(try await store.fetchPendingSends(radioID: Self.radioID).isEmpty)
  }

  @Test
  func `a message this iPhone took does not go out again after it was cleared from the chat`() async throws {
    defer { tearDown() }
    let family = try await saveChannel(name: "Family", secret: Data(repeating: 0x11, count: 16))
    let message = WatchOutgoingMessage(conversation: Conversation.channel(family).watchID, text: "On my way")
    #expect(await appState.sendFromWatch(message) == .accepted)
    try await store.deleteMessagesForChannel(radioID: Self.radioID, channelIndex: 3)

    #expect(await appState.sendFromWatch(message) == .accepted)

    #expect(try await store.fetchMessages(radioID: Self.radioID, channelIndex: 3).isEmpty)
  }

  /// The app can be ended after it stored a message and before it noted that.
  @Test
  func `a message that is stored counts as taken even without a record`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    let stored = makeMessage("On my way", contactID: contact.id, age: 1, direction: .outgoing)
    try await store.saveMessage(stored)
    let message = WatchOutgoingMessage(
      id: stored.id, conversation: WatchConversationID(kind: .direct, id: contact.id), text: "On my way"
    )

    #expect(await appState.sendFromWatch(message) == .accepted)
    #expect(try await store.fetchPendingSends(radioID: Self.radioID).isEmpty)
  }

  @Test
  func `the record of taken messages forgets old ones`() {
    let record = WatchAcceptedSends(defaults: isolated.defaults)
    let old = UUID()
    let recent = UUID()
    record.insert(old, now: Date(timeIntervalSinceNow: -WatchAcceptedSends.lifetime - 1))
    #expect(record.contains(old))

    record.insert(recent)

    #expect(!record.contains(old))
    #expect(record.contains(recent))
  }

  /// "Couldn't be queued" would be a claim: an earlier request may have stored the message.
  @Test
  func `when the store cannot tell, the answer does not claim that the message is unsent`() async throws {
    defer { tearDown() }
    let contact = try await saveContact()
    let message = WatchOutgoingMessage(conversation: WatchConversationID(kind: .direct, id: contact.id), text: "On my way")
    await store.setFetchMessageFaultInjection { throw CocoaError(.fileReadUnknown) }

    #expect(await appState.sendFromWatch(message) == .failed(.noAnswer))

    await store.setFetchMessageFaultInjection(nil)
    #expect(await appState.sendFromWatch(message) == .accepted)
  }
}
