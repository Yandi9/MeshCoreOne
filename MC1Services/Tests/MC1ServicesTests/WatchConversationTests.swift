import Foundation
@testable import MC1Services
import MC1WatchShared
import Testing

@Suite("WatchConversation")
struct WatchConversationTests {
  private let channel = WatchConversationID(kind: .channel, id: UUID(), channelDigest: "5a5a")

  @Test
  func `requests and conversations survive the trip`() throws {
    let message = WatchMessage(id: UUID(), text: "Net check 👍", date: Date(timeIntervalSince1970: 1_700_000_000), sender: "Ridge")
    let states: [WatchConversationState] = [
      .open(WatchConversation(id: channel, name: "Ops", messages: [message], canReply: true, quickMessages: ["test"])),
      .gone(channel)
    ]
    let requests: [WatchRequest] = [
      .conversation(channel),
      .markRead(channel, through: message.id),
      .send(WatchOutgoingMessage(conversation: channel, text: "On my way"))
    ]

    for state in states {
      let payload = try state.payload()
      #expect(PropertyListSerialization.propertyList(payload, isValidFor: .binary))
      #expect(try WatchConversationState(payload: payload) == state)
      #expect(try WatchSnapshot(payload: payload) == nil)
      #expect(state.id == channel)
    }
    for result in [WatchSendResult.accepted, .failed(.messageTooLong)] {
      #expect(try WatchSendResult(payload: result.payload()) == result)
    }
    for request in requests {
      let payload = try request.payload()
      #expect(PropertyListSerialization.propertyList(payload, isValidFor: .binary))
      #expect(try WatchRequest(payload: payload) == request)
    }
  }

  /// The iPhone keeps a channel's id when another channel takes its slot on the radio.
  @Test
  func `the same slot with another secret is another conversation`() throws {
    func summary(_ digest: String) -> WatchSnapshot.ConversationSummary {
      WatchSnapshot.ConversationSummary(
        id: channel.id, kind: .channel, name: "Ops", lastMessageDate: nil, unreadCount: 0, channelDigest: digest
      )
    }
    let snapshot = WatchSnapshot(connection: .connected, deviceName: nil, conversations: [summary("5a5a")])

    let decoded = try #require(try WatchSnapshot(payload: snapshot.payload()))

    #expect(decoded.conversations.map(\.conversationID) == [channel])
    #expect(summary("6b6b").conversationID != channel)
  }

  @Test
  func `keeps the newest messages`() {
    let messages = (0..<WatchConversation.maxMessages + 3).map {
      WatchMessage(id: UUID(), text: "\($0)", date: Date(timeIntervalSince1970: Double($0)))
    }

    #expect(WatchConversation(id: channel, name: "Ops", messages: messages).messages == messages.suffix(WatchConversation.maxMessages))
  }

  /// WatchConnectivity refuses live messages above 64 KB.
  @Test
  func `the largest conversation fits a live message`() throws {
    let messages = (0..<WatchConversation.maxMessages).map { _ in
      WatchMessage(id: UUID(), text: String(repeating: "🛰️", count: 60), date: .now, sender: String(repeating: "W", count: 32), status: .delivered)
    }
    let payload = try WatchConversationState.open(WatchConversation(id: channel, name: "Ops", messages: messages)).payload()

    #expect(try #require(payload[WatchConversationState.payloadKey] as? Data).count < 32 * 1024)
  }

  @Test
  func `codes arrive as words and mentions as names`() {
    let texts = [
      "MECP/0/M01 anyone?",
      "sq1:#fKAyc7W0pXd1Em&+\"uJPY\"",
      "im4:S[wr7*}F]C)qzB$geYLC[N;DH\"~MdZ4^Vt6D=N7y49>]XBco_wR|x(YYqbUgg4B[^yTy3+T|eLd(wioM?ttPFlwJS,<:BIP#671iF,s/H:SK`ICjcEfRTD5I#i|b&>%uXeKNrp8U~$fCAA",
      "@[Base Camp] and @[Ada]: copy"
    ].map { WatchMessage(MessageDTO.testDirectMessage(text: $0, direction: .incoming)).text }

    #expect(!texts[0].contains("MECP/"))
    #expect(texts[1] == "Music sequence")
    #expect(texts[2] == "Pixel drawing")
    #expect(texts[3] == "@Base Camp and @Ada: copy")
  }

  @Test
  func `only own messages carry a status, and a queued one never reads as sent`() {
    let expected: [(MessageStatus, WatchMessage.Status)] = [
      (.pending, .queued), (.sending, .sending), (.retrying, .sending),
      (.sent, .sent), (.delivered, .delivered), (.failed, .failed)
    ]
    for (status, shown) in expected {
      #expect(WatchMessage(MessageDTO.testDirectMessage(status: status)).status == shown)
    }
    let incoming = WatchMessage(MessageDTO.testDirectMessage(direction: .incoming, status: .delivered))
    #expect(incoming.status == nil)
    #expect(!incoming.isOutgoing)
  }

  @Test
  func `room messages name others but not the user`() {
    let other = RoomMessageDTO(sessionID: UUID(), authorKeyPrefix: Data([1]), authorName: "Ada", text: "Hi", timestamp: 1)
    let own = RoomMessageDTO(sessionID: UUID(), authorKeyPrefix: Data([2]), authorName: "Me", text: "Hi", timestamp: 2, isFromSelf: true, status: .sent)

    #expect(WatchMessage(other).sender == "Ada")
    #expect(WatchMessage(other).status == nil)
    #expect(WatchMessage(own).sender == nil)
    #expect(WatchMessage(own).status == .sent)
  }
}
