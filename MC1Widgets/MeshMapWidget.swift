import SwiftUI
import WidgetKit

/// This radio and the nodes around it on a small map. On iOS 26 and later the small
/// size also appears in CarPlay, where the system scales it up and removes the background.
struct MeshMapWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: MeshMapWidgetInfo.kind, provider: MeshMapProvider()) { entry in
      MeshMapView(entry: entry)
        .containerBackground(.background, for: .widget)
        .widgetURL(MeshMapWidgetInfo.url)
    }
    .configurationDisplayName("Mesh Map")
    .description("See your radio and nearby nodes on a map.")
    .supportedFamilies([.systemSmall, .systemMedium])
    .contentMarginsDisabled()
  }
}
