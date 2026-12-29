import MC1WatchShared
import SwiftUI

/// A conversation's latest messages, newest at the bottom, and a way to reply.
struct ConversationView: View {
  let id: WatchConversationID
  let phone: PhoneLink

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced
  /// Whether the iPhone could tell, once asked.
  @State private var isAnswered: Bool?

  private struct LoadTrigger: Equatable {
    let isActive: Bool
    let isPhoneReachable: Bool
  }

  private var summary: WatchSnapshot.ConversationSummary? {
    phone.snapshot?.conversations.first { $0.conversationID == id }
  }

  private var conversation: WatchConversation? {
    if case let .open(conversation) = phone.conversations[id] { conversation } else { nil }
  }

  private var messages: [WatchMessage] {
    conversation?.messages ?? []
  }

  private var unsent: [WatchOutbox.Entry] {
    phone.outbox.entries.filter { $0.message.conversation == id }
  }

  /// The last message while the user can see it and the iPhone still counts it as unread.
  private var newlySeenMessageID: UUID? {
    guard scenePhase == .active, !isLuminanceReduced, phone.isPhoneReachable, summary?.hasUnread == true else {
      return nil
    }
    return messages.last?.id
  }

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 6) {
        ForEach(messages) { message in
          MessageBubble(message: message)
        }
        ForEach(unsent) { entry in
          UnsentMessage(entry: entry, phone: phone)
        }
        status
        if let conversation, conversation.canReply {
          ReplyControls(quickMessages: conversation.quickMessages) { text in
            phone.send(text, to: conversation)
          }
        } else if id.kind == .room {
          StatusText(L10n.Watch.Reply.roomsReadOnly)
        }
      }
    }
    .sensoryFeedback(trigger: unsent.count { $0.failure != nil }) { old, new in
      new > old ? .error : nil
    }
    .defaultScrollAnchor(.bottom)
    .navigationTitle(isLuminanceReduced ? "" : conversation?.name ?? summary?.name ?? "")
    .task(id: LoadTrigger(isActive: scenePhase == .active, isPhoneReachable: phone.isPhoneReachable)) {
      guard scenePhase == .active else { return }
      isAnswered = await phone.loadConversation(id)
    }
    // The iPhone can also send it later, by itself.
    .onChange(of: phone.conversations[id]) { isAnswered = true }
    .task(id: newlySeenMessageID) {
      guard let newlySeenMessageID else { return }
      await phone.markRead(id, through: newlySeenMessageID)
    }
  }

  /// Why the list above is empty or may be old.
  @ViewBuilder
  private var status: some View {
    if case .gone = phone.conversations[id] {
      StatusText(L10n.Watch.Conversation.unavailable)
    } else if isAnswered == false {
      StatusText(phone.isPhoneReachable ? L10n.Watch.Conversation.notLoaded : L10n.Watch.Conversation.unreachable)
    } else if conversation == nil {
      ProgressView()
    } else if messages.isEmpty, unsent.isEmpty {
      StatusText(L10n.Watch.Conversation.empty)
    }
  }
}

private struct StatusText: View {
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(.footnote)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
  }
}

/// A chat bubble: the user's own on the right, others' on the left under their name.
private struct MessageBubble: View {
  let message: WatchMessage

  var body: some View {
    VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 2) {
      if let sender = message.sender {
        Text(sender)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      BubbleText(text: message.text, fill: message.isOutgoing ? .blue : Color(white: 0.17))
      HStack(spacing: 4) {
        Text(message.date.messageTimeText)
        if let status = message.status {
          DeliveryStatus(status: status)
        }
      }
      .font(.caption2)
      .foregroundStyle(.secondary)
    }
    .hiddenWhileWristIsDown()
    .frame(maxWidth: .infinity, alignment: message.isOutgoing ? .trailing : .leading)
    .accessibilityElement(children: .combine)
  }
}

/// Dictation, Scribble, or the keyboard, and the user's own quick messages from the iPhone.
private struct ReplyControls: View {
  let quickMessages: [String]
  let send: @MainActor (String) -> Void

  @State private var showsQuickMessages = false

  var body: some View {
    TextFieldLink(prompt: Text(L10n.Watch.Reply.prompt)) {
      Label(L10n.Watch.Reply.write, systemImage: "arrowshape.turn.up.left.fill")
    } onSubmit: { text in
      send(text)
    }
    if !quickMessages.isEmpty {
      Button(L10n.Watch.Reply.quickMessages, systemImage: "text.bubble") {
        showsQuickMessages = true
      }
      .sheet(isPresented: $showsQuickMessages) {
        List {
          ForEach(quickMessages, id: \.self) { text in
            Button(text) {
              // The sheet takes a moment to close, long enough for a second tap.
              guard showsQuickMessages else { return }
              showsQuickMessages = false
              send(text)
            }
          }
        }
      }
    }
  }
}

/// How far the user's own message got, in words: an icon alone is easy to take for "sent".
private struct DeliveryStatus: View {
  let status: WatchMessage.Status

  var body: some View {
    switch status {
    case .queued:
      Text(L10n.Watch.Message.queued)
    case .sending:
      Text(L10n.Watch.Message.sending)
    case .sent:
      Text(L10n.Watch.Message.sent)
    case .delivered:
      Text(L10n.Watch.Message.delivered)
    case .failed:
      Text(L10n.Watch.Message.failed)
        .foregroundStyle(.red)
    }
  }
}
