import Foundation

/// What the Mesh Map widget draws: this radio and the located nodes around it.
///
/// The widget can't open the app's database, so the app hands it this through
/// ``MeshMapSnapshotStore``. It holds no keys, messages, or node names.
struct MeshMapSnapshot: Codable, Equatable, Sendable {
  struct Position: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    /// Rounds to about 10 m, so GPS jitter doesn't count as a change.
    init(latitude: Double, longitude: Double) {
      self.latitude = Self.rounded(latitude)
      self.longitude = Self.rounded(longitude)
    }

    /// Great-circle distance in meters.
    func distance(to other: Position) -> Double {
      let radians = Double.pi / 180
      let north = sin((other.latitude - latitude) * radians / 2)
      let east = sin((other.longitude - longitude) * radians / 2)
      let haversine = north * north + cos(latitude * radians) * cos(other.latitude * radians) * east * east
      return 2 * Self.earthRadiusMeters * asin(min(1, haversine.squareRoot()))
    }

    private static let earthRadiusMeters = 6_371_008.8
    private static let stepsPerDegree = 10000.0

    private static func rounded(_ degrees: Double) -> Double {
      (degrees * stepsPerDegree).rounded() / stepsPerDegree
    }
  }

  enum NodeKind: String, Codable, Sendable {
    case person
    case repeater
    case room
    case sensor
  }

  struct Node: Codable, Equatable, Sendable {
    let kind: NodeKind
    let position: Position
    let lastHeard: Date?

    /// Heard in the last day. The widget dims the others.
    func isRecent(at date: Date) -> Bool {
      guard let lastHeard else { return false }
      return date.timeIntervalSince(lastHeard) < Self.recentInterval
    }

    private static let recentInterval: TimeInterval = 24 * 60 * 60
  }

  static let maximumNodes = 40
  /// Farther nodes would shrink the local mesh to a single clump.
  static let maximumDistanceMeters = 200_000.0

  let radioID: UUID
  let radioName: String
  let ownPosition: Position?
  /// Whether `ownPosition` is the phone's last fix rather than the position set on the radio.
  let isPhonePosition: Bool
  /// Nearest first.
  let nodes: [Node]
  /// Counts the nodes past `maximumNodes` too.
  let nodesInRange: Int

  /// Keeps the nodes nearest to the radio or, without a position for it, to the center of the biggest cluster.
  init(radioID: UUID, radioName: String, ownPosition: Position?, isPhonePosition: Bool, candidates: [Node]) {
    self.radioID = radioID
    self.radioName = radioName
    self.ownPosition = ownPosition
    self.isPhonePosition = isPhonePosition
    guard let center = ownPosition ?? Self.clusterCenter(of: candidates.map(\.position)) else {
      nodes = []
      nodesInRange = 0
      return
    }
    let inRange = candidates
      .map { (node: $0, distance: center.distance(to: $0.position)) }
      .filter { $0.distance <= Self.maximumDistanceMeters }
    nodesInRange = inRange.count
    nodes = inRange
      .sorted { $0.distance < $1.distance }
      .prefix(Self.maximumNodes)
      .map(\.node)
  }

  /// Every position on the map: the nodes in order, then the radio's own.
  var positions: [Position] {
    nodes.map(\.position) + (ownPosition.map { [$0] } ?? [])
  }

  var nearestRepeaterMeters: Double? {
    guard let ownPosition, let repeater = nodes.first(where: { $0.kind == .repeater }) else { return nil }
    return ownPosition.distance(to: repeater.position)
  }

  /// Whether the widget would draw both the same way at `date`. A later last-heard time
  /// alone doesn't show, so it shouldn't spend one of WidgetKit's budgeted reloads.
  static func looksSame(_ lhs: MeshMapSnapshot?, _ rhs: MeshMapSnapshot?, at date: Date) -> Bool {
    guard let lhs, let rhs else { return lhs == nil && rhs == nil }
    return lhs.radioName == rhs.radioName
      && lhs.ownPosition == rhs.ownPosition
      && lhs.nodesInRange == rhs.nodesInRange
      && lhs.nodes.elementsEqual(rhs.nodes) {
        $0.kind == $1.kind && $0.position == $1.position && $0.isRecent(at: date) == $1.isRecent(at: date)
      }
  }

  /// The position with the most others in range and, among equals, the shortest way to them.
  private static func clusterCenter(of positions: [Position]) -> Position? {
    positions
      .map { center in
        let distances = positions.map(center.distance).filter { $0 <= maximumDistanceMeters }
        return (position: center, count: distances.count, total: distances.reduce(0, +))
      }
      .max { ($0.count, $1.total) < ($1.count, $0.total) }?
      .position
  }
}
