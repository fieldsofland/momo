import Foundation
import MomoCore
import AppKit
import SwiftUI

/// Screen perimeter anchor so the HUD always stays 20pt padded from screen edges
/// and expands inward (never clipping off-screen when opening Trackpad or Presets).
public enum ScreenAnchor: String, Codable, CaseIterable, Sendable {
    case bottomRight
    case bottomCenter
    case bottomLeft
    case topRight
    case topCenter
    case topLeft

    public var swiftUIAlignment: Alignment {
        switch self {
        case .bottomRight: return .bottomTrailing
        case .bottomCenter: return .bottom
        case .bottomLeft: return .bottomLeading
        case .topRight: return .topTrailing
        case .topCenter: return .top
        case .topLeft: return .topLeading
        }
    }

    public var scaleAnchor: UnitPoint {
        switch self {
        case .bottomRight: return .bottomTrailing
        case .bottomCenter: return .bottom
        case .bottomLeft: return .bottomLeading
        case .topRight: return .topTrailing
        case .topCenter: return .top
        case .topLeft: return .topLeading
        }
    }

    public var isRightAligned: Bool {
        self == .bottomRight || self == .topRight
    }

    public var isLeftAligned: Bool {
        self == .bottomLeft || self == .topLeft
    }

    public var isTopAligned: Bool {
        self == .topRight || self == .topCenter || self == .topLeft
    }

    /// Compute the exact visible-card origin on screen for a given visible size with uniform edge padding.
    public func panelOrigin(
        panelSize: CGSize,
        shadowInset: CGFloat,
        edgePadding: CGFloat,
        in visibleFrame: CGRect
    ) -> CGPoint {
        let x: CGFloat
        switch self {
        case .bottomLeft, .topLeft:
            x = visibleFrame.minX + edgePadding - shadowInset
        case .bottomCenter, .topCenter:
            x = visibleFrame.midX - panelSize.width * 0.5
        case .bottomRight, .topRight:
            x = visibleFrame.maxX - edgePadding - (panelSize.width - shadowInset)
        }

        let y: CGFloat
        switch self {
        case .bottomLeft, .bottomCenter, .bottomRight:
            y = visibleFrame.minY + edgePadding - shadowInset
        case .topLeft, .topCenter, .topRight:
            y = visibleFrame.maxY - edgePadding - (panelSize.height - shadowInset)
        }

        return CGPoint(x: x, y: y)
    }

    /// Snap any dragged visible-card center to the nearest perimeter slot.
    public static func nearest(to cardCenter: CGPoint, in visibleFrame: CGRect) -> ScreenAnchor {
        let relX = (cardCenter.x - visibleFrame.minX) / max(1, visibleFrame.width)
        let relY = (cardCenter.y - visibleFrame.minY) / max(1, visibleFrame.height)
        let isTop = relY > 0.55

        if relX < 0.33 {
            return isTop ? .topLeft : .bottomLeft
        } else if relX > 0.67 {
            return isTop ? .topRight : .bottomRight
        } else {
            return isTop ? .topCenter : .bottomCenter
        }
    }

    /// Compute the exact visible card rect inside the fixed transparent panel coordinate space (Cocoa bottom-left).
    public func visibleRectInPanel(
        cardSize: CGSize,
        panelSize: CGSize,
        shadowInset: CGFloat
    ) -> CGRect {
        let x: CGFloat
        switch self {
        case .bottomLeft, .topLeft:
            x = shadowInset
        case .bottomCenter, .topCenter:
            x = (panelSize.width - cardSize.width) * 0.5
        case .bottomRight, .topRight:
            x = panelSize.width - shadowInset - cardSize.width
        }

        // Cocoa coordinates: y = 0 is bottom of panel
        let y: CGFloat
        switch self {
        case .bottomLeft, .bottomCenter, .bottomRight:
            y = shadowInset
        case .topLeft, .topCenter, .topRight:
            y = panelSize.height - shadowInset - cardSize.height
        }

        return CGRect(x: x, y: y, width: cardSize.width, height: cardSize.height)
    }

    public static func loadSaved() -> ScreenAnchor {
        MomoConfig.string(for: "anchor").flatMap(Self.init(rawValue:)) ?? .bottomRight
    }

    public func save() {
        try? MomoConfig.update(["anchor": rawValue])
    }
}

/// Smooth 120Hz critically-tuned spring animator for snapping the floating panel cleanly to screen edges.
@MainActor
public final class WindowSpringSnapper {
    nonisolated(unsafe) private var timer: Timer?
    private var current: CGPoint = .zero
    private var velocity: CGPoint = .zero
    private var target: CGPoint = .zero
    private var lastTick: TimeInterval = 0
    private var onUpdate: ((CGPoint) -> Void)?
    private var onFinish: (() -> Void)?

    public init() {}

    deinit {
        timer?.invalidate()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func animate(
        from start: CGPoint,
        to destination: CGPoint,
        initialVelocity: CGPoint = .zero,
        stiffness: CGFloat = 340,
        damping: CGFloat = 30,
        onUpdate: @escaping (CGPoint) -> Void,
        onFinish: (() -> Void)? = nil
    ) {
        stop()
        current = start
        target = destination
        velocity = initialVelocity
        self.onUpdate = onUpdate
        self.onFinish = onFinish
        lastTick = ProcessInfo.processInfo.systemUptime

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.step(stiffness: stiffness, damping: damping)
            }
        }
    }

    private func step(stiffness: CGFloat, damping: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(min(1.0 / 30.0, max(1.0 / 240.0, now - lastTick)))
        lastTick = now

        let dx = current.x - target.x
        let dy = current.y - target.y

        let ax = -stiffness * dx - damping * velocity.x
        let ay = -stiffness * dy - damping * velocity.y

        velocity.x += ax * dt
        velocity.y += ay * dt
        current.x += velocity.x * dt
        current.y += velocity.y * dt

        if hypot(current.x - target.x, current.y - target.y) < 0.35 && hypot(velocity.x, velocity.y) < 3.0 {
            current = target
            onUpdate?(target)
            stop()
            onFinish?()
            return
        }

        onUpdate?(current)
    }
}
