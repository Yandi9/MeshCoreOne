import Foundation
import MC1WatchShared
import Testing

@Suite("PhoneLink")
@MainActor
struct PhoneLinkTests {
  /// Stands in for the iPhone. Holds requests until the test answers them.
  private final class FakePhone: PhoneSessioning {
    struct Request {
      let content: WatchRequest?
      let reply: ([String: Any]) -> Void
      let fail: (any Error) -> Void
    }

    struct LostError: Error {}

    var canReachPhone = true
    private(set) var requests: [Request] = []

    func sendMessage(
      _ message: [String: Any],
      replyHandler: (([String: Any]) -> Void)?,
      errorHandler: ((any Error) -> Void)?
    ) {
      requests.append(Request(
        content: try? WatchRequest(payload: message), reply: replyHandler ?? { _ in }, fail: errorHandler ?? { _ in }
      ))
    }
  }

  private let phone = FakePhone()
  private let outboxFile = OutboxFile(url: URL.temporaryDirectory.appending(path: "Outbox-\(UUID().uuidString).json"))
  private let link: PhoneLink

  init() {
    link = PhoneLink(session: phone, outboxFile: outboxFile)
  }

  private func snapshot(_ name: String, age: TimeInterval = 0) -> WatchSnapshot {
    WatchSnapshot(date: Date(timeIntervalSinceNow: -age), connection: .connected, deviceName: name, conversations: [])
  }

  private func waitForRequests(_ count: Int) async throws {
    try await waitUntil { phone.requests.count == count }
  }

  @Test
  func `what it shows counts as current only once the iPhone answered`() async throws {
    link.receivedContext(snapshot("Base", age: 3600))
    link.appDidBecomeActive()
    #expect(!link.isCurrent)
    try await waitForRequests(1)

    try phone.requests[0].reply(snapshot("Base").payload())
    try await waitUntil { link.isCurrent && !link.isRefreshing }

    link.phoneReachabilityDidChange(false)
    #expect(!link.isCurrent)
  }

  @Test
  func `a refresh without an answer ends, and an empty answer confirms nothing`() async throws {
    link.requestRefresh()
    try await waitForRequests(1)
    phone.requests[0].fail(FakePhone.LostError())
    try await waitUntil { !link.isRefreshing }

    link.requestRefresh()
    try await waitForRequests(2)
    phone.requests[1].reply([:])
    try await waitUntil { !link.isRefreshing }
    #expect(!link.isCurrent)
  }

  /// The system suspended this app with the first request under way.
  @Test
  func `an answer from before the app was reopened does not pass for a current one`() async throws {
    link.appDidBecomeActive()
    try await waitForRequests(1)
    link.appDidBecomeActive()
    try await waitForRequests(2)

    try phone.requests[0].reply(snapshot("An hour ago", age: 3600).payload())
    try await waitUntil { link.snapshot?.deviceName == "An hour ago" }
    #expect(!link.isCurrent)
    #expect(link.isRefreshing)

    try phone.requests[1].reply(snapshot("Now").payload())
    try await waitUntil { link.isCurrent }
    #expect(link.snapshot?.deviceName == "Now")
  }

  @Test
  func `neither a late answer nor a waiting context replaces something newer`() async throws {
    link.requestRefresh()
    try await waitForRequests(1)
    link.requestRefresh()
    try await waitForRequests(2)
    try phone.requests[1].reply(snapshot("Now").payload())
    try await waitUntil { link.isCurrent }

    link.receivedContext(snapshot("Waited", age: 3600))
    try phone.requests[0].reply(snapshot("Late", age: 1800).payload())
    try await Task.sleep(for: .milliseconds(50))

    #expect(link.snapshot?.deviceName == "Now")
    #expect(link.isCurrent)
  }

  @Test
  func `an answer wins over what was there before even when the iPhone's clock went back`() async throws {
    link.receivedContext(snapshot("Before", age: -7200))
    link.requestRefresh()
    try await waitForRequests(1)
    try phone.requests[0].reply(snapshot("After").payload())

    try await waitUntil { link.isCurrent }
    #expect(link.snapshot?.deviceName == "After")
  }

  /// The dates alone cannot tell whether the clock went back while the request was under way or a
  /// context overtook the answer.
  @Test
  func `the latest answer wins over a context that seems newer, and is checked once more`() async throws {
    link.requestRefresh()
    try await waitForRequests(1)
    link.receivedContext(snapshot("Context", age: -7200))
    try phone.requests[0].reply(snapshot("Answer").payload())
    try await waitForRequests(2)
    #expect(link.snapshot?.deviceName == "Answer")
    #expect(link.isCurrent)

    try phone.requests[1].reply(snapshot("Checked").payload())
    try await waitUntil { !link.isRefreshing }
    #expect(link.snapshot?.deviceName == "Checked")
    #expect(link.isCurrent)
    #expect(phone.requests.count == 2)
  }

