import MC1WatchShared
import SwiftUI

/// Every message that did not reach the iPhone, whichever conversation it was written in. One whose
/// conversation left the chat list would otherwise be out of reach.
struct UnsentMessagesView: View {
  let phone: PhoneLink

  var body: some View {
    ScrollView {
      LazyVStack(spacing: 10) {
        if phone.outbox.unconfirmed.isEmpty {
          Text(L10n.Watch.NotSent.empty)
            .foregroundStyle(.secondary)
        }
        ForEach(phone.outbox.unconfirmed) { entry in
          VStack(alignment: .trailing, spacing: 2) {
            Text(entry.conversationName)
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.secondary)
              .hiddenWhileWristIsDown()
            UnsentMessage(entry: entry, phone: phone)
          }
        }
      }
    }
    .navigationTitle(L10n.Watch.NotSent.title)
  }
}

/// A message the iPhone does not have as far as the watch knows, and what to do about it.
struct UnsentMessage: View {
  let entry: WatchOutbox.Entry
  let phone: PhoneLink

  var body: some View {
    VStack(alignment: .trailing, spacing: 4) {
      BubbleText(text: entry.message.text, fill: .gray)
        .hiddenWhileWristIsDown()
      if let failure = entry.failure {
        Text(failure.text)
          .font(.footnote)
          .foregroundStyle(.red)
          .multilineTextAlignment(.trailing)
        if failure != .messageTooLong {
          Button(L10n.Watch.Reply.tryAgain, systemImage: "arrow.clockwise") {
            phone.sendAgain(entry)
          }
        }
        Button(L10n.Watch.Reply.delete, systemImage: "trash", role: .destructive) {
          phone.discard(entry)
        }
      } else {
        Text(L10n.Watch.Message.sending)
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .trailing)
  }
}

struct BubbleText: View {
  let text: String
  let fill: Color

  var body: some View {
    Text(text)
      .foregroundStyle(.white)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(fill, in: .rect(cornerRadius: 14))
  }
}

private extension WatchSendFailure {
  var text: String {
    switch self {
    case .phoneUnreachable: L10n.Watch.NotSent.phoneUnreachable
    case .noAnswer: L10n.Watch.NotSent.noAnswer
    case .radioNotConnected: L10n.Watch.NotSent.radioNotConnected
    case .recipientUnavailable: L10n.Watch.Conversation.unavailable
    case .messageTooLong: L10n.Watch.NotSent.messageTooLong
    case .notQueued: L10n.Watch.NotSent.notQueued
    }
  }
}
