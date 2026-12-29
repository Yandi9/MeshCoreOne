import MC1WatchShared
import SwiftUI

/// Home screen: radio status and the iPhone's most recent conversations.
struct ContentView: View {
  let phone: PhoneLink

  @Environment(\.scenePhase) private var scenePhase

  private enum Destination: Hashable {
    case conversation(WatchConversationID)
    case unsentMessages
  }

  private var snapshot: WatchSnapshot? {
    phone.snapshot
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          ConnectionRow(
            connection: snapshot?.connection ?? .disconnected,
            deviceName: snapshot?.deviceName,
            isCurrent: phone.isCurrent
          )
        } footer: {
          if let snapshot {
            if !phone.isCurrent, !phone.isRefreshing {
              SnapshotAge(date: snapshot.date, isPhoneReachable: phone.isPhoneReachable)
            }
          } else {
            Text(L10n.Watch.Home.Footer.noData)
          }
        }

        if phone.outbox.unconfirmed.contains(where: { $0.failure != nil }) {
          Section {
            NavigationLink(value: Destination.unsentMessages) {
              Label(L10n.Watch.NotSent.title, systemImage: "exclamationmark.bubble.fill")
                .foregroundStyle(.red)
            }
          }
        }

        if let snapshot {
          Section(L10n.Watch.Home.conversations) {
            if snapshot.conversations.isEmpty {
              Text(L10n.Watch.Home.empty)
                .foregroundStyle(.secondary)
            } else {
              ForEach(snapshot.conversations) { conversation in
                NavigationLink(value: Destination.conversation(conversation.conversationID)) {
                  ConversationRow(conversation: conversation)
                }
              }
            }
          }
        }

        if phone.isPhoneReachable {
          Section {
            Button(L10n.Watch.Home.refresh, systemImage: "arrow.clockwise", action: phone.requestRefresh)
          }
        }
      }
      .navigationTitle(L10n.Watch.Home.title)
      .navigationDestination(for: Destination.self) { destination in
        switch destination {
        case let .conversation(id): ConversationView(id: id, phone: phone)
        case .unsentMessages: UnsentMessagesView(phone: phone)
        }
      }
    }
    .onChange(of: scenePhase, initial: true) { _, newPhase in
      if newPhase == .active {
        phone.appDidBecomeActive()
      }
    }
  }
}

/// Says that the list is a memory and how old it is.
private struct SnapshotAge: View {
  let date: Date
  let isPhoneReachable: Bool

  var body: some View {
    VStack(alignment: .leading) {
      if !isPhoneReachable {
        Text(L10n.Watch.Home.Footer.unreachable)
      }
      TimelineView(.everyMinute) { _ in
        Text(L10n.Watch.Home.Footer.updated(date.relativeText))
      }
    }
  }
}

/// Radio status, in the iPhone's status colors. Gray when the iPhone has not confirmed it, so an
/// old "connected" never looks live.
private struct ConnectionRow: View {
  let connection: WatchSnapshot.Connection
  let deviceName: String?
  let isCurrent: Bool

  var body: some View {
    label
      .foregroundStyle(color)
      .hiddenWhileWristIsDown()
  }

  private var color: Color {
    guard isCurrent else { return .secondary }
    return switch connection {
    case .connected: .green
    case .connecting: .blue
    case .disconnected: .secondary
    }
  }

  @ViewBuilder
  private var label: some View {
    switch connection {
    case .connected:
      Label(deviceName ?? L10n.Watch.Connection.connected, systemImage: "antenna.radiowaves.left.and.right")
    case .connecting:
      Label(L10n.Watch.Connection.connecting, systemImage: "antenna.radiowaves.left.and.right")
    case .disconnected:
      Label(L10n.Watch.Connection.notConnected, systemImage: "antenna.radiowaves.left.and.right.slash")
    }
  }
}

/// A Chats list row: avatar, name, time, notification level, and unread badges as on the iPhone.
private struct ConversationRow: View {
  let conversation: WatchSnapshot.ConversationSummary

  @ScaledMetric(relativeTo: .headline) private var avatarSize: CGFloat = 30

  var body: some View {
    HStack(spacing: 8) {
      KindAvatar(kind: conversation.kind, size: avatarSize)

      VStack(alignment: .leading, spacing: 1) {
        Text(conversation.name)
          .font(.headline)
          .lineLimit(1)
          .hiddenWhileWristIsDown()
        HStack(spacing: 4) {
          if let date = conversation.lastMessageDate {
            TimelineView(.everyMinute) { _ in
              Text(date.relativeText)
            }
          }
          NotificationLevelIcon(level: conversation.notificationLevel)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
      }

      Spacer(minLength: 0)

      UnreadBadges(conversation: conversation)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A conversation's kind as a symbol on a gray circle: a person, a channel, or a room.
private struct KindAvatar: View {
  let kind: WatchSnapshot.ConversationSummary.Kind
  let size: CGFloat

  private var symbolName: String {
    switch kind {
    case .direct: "person.fill"
    case .channel: "number"
    case .room: "door.left.hand.closed"
    }
  }

  private var label: String {
    switch kind {
    case .direct: L10n.Watch.Accessibility.directMessage
    case .channel: L10n.Watch.Accessibility.channel
    case .room: L10n.Watch.Accessibility.room
    }
  }

  var body: some View {
    Image(systemName: symbolName)
      .font(.system(size: size * 0.4, weight: .bold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(Color.gray, in: .circle)
      .accessibilityLabel(label)
  }
}

private struct NotificationLevelIcon: View {
  let level: WatchNotificationLevel

  var body: some View {
    switch level {
    case .muted:
      Image(systemName: level.iconName)
        .accessibilityLabel(L10n.Watch.Accessibility.muted)
    case .mentionsOnly:
      Image(systemName: level.iconName)
        .accessibilityLabel(L10n.Watch.Accessibility.mentionsOnly)
    case .all:
      EmptyView()
    }
  }
}

/// The iPhone's unread badges: "@" for unread mentions, then the unread count. Both turn gray
/// when the conversation does not notify on every message.
private struct UnreadBadges: View {
  let conversation: WatchSnapshot.ConversationSummary

  @ScaledMetric(relativeTo: .caption2) private var mentionBadgeSize: CGFloat = 18

  var body: some View {
    HStack(spacing: 3) {
      if conversation.unreadMentionCount > 0 {
        Text(verbatim: "@")
          .font(.caption2.bold())
          .foregroundStyle(.white)
          .frame(width: mentionBadgeSize, height: mentionBadgeSize)
          .background(conversation.isMuted ? Color.gray : Color.blue, in: .circle)
          .accessibilityLabel(L10n.Watch.Accessibility.unreadMention)
      }
      if conversation.unreadCount > 0 {
        Text(conversation.unreadCount, format: .number)
          .font(.caption2.bold())
          .foregroundStyle(.white)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(conversation.notificationLevel == .all ? Color.blue : Color.gray, in: .capsule)
          .accessibilityLabel(L10n.Watch.Accessibility.unreadCount(conversation.unreadCount))
      }
    }
  }
}
