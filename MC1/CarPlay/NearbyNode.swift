import CoreLocation
import MC1Services
import MeshCore

/// A mesh node with a known position, as the CarPlay Nearby tab lists it.
struct NearbyNode: Equatable {
  /// Where the node is, seen from the phone.
  struct Offset: Equatable {
    let meters: CLLocationDistance
    let direction: CompassDirection
  }

  let id: UUID
  let name: String
  let type: ContactType
  let latitude: Double
  let longitude: Double
  let lastHeard: Date?
  /// `nil` while the phone's own position is unknown.
  let offset: Offset?

  /// Below this distance a direction says more about GPS error than about the node.
  private static let minimumDirectionDistance: CLLocationDistance = 25

  init(contact: ContactDTO, origin: CLLocationCoordinate2D?) {
    id = contact.id
    name = contact.displayName
    type = contact.type
    latitude = contact.latitude
    longitude = contact.longitude
    let heard = contact.lastHeardTimestamp ?? 0
    lastHeard = heard > 0 ? Date(timeIntervalSince1970: TimeInterval(heard)) : nil
    let coordinate = CLLocationCoordinate2D(latitude: contact.latitude, longitude: contact.longitude)
    offset = origin.map { origin in
      Offset(
        meters: origin.distance(to: coordinate),
        direction: CompassDirection(from: origin, to: coordinate)
      )
    }
  }

  /// The located, unblocked nodes to list: closest first, or most recently heard first
  /// while the phone's position is unknown.
  static func nearest(
    in contacts: [ContactDTO],
    to origin: CLLocationCoordinate2D?,
    limit: Int
  ) -> [NearbyNode] {
    let nodes = contacts
      .filter { $0.hasLocation && !$0.isBlocked }
      .map { NearbyNode(contact: $0, origin: origin) }
      .sorted(by: isOrderedBefore)
    return Array(nodes.prefix(max(limit, 0)))
  }

  private static func isOrderedBefore(_ lhs: NearbyNode, _ rhs: NearbyNode) -> Bool {
    if let left = lhs.offset?.meters, let right = rhs.offset?.meters, left != right {
      return left < right
    }
    let left = lhs.lastHeard ?? .distantPast
    let right = rhs.lastHeard ?? .distantPast
    if left != right { return left > right }
    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
  }

  /// "3 mi NE · Repeater", or just the kind of node while the distance is unknown.
  var summary: String {
    [distanceText, type.localizedName].compactMap(\.self).joined(separator: " · ")
  }

  private var distanceText: String? {
    guard let offset else { return nil }
    let distance = Measurement(value: offset.meters, unit: UnitLength.meters)
      .formatted(.measurement(width: .abbreviated, usage: .road))
    guard offset.meters >= Self.minimumDirectionDistance else { return distance }
    return "\(distance) \(offset.direction.abbreviation)"
  }

  /// Driving directions. In CarPlay, `maps:` opens the navigation app used last, not always Apple Maps.
  /// The fixed format keeps a decimal point in every region.
  var directionsURL: URL? {
    URL(string: String(format: "maps://?daddr=%.6f,%.6f&dirflg=d", latitude, longitude))
  }
}

/// One of the eight compass directions.
enum CompassDirection: Int, CaseIterable {
  case north, northEast, east, southEast, south, southWest, west, northWest

  /// The starting direction of the shortest path between two points.
  init(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) {
    let startLatitude = origin.latitude * .pi / 180
    let endLatitude = destination.latitude * .pi / 180
    let longitudeDelta = (destination.longitude - origin.longitude) * .pi / 180
    let y = sin(longitudeDelta) * cos(endLatitude)
    let x = cos(startLatitude) * sin(endLatitude)
      - sin(startLatitude) * cos(endLatitude) * cos(longitudeDelta)
    self.init(degrees: atan2(y, x) * 180 / .pi)
  }

  /// Rounds a bearing, in degrees clockwise from north, to the closest direction.
  init(degrees: Double) {
    let count = Self.allCases.count
    let step = Int((degrees / (360 / Double(count))).rounded()) % count
    self = Self.allCases[(step + count) % count]
  }

  var abbreviation: String {
    switch self {
    case .north: L10n.Localizable.Carplay.Direction.north
    case .northEast: L10n.Localizable.Carplay.Direction.northEast
    case .east: L10n.Localizable.Carplay.Direction.east
    case .southEast: L10n.Localizable.Carplay.Direction.southEast
    case .south: L10n.Localizable.Carplay.Direction.south
    case .southWest: L10n.Localizable.Carplay.Direction.southWest
    case .west: L10n.Localizable.Carplay.Direction.west
    case .northWest: L10n.Localizable.Carplay.Direction.northWest
    }
  }
}
