import XCTest

/// Not part of the app. Opens the Map tab with Apple Maps and taps Apple's legal link the way a finger does.
final class LegalTapUITests: XCTestCase {
  private static let folder = URL(filePath: "/tmp/mc1-legal-tap")

  @MainActor private func save(_ name: String) throws {
    try XCUIScreen.main.screenshot().pngRepresentation.write(to: Self.folder.appending(path: name + ".png"))
  }

  @MainActor func testLegalLinkOpens() throws {
    try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
    let app = XCUIApplication()
    app.launchArguments = ["-screenshotMode", "-mapStyleSelection", "apple"]
    app.launch()
    let tab = app.tabBars.buttons["Map"].firstMatch
    XCTAssertTrue(tab.waitForExistence(timeout: 60))
    tab.tap()
    sleep(25)
    try save("1-map")
    try app.debugDescription.write(to: Self.folder.appending(path: "tree.txt"), atomically: true, encoding: .utf8)

    let links = app.links.allElementsBoundByIndex
    var report = links.map { "link \($0.label) \($0.frame) hittable=\($0.isHittable)" }.joined(separator: "\n") + "\n"
    let link = try XCTUnwrap(links.first { $0.frame.width < 80 && $0.frame.height < 44 && $0.frame.height > 0 }, "no legal link")
    let window = app.windows.firstMatch
    window.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: link.frame.midX, dy: link.frame.midY)).tap()
    sleep(12)
    try save("2-after-tap")
    let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    report += "app state \(app.state.rawValue), Safari state \(safari.state.rawValue) (4 is in front)\n"
    if safari.state == .runningForeground {
      report += "address: \(safari.textFields.allElementsBoundByIndex.map { "\($0.label)=\($0.value ?? "")" })\n"
    }
    try report.write(to: Self.folder.appending(path: "report.txt"), atomically: true, encoding: .utf8)
    XCTAssertNotEqual(app.state, .runningForeground)
  }
}
