import Foundation
import MC1WatchShared
import Testing

@Suite("WatchOutbox")
struct WatchOutboxTests {
  private let chat = WatchConversationID(kind: .direct, id: UUID())
  private let message: WatchOutgoingMessage

  init() {
    message = WatchOutgoingMessage(conversation: chat, text: "On my way")
  }

  private func conversation(_ id: WatchConversationID? = nil, showing ids: [UUID] = []) -> WatchConversationState {
    .open(WatchConversation(
      id: id ?? chat, name: "Alice", messages: ids.map { WatchMessage(id: $0, text: "", date: .now, status: .queued) }
    ))
  }

  @Test
  func `a message that was not sent stays with its reason and keeps its id when tried again`() {
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    #expect(outbox.entries.map(\.failure) == [nil])

    outbox.finish(message.id, with: .failed(.phoneUnreachable))
    outbox.reconcile(with: conversation())
    #expect(outbox.entries.map(\.failure) == [.phoneUnreachable])

    outbox.begin(message, conversationName: "Alice")
    #expect(outbox.entries.map(\.failure) == [nil])
    #expect(outbox.entries.map(\.id) == [message.id])
  }

  @Test
  func `an accepted message stays until the iPhone's list arrives, even when that no longer shows it`() {
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    outbox.finish(message.id, with: .accepted)
    outbox.reconcile(with: conversation(WatchConversationID(kind: .direct, id: UUID())))
    #expect(outbox.entries.count == 1)

    outbox.reconcile(with: conversation(showing: [UUID()]))
    #expect(outbox.entries.isEmpty)
  }

  @Test
  func `when a conversation is gone, only what the iPhone has not taken stays`() {
    let accepted = WatchOutgoingMessage(conversation: chat, text: "Accepted")
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    outbox.finish(message.id, with: .failed(.recipientUnavailable))
    outbox.begin(accepted, conversationName: "Alice")
    outbox.finish(accepted.id, with: .accepted)
    #expect(outbox.unconfirmed.map(\.id) == [message.id])

    outbox.reconcile(with: .gone(chat))

    #expect(outbox.entries.map(\.id) == [message.id])
    #expect(outbox.entries.map(\.conversationName) == ["Alice"])
  }

  @Test
  func `a text counts as being sent only while it is under way to that conversation`() {
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    #expect(outbox.isSending(message.text, to: chat))
    #expect(!outbox.isSending("Something else", to: chat))
    #expect(!outbox.isSending(message.text, to: WatchConversationID(kind: .direct, id: UUID())))

    outbox.finish(message.id, with: .failed(.radioNotConnected))
    #expect(!outbox.isSending(message.text, to: chat))

    // Accepted, but the conversation could not be loaded afterwards: the entry is still here.
    outbox.begin(message, conversationName: "Alice")
    outbox.finish(message.id, with: .accepted)
    #expect(!outbox.isSending(message.text, to: chat))
  }

  @Test
  func `a message whose answer was lost disappears once the iPhone shows it`() {
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    outbox.finish(message.id, with: .failed(.noAnswer))

    outbox.reconcile(with: conversation(showing: [message.id]))

    #expect(outbox.entries.isEmpty)
  }

  @Test
  func `an unconfirmed message is never called unsent until the iPhone says so`() {
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    outbox.finish(message.id, with: .failed(.noAnswer))
    outbox.begin(message, conversationName: "Alice")
    outbox.finish(message.id, with: .failed(.phoneUnreachable))
    #expect(outbox.entries.map(\.failure) == [.noAnswer])

    // The iPhone answered: it does not have the message. From here on "not sent" is the truth.
    outbox.finish(message.id, with: .failed(.radioNotConnected))
    outbox.finish(message.id, with: .failed(.phoneUnreachable))
    #expect(outbox.entries.map(\.failure) == [.phoneUnreachable])
  }

  @Test
  func `a relaunch turns messages under way into unconfirmed ones`() throws {
    let accepted = WatchOutgoingMessage(conversation: chat, text: "Accepted")
    let tooLong = WatchOutgoingMessage(conversation: chat, text: "Too long")
    var outbox = WatchOutbox()
    for each in [message, accepted, tooLong] {
      outbox.begin(each, conversationName: "Alice")
    }
    outbox.finish(accepted.id, with: .accepted)
    outbox.finish(tooLong.id, with: .failed(.messageTooLong))

    var restored = try JSONDecoder().decode(WatchOutbox.self, from: JSONEncoder().encode(outbox))
    #expect(restored == outbox)
    restored.interrupt()

    #expect(restored.entries.map(\.message) == [message, tooLong])
    #expect(restored.entries.map(\.failure) == [.noAnswer, .messageTooLong])
    restored.finish(message.id, with: .failed(.phoneUnreachable))
    #expect(restored.entries.first?.failure == .noAnswer)
  }

  @Test
  func `a discarded message is gone, and a late answer does not bring it back`() {
    var outbox = WatchOutbox()
    outbox.begin(message, conversationName: "Alice")
    outbox.remove(message.id)
    outbox.finish(message.id, with: .failed(.noAnswer))

    #expect(outbox.entries.isEmpty)
  }
}
