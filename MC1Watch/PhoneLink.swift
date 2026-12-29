import Foundation
import MC1WatchShared
import Observation
import os

private let logger = Logger(subsystem: "com.mc1", category: "PhoneLink")

/// The watch app's link to the iPhone app: receives the published `WatchSnapshot` and asks the
/// iPhone for fresh ones and for conversations, and hands it messages to send. `PhoneLink+WCSession`
/// connects it to WatchConnectivity.
///
/// The system persists the last application context, so the most recent snapshot is
/// available at launch even when the iPhone is out of range.
@Observable
@MainActor
final class PhoneLink: NSObject {
  private enum LinkError: Error {
    case unreachable
  }

  /// Latest snapshot from the iPhone; nil until one has ever been received.
  private(set) var snapshot: WatchSnapshot?

  /// Whether the iPhone can be reached right now.
  private(set) var isPhoneReachable = false

  /// Whether the iPhone has answered since this app was last opened. When false, `snapshot` is a
  /// memory: the radio may have dropped long ago.
  private(set) var isCurrent = false

  /// Whether a request for a fresh snapshot is under way.
  private(set) var isRefreshing = false

  /// Conversations asked for since launch. Kept in memory only.
  private(set) var conversations: [WatchConversationID: WatchConversationState] = [:]

  /// Messages written here that the iPhone has not shown yet. Kept across launches, so a message
  /// that was not sent is never lost silently.
  private(set) var outbox: WatchOutbox {
    didSet {
      if outbox != oldValue {
        outboxFile.save(outbox)
      }
    }
  }

  /// Counts the requests for a snapshot. The system can suspend this app with one under way and
  /// deliver its answer an hour later, so only an answer to the latest one says how things are now.
  @ObservationIgnored private var refreshCount = 0
  @ObservationIgnored private let session: (any PhoneSessioning)?
  @ObservationIgnored private let outboxFile: OutboxFile

  init(session: (any PhoneSessioning)?, outboxFile: OutboxFile = OutboxFile()) {
    self.session = session
    self.outboxFile = outboxFile
    outbox = outboxFile.load()
  }

  /// Call when the app comes to the front. What it shows is old until the iPhone answers.
  func appDidBecomeActive() {
    isCurrent = false
    requestRefresh()
  }

  /// Asks the iPhone app for a fresh snapshot.
  func requestRefresh() {
    refreshCount += 1
    let refresh = refreshCount
    isRefreshing = true
    Task {
      let reply: WatchSnapshot? = try? await answer(to: .snapshot)
      guard refresh == refreshCount else {
        if let reply {
          takeIfNewer(reply)
        }
        return
      }
      isRefreshing = false
      isCurrent = reply != nil
      guard let reply else { return }
      let replaced = snapshot
      snapshot = reply
      // Either the iPhone's clock was set back, or a context overtook this answer and knew better.
      // Asking once more settles it.
      if let replaced, replaced.date > reply.date, !reply.hasSameContent(as: replaced) {
        requestRefresh()
      }
    }
  }

  func phoneReachabilityDidChange(_ isReachable: Bool) {
    isPhoneReachable = isReachable
    if isReachable {
      requestRefresh()
    } else {
      refreshCount += 1
      isRefreshing = false
      isCurrent = false
    }
  }

  /// Asks the iPhone for a conversation's latest messages, and returns whether it could tell. While
  /// this app stays open, the iPhone then sends them again whenever they change.
  func loadConversation(_ id: WatchConversationID) async -> Bool {
    let state: WatchConversationState? = try? await answer(to: .conversation(id))
    guard let state else { return false }
    receivedConversation(state)
    return true
  }

  func receivedConversation(_ state: WatchConversationState) {
    conversations[state.id] = state
    outbox.reconcile(with: state)
  }

  /// Tells the iPhone that the user has seen a conversation up to `messageID`.
  func markRead(_ id: WatchConversationID, through messageID: UUID) async {
    let _: WatchConversationState? = try? await answer(to: .markRead(id, through: messageID))
  }

  /// Sends a new message to a conversation.
  func send(_ text: String, to conversation: WatchConversation) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // The same text again while the first is on its way is a double tap.
    guard !text.isEmpty, !outbox.isSending(text, to: conversation.id) else { return }
    send(WatchOutgoingMessage(conversation: conversation.id, text: text), conversationName: conversation.name)
  }

  /// Tries again to send a message the iPhone did not confirm. Its id stays the same, so an iPhone
  /// that has it already does not send it twice.
  func sendAgain(_ entry: WatchOutbox.Entry) {
    send(entry.message, conversationName: entry.conversationName)
  }

  /// Gives up on a message that was not sent.
  func discard(_ entry: WatchOutbox.Entry) {
    outbox.remove(entry.id)
  }

  private func send(_ message: WatchOutgoingMessage, conversationName: String) {
    outbox.begin(message, conversationName: conversationName)
    Task {
      let result = await result(of: message)
      outbox.finish(message.id, with: result)
      _ = await loadConversation(message.conversation)
    }
  }

  private func result(of message: WatchOutgoingMessage) async -> WatchSendResult {
    do {
      return try await answer(to: .send(message)) ?? .failed(.noAnswer)
    } catch LinkError.unreachable {
      return .failed(.phoneUnreachable)
    } catch {
      return .failed(.noAnswer)
    }
  }

  /// Takes over the application context. It leaves `isCurrent` alone: the system also delivers one
  /// that waited for hours until this app opened, possibly after a fresh answer.
  func receivedContext(_ snapshot: WatchSnapshot) {
    takeIfNewer(snapshot)
  }

  private func takeIfNewer(_ candidate: WatchSnapshot) {
    if let snapshot, snapshot.date > candidate.date { return }
    snapshot = candidate
  }

  /// Sends a request and decodes the reply. Nil when the iPhone could not say.
  private func answer<Reply: WatchConnectivityPayload & Sendable>(to request: WatchRequest) async throws -> Reply? {
    guard let session, session.canReachPhone else { throw LinkError.unreachable }
    let message = try request.payload()
    do {
      return try await withCheckedThrowingContinuation { continuation in
        // WatchConnectivity calls one of these on its own queue, so neither may inherit the main actor.
        session.sendMessage(message) { @Sendable reply in
          continuation.resume(with: Result { try Reply(payload: reply) })
        } errorHandler: { @Sendable error in
          continuation.resume(throwing: error)
        }
      }
    } catch {
      logger.error("The iPhone did not answer: \(error.localizedDescription)")
      throw error
    }
  }
}
