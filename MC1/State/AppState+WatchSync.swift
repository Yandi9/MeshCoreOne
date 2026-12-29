import Foundation
import MC1Services
import MC1WatchShared

extension AppState {
  /// Schedules a watch snapshot publish. Cheap to call often: sends are throttled
  /// and skipped entirely when no watch has the app installed.
  func requestWatchSnapshot() {
    watchSyncService?.setNeedsPublish()
  }

  /// Republishes on every connection state change or rename of the radio, so the watch follows
  /// connecting, ready, and lost no matter which lifecycle callback (if any) accompanies the change.
  func observeWatchSnapshotInputs() {
    withObservationTracking {
      _ = connectionState
      _ = connectedDevice?.nodeName
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        self?.requestWatchSnapshot()
        self?.observeWatchSnapshotInputs()
      }
    }
  }

  /// Builds the snapshot from the current radio's stored conversations, using the
  /// same row rules and ordering as the iPhone chat list (pins first, then most recent).
  /// Throws when they cannot be read: the watch then keeps what it has instead of an empty list.
  func makeWatchSnapshot() async throws -> WatchSnapshot {
    let radioID = currentRadioID
    var rows: [Conversation] = []
    if let store = offlineDataStore, let radioID {
      rows = try await Conversation.chatListRows(
        contacts: store.fetchConversations(radioID: radioID),
        channels: store.fetchChannels(radioID: radioID),
        rooms: store.fetchRemoteNodeSessions(radioID: radioID).filter(\.isRoom)
      )
      // The radio can change during the reads.
      guard currentRadioID == radioID else { return try await makeWatchSnapshot() }
    }

    // Read after the last suspension, so status and name belong to the same moment.
    // `.connected` is still setup: a message would be refused until the rung after it.
    let connection: WatchSnapshot.Connection = switch connectionState {
    case .syncing, .ready: .connected
    case .connecting, .connected: .connecting
    case .disconnected: .disconnected
    }
    let byRecency: (Conversation, Conversation) -> Bool = {
      ($0.lastMessageDate ?? .distantPast) > ($1.lastMessageDate ?? .distantPast)
    }
    let ordered = rows.filter(\.isPinned).sorted(by: byRecency) + rows.filter { !$0.isPinned }.sorted(by: byRecency)

    return WatchSnapshot(
      connection: connection,
      deviceName: connection == .connected ? connectedDevice?.nodeName : nil,
      conversations: ordered.map(\.watchSummary)
    )
  }
}

private extension Conversation {
  var watchSummary: WatchSnapshot.ConversationSummary {
    let kind: WatchSnapshot.ConversationSummary.Kind
    let unreadMentionCount: Int
    switch self {
    case let .direct(contact):
      kind = .direct
      unreadMentionCount = contact.unreadMentionCount
    case let .channel(channel):
      kind = .channel
      unreadMentionCount = channel.unreadMentionCount
    case .room:
      kind = .room
      unreadMentionCount = 0
    }
    return WatchSnapshot.ConversationSummary(
      id: id,
      kind: kind,
      name: displayName,
      lastMessageDate: lastMessageDate,
      unreadCount: unreadCount,
      unreadMentionCount: unreadMentionCount,
      notificationLevel: WatchNotificationLevel(notificationLevel),
      channelDigest: watchID.channelDigest
    )
  }
}
