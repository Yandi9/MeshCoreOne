import Foundation
import MC1Services
import WidgetKit

extension AppState {
  /// Starts publishing to the Mesh Map widget. A build without the App Group has nowhere to write, so it never starts.
  func startMeshMapWidgetUpdates(store: MeshMapSnapshotStore? = .appGroup, clock: (any Clock<Duration>)? = nil) {
    guard let store else { return }
    let updater = MeshMapWidgetUpdater(
      store: store,
      clock: clock,
      isInForeground: { [weak self] in self?.isInForeground ?? false },
      makeSnapshot: { [weak self] published in
        guard let self else { throw CancellationError() }
        return try await makeMeshMapSnapshot(replacing: published)
      },
      reloadWidget: { WidgetCenter.shared.reloadTimelines(ofKind: MeshMapWidgetInfo.kind) }
    )
    meshMapWidgetUpdater = updater
    locationService.onLocationUpdate = { [weak updater] in updater?.setNeedsUpdate() }
    updater.setNeedsUpdate()
  }

  /// The current or last-connected radio with its located, unblocked contacts. Nil when no radio is remembered.
  ///
  /// The radio's position is the one set on it. Without one, it is the phone's last one-shot fix, which
  /// doesn't follow the phone and is unknown after a launch, so a saved one stays until the next fix.
  func makeMeshMapSnapshot(replacing published: MeshMapSnapshot?) async throws -> MeshMapSnapshot? {
    guard let radioID = currentRadioID else { return nil }
    let store = connectionManager.persistenceStore
    let contacts = try await store.fetchContacts(radioID: radioID)
    let savedDevice = try await store.fetchDevice(radioID: radioID)
    guard let device = connectedDevice ?? savedDevice else { return nil }
    var position = Self.radioLocation(device: device, phone: locationService.currentLocation).map {
      MeshMapSnapshot.Position(latitude: $0.latitude, longitude: $0.longitude)
    }
    if position == nil, let published, published.radioID == radioID, published.isPhonePosition,
       !locationService.isLocationDenied {
      position = published.ownPosition
    }
    return MeshMapSnapshot(
      radioID: radioID,
      radioName: device.nodeName,
      ownPosition: position,
      isPhonePosition: !device.hasLocation,
      candidates: contacts
        .filter { $0.hasLocation && !$0.isBlocked }
        .map(MeshMapSnapshot.Node.init)
    )
  }
}

extension MeshMapSnapshot.Node {
  init(_ contact: ContactDTO) {
    kind = switch contact.type {
    case .chat: .person
    case .repeater: .repeater
    case .room: .room
    case .sensor: .sensor
    }
    position = MeshMapSnapshot.Position(latitude: contact.latitude, longitude: contact.longitude)
    // To the hour, so a busy mesh doesn't rewrite the file every minute.
    lastHeard = contact.nodeListTimestamp(relativeTo: .now).map {
      Date(timeIntervalSince1970: TimeInterval($0 / 3600 * 3600))
    }
  }
}