  @Test
  func `an answer that comes after the iPhone went out of reach does not pass for a current one`() async throws {
    link.requestRefresh()
    try await waitForRequests(1)
    link.phoneReachabilityDidChange(false)
    #expect(!link.isRefreshing)

    try phone.requests[0].reply(snapshot("Before it left").payload())
    try await waitUntil { link.snapshot != nil }

    #expect(!link.isCurrent)
  }

  // MARK: - Conversations

  private let chat = WatchConversationID(kind: .direct, id: UUID())

  private func conversation(_ texts: String...) -> WatchConversationState {
    .open(WatchConversation(id: chat, name: "Alice", messages: texts.map { WatchMessage(id: UUID(), text: $0, date: .now) }))
  }

  /// Asks for the conversation and answers the request with `respond`.
  private func load(respond: @escaping (FakePhone.Request) throws -> Void) async throws -> Bool {
    let count = phone.requests.count
    let loading = Task { await link.loadConversation(chat) }
    try await waitForRequests(count + 1)
    #expect(phone.requests[count].content == .conversation(chat))
    try respond(phone.requests[count])
    return await loading.value
  }

  @Test
  func `keeps the messages it has when the iPhone cannot tell, and drops them when they are gone`() async throws {
    let first = conversation("Hi")
    let isLoaded = try await load { try $0.reply(first.payload()) }
    #expect(isLoaded)
    #expect(link.conversations[chat] == first)

    let isUnclear = try await load { $0.reply([:]) }
    let isLost = try await load { $0.fail(FakePhone.LostError()) }
    #expect([isUnclear, isLost] == [false, false])
    #expect(link.conversations[chat] == first)

    let gone = WatchConversationState.gone(chat)
    let isGone = try await load { try $0.reply(gone.payload()) }
    #expect(isGone)
    #expect(link.conversations[chat] == .gone(chat))
  }

  // MARK: - Sending

  private var openChat: WatchConversation {
    WatchConversation(id: chat, name: "Alice", messages: [], canReply: true)
  }

  private func messageSent(in request: FakePhone.Request) throws -> WatchOutgoingMessage {
    guard case let .send(message) = request.content else { throw FakePhone.LostError() }
    return message
  }

  @Test
  func `a sent message stays until the conversation shows it`() async throws {
    link.send("  On my way ", to: openChat)
    try await waitForRequests(1)
    let message = try messageSent(in: phone.requests[0])
    #expect(message.text == "On my way")
    #expect(message.conversation == chat)

    try phone.requests[0].reply(WatchSendResult.accepted.payload())
    try await waitForRequests(2)
    #expect(phone.requests[1].content == .conversation(chat))
    #expect(link.outbox.entries.map(\.failure) == [nil])

    let shown = WatchMessage(id: message.id, text: message.text, date: .now, status: .queued)
    try phone.requests[1].reply(WatchConversationState.open(WatchConversation(id: chat, name: "Alice", messages: [shown])).payload())
    try await waitUntil { link.outbox.entries.isEmpty }
  }

  /// An empty reply can follow a try that did arrive, so it must not claim that nothing was sent.
  @Test
  func `without a clear answer a message counts as unconfirmed, and trying again keeps its id`() async throws {
    link.send("On my way", to: openChat)
    try await waitForRequests(1)
    phone.requests[0].reply([:])
    try await waitUntil { link.outbox.entries.first?.failure == .noAnswer }
    let entry = try #require(link.outbox.entries.first)
    // The conversation is loaded after every send.
    try await waitForRequests(2)

    link.sendAgain(entry)
    try await waitForRequests(3)

    #expect(try messageSent(in: phone.requests[2]) == messageSent(in: phone.requests[0]))
    #expect(link.outbox.entries.map(\.failure) == [nil])
  }

  @Test
  func `out of reach, nothing leaves and the message waits to be tried again`() async throws {
    phone.canReachPhone = false
    link.send("On my way", to: openChat)

    try await waitUntil { link.outbox.entries.first?.failure == .phoneUnreachable }
    #expect(phone.requests.isEmpty)
    let entry = try #require(link.outbox.unconfirmed.first)
    #expect(entry.conversationName == "Alice")

    link.discard(entry)
    #expect(link.outbox.entries.isEmpty)
  }

  @Test
  func `a double tap sends once`() async throws {
    link.send("test", to: openChat)
    link.send("test", to: openChat)
    link.send("another", to: openChat)
    try await waitForRequests(2)
    try await Task.sleep(for: .milliseconds(50))

    #expect(try phone.requests.map { try messageSent(in: $0).text } == ["test", "another"])
  }

  @Test
  func `a message without an answer survives a relaunch as unconfirmed`() async throws {
    link.send("On my way", to: openChat)
    try await waitForRequests(1)

    let relaunched = PhoneLink(session: phone, outboxFile: outboxFile)

    #expect(relaunched.outbox.unconfirmed.map(\.failure) == [.noAnswer])
    #expect(relaunched.outbox.unconfirmed.map(\.message) == link.outbox.entries.map(\.message))
  }
}
