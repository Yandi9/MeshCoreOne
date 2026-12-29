import CarPlay
import Intents
import MC1Services
import os
import UserNotifications

private let logger = Logger(subsystem: "com.mc1", category: "CarPlay")

/// The CarPlay interface: a Chats tab (DMs), a Channels tab and a Nearby tab
/// (see `CarPlayNearbyTab`). The first two list the current radio's
/// conversations as `CPMessageListItem`s. Selecting a row hands off to Siri with
/// that conversation's id, which reads unread messages aloud
/// (`INSearchForMessagesIntent`) and offers to reply (`INSendMessageIntent`), both
/// handled in-app. CarPlay allows no custom UI and no on-screen message text for
/// messaging apps, so the lists are the whole UI.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var interfaceController: CPInterfaceController?
  private let chatsTemplate = CPListTemplate(title: L10n.Localizable.Carplay.Tab.chats, sections: [])
  private let channelsTemplate = CPListTemplate(title: L10n.Localizable.Carplay.Tab.channels, sections: [])
  private var nearbyTab: CarPlayNearbyTab?
  private weak var startedAppState: AppState?
  private var reloadTask: Task<Void, Never>?
  private var refreshTask: Task<Void, Never>?
  private var isOnScreen = false
  private var shownChats: ConversationList?
  private var shownChannels: ConversationList?

  /// Coalesces bursts of conversation changes (a sync can bump the version many
  /// times a second) into one list rebuild.
  private static let reloadDebounce: Duration = .milliseconds(300)

  /// How often the phone's position is read again and the lists brought up to date, so
  /// distances and "5 min ago" follow the drive even when no message arrives.
  private static let refreshInterval: Duration = .seconds(30)

  /// Rows per tab; CarPlay may cap lists lower still on some head units.
  private static let maximumRows = 50

  private var rowLimit: Int {
    min(Self.maximumRows, CPListTemplate.maximumItemCount)
  }

  private var bridge: IntentBridge {
    .shared
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    logger.info("CarPlay connected")
    self.interfaceController = interfaceController
    isOnScreen = templateApplicationScene.activationState != .background
    chatsTemplate.tabImage = UIImage(systemName: "person.fill")
    channelsTemplate.tabImage = UIImage(systemName: "person.3.fill")
    chatsTemplate.emptyViewTitleVariants = [L10n.Localizable.Carplay.Empty.chats]
    channelsTemplate.emptyViewTitleVariants = [L10n.Localizable.Carplay.Empty.channels]
    startedAppState = nil
    shownChats = nil
    shownChannels = nil
    let nearbyTab = CarPlayNearbyTab(
      push: { [weak interfaceController] template in
        interfaceController?.pushTemplate(template, animated: true, completion: nil)
      },
      // Opening through the CarPlay scene keeps the directions on the car's screen.
      open: { [weak templateApplicationScene] url in
        templateApplicationScene?.open(url, options: nil, completionHandler: nil)
      }
    )
    self.nearbyTab = nearbyTab
    let tabs = CPTabBarTemplate(templates: [chatsTemplate, channelsTemplate, nearbyTab.template])
    interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
    observeConversations()
    scheduleReload(debounced: false)
    requestSiriAuthorizationIfNeeded()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    logger.info("CarPlay disconnected")
    reloadTask?.cancel()
    reloadTask = nil
    refreshTask?.cancel()
    refreshTask = nil
    nearbyTab = nil
    self.interfaceController = nil
  }

  /// Another app fills the car's screen from here on, so nothing needs refreshing.
  func sceneDidEnterBackground(_ scene: UIScene) {
    isOnScreen = false
    refreshTask?.cancel()
    refreshTask = nil
  }

  func sceneWillEnterForeground(_ scene: UIScene) {
    isOnScreen = true
    guard interfaceController != nil, let startedAppState else { return }
    refreshPeriodically(startedAppState)
    scheduleReload(debounced: false)
  }

  // MARK: - Launch

  /// iOS can open the app on the car's screen alone. The phone window, which normally
  /// starts the app and connects to the radio, does not exist then. If the app was opened
  /// before the first unlock after a restart, only the phone window can start it, and the
  /// lists show no radio until then.
  private func startAppIfNeeded() {
    guard let appState = bridge.appState, startedAppState !== appState else { return }
    startedAppState = appState
    Task {
      await appState.startIfNeeded()
      if interfaceController != nil, isOnScreen {
        refreshPeriodically(appState)
      }
      await allowNotificationsInCarIfNeeded()
    }
  }

  /// People who allowed notifications before CarPlay support have not allowed them in the
  /// car yet. iOS adds that without a prompt once notifications are allowed.
  private func allowNotificationsInCarIfNeeded() async {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    guard settings.authorizationStatus == .authorized,
          settings.carPlaySetting == .notSupported else { return }
    _ = try? await center.requestAuthorization(options: NotificationService.authorizationOptions)
  }

  // MARK: - Updates

  /// Never asks for location permission: that prompt would appear on the phone while the
  /// person is driving. A new position reaches the lists through `observeConversations()`.
  ///
  /// Also reconnects a lost radio. The phone app stops trying when it goes to the
  /// background, and tries again only when someone opens it.
  private func refreshPeriodically(_ appState: AppState) {
    refreshTask?.cancel()
    refreshTask = Task { [weak self] in
      let locationService = appState.locationService
      _ = await locationService.resolveAuthorizationStatus()
      while !Task.isCancelled {
        if locationService.isAuthorized {
          locationService.requestLocation()
        }
        if appState.connectionState == .disconnected {
          // In its own task: leaving the CarPlay screen cancels this loop, and would cancel the
          // connection attempt with it.
          await Task {
            await appState.connectionManager.checkWiFiConnectionHealth()
            await appState.connectionManager.checkBLEConnectionHealth()
          }.value
        }
        try? await Task.sleep(for: Self.refreshInterval)
        guard !Task.isCancelled else { return }
        self?.scheduleReload(debounced: false)
      }
    }
  }

  /// Re-arms an observation of everything the lists depend on: the bridge's
  /// `AppState` (swapped once after a before-first-unlock launch), the
  /// conversation and contact revisions, the selected radio, the connection
  /// rung and the phone's position. The revisions, unlike the versions the phone
  /// observes, keep counting while the phone app is in the background, which is
  /// where it is during a drive.
  private func observeConversations() {
    guard interfaceController != nil else { return }
    withObservationTracking {
      if let appState = bridge.appState {
        _ = appState.conversationsRevision
        _ = appState.contactsRevision
        _ = appState.currentRadioID
        _ = appState.connectionState
        _ = appState.locationService.currentLocation
      }
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else { return }
        scheduleReload(debounced: true)
        observeConversations()
      }
    }
  }

  private func scheduleReload(debounced: Bool) {
    reloadTask?.cancel()
    reloadTask = Task { [weak self] in
      if debounced {
        try? await Task.sleep(for: Self.reloadDebounce)
      }
      guard !Task.isCancelled else { return }
      await self?.reload()
    }
  }

  private func reload() async {
    startAppIfNeeded()
    guard let appState = bridge.appState, let radioID = appState.currentRadioID else {
      showNoRadio()
      return
    }
    let conversations: [SiriConversation]
    let contacts: [ContactDTO]
    do {
      conversations = try await SiriConversationResolver(bridge: bridge).conversations()
      contacts = try await appState.connectionManager.persistenceStore.fetchContacts(radioID: radioID)
    } catch {
      logger.error("CarPlay reload failed: \(error.localizedDescription)")
      return
    }
    guard !Task.isCancelled, appState.currentRadioID == radioID else { return }
    let isConnected = appState.connectionState == .ready || appState.connectionState == .syncing
    let header = isConnected ? nil : L10n.Localizable.Carplay.radioDisconnected
    let chats = conversations.filter { !$0.isChannel }.prefix(rowLimit)
    show(ConversationList(header: header, rows: chats.map(ConversationRow.init)), in: chatsTemplate, shown: &shownChats)
    let channels = conversations.filter(\.isChannel).prefix(rowLimit)
    show(ConversationList(header: header, rows: channels.map(ConversationRow.init)), in: channelsTemplate, shown: &shownChannels)
    nearbyTab?.show(contacts, location: appState.locationService.currentLocation, limit: rowLimit)
  }

  /// Rebuilds a list only when something on it changed, so a busy mesh does not move it
  /// under the driver's finger.
  private func show(_ list: ConversationList, in template: CPListTemplate, shown: inout ConversationList?) {
    guard list != shown else { return }
    shown = list
    // CarPlay shows a list's empty text only when the list has no sections.
    template.updateSections(list.rows.isEmpty ? [] : [
      CPListSection(items: list.rows.map(item(for:)), header: list.header, sectionIndexTitle: nil)
    ])
  }

  private func showNoRadio() {
    shownChats = nil
    shownChannels = nil
    chatsTemplate.updateSections([CPListSection(items: [noRadioItem()])])
    channelsTemplate.updateSections([CPListSection(items: [noRadioItem()])])
    nearbyTab?.showPlaceholder(noRadioItem())
  }

  private func noRadioItem() -> CPListItem {
    let item = CPListItem(text: L10n.Localizable.Carplay.noRadio, detailText: nil)
    item.isEnabled = false
    return item
  }

  // MARK: - Rows

  private struct ConversationList: Equatable {
    let header: String?
    let rows: [ConversationRow]
  }

  /// Everything a conversation's row shows.
  private struct ConversationRow: Equatable {
    let id: String
    let name: String
    let isChannel: Bool
    let unreadCount: Int
    let time: String?

    init(_ conversation: SiriConversation) {
      id = conversation.id
      name = conversation.displayName
      isChannel = conversation.isChannel
      unreadCount = conversation.unreadCount
      // Never less than a minute, or the row would change on every refresh.
      time = conversation.lastMessageDate.map { date in
        min(date, .now.addingTimeInterval(-60)).formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
      }
    }
  }

  private func item(for row: ConversationRow) -> CPMessageListItem {
    CPMessageListItem(
      conversationIdentifier: row.id,
      text: row.name,
      leadingConfiguration: CPMessageListItemLeadingConfiguration(
        leadingItem: .none,
        leadingImage: UIImage(systemName: row.isChannel ? "person.3.fill" : "person.crop.circle.fill"),
        unread: row.unreadCount > 0
      ),
      trailingConfiguration: CPMessageListItemTrailingConfiguration(trailingItem: .none, trailingImage: nil),
      detailText: row.unreadCount > 0 ? L10n.Localizable.Carplay.unread(row.unreadCount) : nil,
      trailingText: row.time
    )
  }

  // MARK: - Siri

  /// A tap on a conversation is fulfilled by Siri, which needs the user's
  /// permission once. The prompt appears on the phone, not the car display. It is
  /// asked here all the same, because without it no conversation can be opened.
  private func requestSiriAuthorizationIfNeeded() {
    guard INPreferences.siriAuthorizationStatus() == .notDetermined else { return }
    INPreferences.requestSiriAuthorization { status in
      logger.info("Siri authorization: \(status.rawValue)")
    }
  }
}
