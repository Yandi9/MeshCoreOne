import MapLibre
import UIKit

extension MC1MapView {
  enum IdleFrameRate {
    static let idleFramesPerSecond = MLNMapViewPreferredFramesPerSecond(rawValue: 1)
    static let settleDelay: Duration = .milliseconds(500)
  }

  final class IdleAwareMapView: MLNMapView {
    var onUserActivity: (() -> Void)?
    var onBoundsSizeChange: (() -> Void)?
    var onWindowChange: ((Bool) -> Void)?
    private var lastBoundsSize: CGSize = .zero

    /// Apple's map behind MapLibre's transparent one, while the Apple Maps style is active.
    var appleBasemap: AppleMapsBasemap? {
      didSet {
        guard oldValue !== appleBasemap else { return }
        oldValue?.mapView.removeFromSuperview()
        if let basemapView = appleBasemap?.mapView {
          insertSubview(basemapView, at: 0)
        }
        setNeedsLayout()
      }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
      var hitView = super.hitTest(point, with: event)
      if hitView != nil, let legalLink = appleBasemap?.legalLink(at: point, in: self, with: event) {
        hitView = legalLink
      }
      if hitView != nil, let event, event.type != .hover {
        onUserActivity?()
      }
      return hitView
    }

    /// MapLibre lists its own elements for VoiceOver and leaves out subviews, so Apple's map is not read a second
    /// time. Its legal link takes the place of MapLibre's credits button, which is hidden while Apple's map shows.
    override func accessibilityElement(at index: Int) -> Any? {
      let element = super.accessibilityElement(at: index)
      guard element as? UIView === attributionButton, let legalLink = appleBasemap?.legalLink(in: self) else {
        return element
      }
      legalLink.isAccessibilityElement = true
      legalLink.accessibilityTraits.insert(.link)
      if legalLink.accessibilityLabel == nil {
        legalLink.accessibilityLabel = attributionButton.accessibilityLabel
      }
      return legalLink
    }

    override func index(ofAccessibilityElement element: Any) -> Int {
      guard let view = element as? UIView, view === appleBasemap?.legalLink(in: self) else {
        return super.index(ofAccessibilityElement: element)
      }
      return super.index(ofAccessibilityElement: attributionButton)
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      if bounds.size != lastBoundsSize {
        lastBoundsSize = bounds.size
        onBoundsSizeChange?()
      }
      appleBasemap?.layout(in: self)
      appleBasemap?.align(with: self)
    }

    override func didMoveToWindow() {
      onWindowChange?(window != nil)
      super.didMoveToWindow()
    }
  }
}

extension MC1MapView.Coordinator {
  func configureIdleFrameRate() {
    idleMapView.onUserActivity = { [weak self] in
      self?.wakeFrameRate()
    }
    idleMapView.onWindowChange = { [weak self] isAttached in
      guard let self else { return }
      if isAttached {
        self.wakeFrameRate()
      } else {
        self.pauseIdleMonitoring()
      }
    }
  }

  func wakeFrameRate() {
    guard !isDismantled else { return }
    idleActivityGeneration &+= 1
    if mapView.preferredFramesPerSecond != .default {
      mapView.preferredFramesPerSecond = .default
    }
    scheduleIdleThrottleIfNeeded()
  }

  func pauseIdleMonitoring() {
    idleTaskToken &+= 1
    idleFrameRateTask?.cancel()
    idleFrameRateTask = nil
  }

  func tearDownIdleFrameRate() {
    pauseIdleMonitoring()
    idleMapView.onUserActivity = nil
    idleMapView.onBoundsSizeChange = nil
    idleMapView.onWindowChange = nil
  }

  /// True while neither a gesture nor an animation moves the camera.
  var isCameraAtRest: Bool {
    guard !isUserInteracting else { return false }
    let hasActiveGesture = mapView.gestureRecognizers?.contains {
      $0.state == .began || $0.state == .changed
    } ?? false
    return !hasActiveGesture
  }

  private func scheduleIdleThrottleIfNeeded() {
    guard !isDismantled, mapView.window != nil, idleFrameRateTask == nil else { return }
    let clock = idleClock
    idleTaskToken &+= 1
    let token = idleTaskToken
    idleFrameRateTask = Task { [weak self] in
      defer {
        if let self, self.idleTaskToken == token {
          self.idleFrameRateTask = nil
        }
      }
      while let self, !Task.isCancelled, !self.isDismantled, self.mapView.window != nil {
        let observedGeneration = self.idleActivityGeneration
        do {
          try await clock.sleep(for: MC1MapView.IdleFrameRate.settleDelay)
        } catch {
          return
        }
        guard !Task.isCancelled, !self.isDismantled, self.mapView.window != nil else { return }
        if self.idleActivityGeneration == observedGeneration, self.isCameraAtRest {
          self.mapView.preferredFramesPerSecond = MC1MapView.IdleFrameRate.idleFramesPerSecond
          // Catches a turned map that came to rest without a final camera callback, as after a scroll wheel.
          self.settleAppleBasemap()
          return
        }
      }
    }
  }
}
