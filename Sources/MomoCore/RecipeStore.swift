import Foundation

/// Predetermined, Apple-minimalist animatable UI elements so every saved or agent-imported
/// motion recipe always maps to a clean, recognizable programmatic preview specimen.
public enum MotionSubject: String, Codable, Sendable, CaseIterable {
    case list
    case text
    case card
    case grid
    case sheet
    case modal
    case toast
    case button
    case tabs
    case popover
    case accordion
    case morph
    case number
    case icon
    case drawer
    case carousel
    case toggle
    case progress
    case shimmer

    public var label: String {
        switch self {
        case .list: return "Rows"
        case .text: return "Text"
        case .card: return "Card"
        case .grid: return "Grid"
        case .sheet: return "Sheet"
        case .modal: return "Modal"
        case .toast: return "Toast"
        case .button: return "Button"
        case .tabs: return "Tabs"
        case .popover: return "Popover"
        case .accordion: return "Accordion"
        case .morph: return "Morph"
        case .number: return "Number"
        case .icon: return "Icon Swap"
        case .drawer: return "Drawer"
        case .carousel: return "Carousel"
        case .toggle: return "Toggle"
        case .progress: return "Progress"
        case .shimmer: return "Shimmer"
        }
    }

    /// True when this element naturally contains a dynamic number of children (2, 4, 6, 10, or 100).
    public var supportsStagger: Bool {
        switch self {
        case .list, .text, .grid, .carousel: return true
        default: return false
        }
    }
}

/// Universal behavioral role of the animation, independent of the target element.
public enum MotionRole: String, Codable, Sendable, CaseIterable {
    case entrance
    case exit
    case emphasis
    case transition
    case ambient

    public var label: String {
        switch self {
        case .entrance: return "Enter"
        case .exit: return "Exit"
        case .emphasis: return "Tap"
        case .transition: return "Switch"
        case .ambient: return "Loop"
        }
    }
}

/// Legacy kind retained for backwards-compatible decoding of earlier `~/.momo/recipes.json` files.
public enum MotionRecipeKind: String, Codable, Sendable, CaseIterable {
    case stagger
    case textReveal
    case entrance
    case exit
    case sheet
    case pop

    public var label: String {
        switch self {
        case .stagger: return "Stagger"
        case .textReveal: return "Text Reveal"
        case .entrance: return "Entrance"
        case .exit: return "Exit"
        case .sheet: return "Sheet"
        case .pop: return "Pop"
        }
    }

    public var shortLabel: String {
        switch self {
        case .stagger: return "Stagger"
        case .textReveal: return "Text"
        case .entrance: return "Enter"
        case .exit: return "Exit"
        case .sheet: return "Sheet"
        case .pop: return "Pop"
        }
    }

    public var defaultSubject: MotionSubject {
        switch self {
        case .stagger: return .list
        case .textReveal: return .text
        case .entrance, .exit: return .card
        case .sheet: return .sheet
        case .pop: return .modal
        }
    }

    public var defaultRole: MotionRole {
        switch self {
        case .exit: return .exit
        default: return .entrance
        }
    }
}

public enum MotionRecipeDirection: String, Codable, Sendable, CaseIterable {
    case up
    case down
    case left
    case right
    case none

    public var label: String {
        switch self {
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .none: return "In Place"
        }
    }

    /// Initial offset vector before settling to 0 (or final offset for `.exit`).
    public func offsetVector(distance: Double) -> (dx: Double, dy: Double) {
        switch self {
        case .up: return (0, distance)
        case .down: return (0, -distance)
        case .left: return (distance, 0)
        case .right: return (-distance, 0)
        case .none: return (0, 0)
        }
    }
}

public enum StaggerOrder: String, Codable, Sendable, CaseIterable {
    case reading
    case reverse
    case centerOut

    public var label: String {
        switch self {
        case .reading: return "Reading"
        case .reverse: return "Reverse"
        case .centerOut: return "Center Out"
        }
    }
}

public enum StaggerCapStrategy: String, Codable, Sendable, CaseIterable {
    /// Keep exact `stepMs` for small counts; smoothly compress step to fit inside `maxTotalDelayMs` for large counts.
    case compress
    /// Clamp every item's delay at `maxTotalDelayMs`.
    case clamp
    /// Stagger only items visible in the initial viewport; offscreen items mount immediately.
    case viewportOnly

    public var label: String {
        switch self {
        case .compress: return "Compress"
        case .clamp: return "Clamp"
        case .viewportOnly: return "Viewport"
        }
    }
}

/// Count-agnostic stagger specification that scales cleanly whether a caller has 2, 4, 6, 8, 10, or 100 items.
public struct StaggerSpec: Codable, Sendable, Equatable {
    public let stepMs: Double
    public let maxTotalDelayMs: Double
    public let order: StaggerOrder
    public let capStrategy: StaggerCapStrategy
    public let overflow: String

    public init(
        stepMs: Double,
        maxTotalDelayMs: Double = 600,
        order: StaggerOrder = .reading,
        capStrategy: StaggerCapStrategy = .compress,
        overflow: String = "visibleOnly"
    ) {
        let safeStep = stepMs.isFinite ? max(0, min(2000, stepMs)) : 0
        let safeMax = maxTotalDelayMs.isFinite ? max(safeStep, min(4000, maxTotalDelayMs)) : max(safeStep, 600)
        self.stepMs = safeStep
        self.maxTotalDelayMs = safeMax
        self.order = order
        self.capStrategy = capStrategy
        self.overflow = overflow
    }

    private enum CodingKeys: String, CodingKey {
        case stepMs, maxTotalDelayMs, order, capStrategy, overflow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let stepMs = try c.decodeIfPresent(Double.self, forKey: .stepMs) ?? 0
        let maxTotalDelayMs = try c.decodeIfPresent(Double.self, forKey: .maxTotalDelayMs) ?? 600
        let order = try c.decodeIfPresent(StaggerOrder.self, forKey: .order) ?? .reading
        let capStrategy = try c.decodeIfPresent(StaggerCapStrategy.self, forKey: .capStrategy) ?? .compress
        let overflow = try c.decodeIfPresent(String.self, forKey: .overflow) ?? "visibleOnly"
        self.init(
            stepMs: stepMs,
            maxTotalDelayMs: maxTotalDelayMs,
            order: order,
            capStrategy: capStrategy,
            overflow: overflow
        )
    }

    /// Universal delay calculation for item `index` out of any `count` (`2...100+`).
    public func delayMs(index: Int, count: Int) -> Double {
        guard count > 1, stepMs > 0 else { return 0 }
        let clampedIndex = max(0, min(count - 1, index))
        let rank: Double
        switch order {
        case .reading:
            rank = Double(clampedIndex)
        case .reverse:
            rank = Double(count - 1 - clampedIndex)
        case .centerOut:
            let mid = Double(count - 1) * 0.5
            rank = abs(Double(clampedIndex) - mid)
        }
        let maxRank: Double = order == .centerOut ? max(1.0, Double(count - 1) * 0.5) : Double(count - 1)

        switch capStrategy {
        case .compress:
            let effectiveStep = min(stepMs, maxTotalDelayMs / max(1.0, maxRank))
            return rank * effectiveStep
        case .clamp, .viewportOnly:
            return min(maxTotalDelayMs, rank * stepMs)
        }
    }

    public var formulaDescription: String {
        switch capStrategy {
        case .compress:
            return "delay(i, count) = min(stepMs, maxTotalDelayMs / max(1, count - 1)) * rank(i)"
        case .clamp:
            return "delay(i) = min(maxTotalDelayMs, rank(i) * stepMs)"
        case .viewportOnly:
            return "delay(i) = inViewport(i) ? min(maxTotalDelayMs, rank(i) * stepMs) : 0"
        }
    }
}

/// Reusable, curve-driven motion principle bound to a predetermined animatable UI element.
public struct MotionRecipe: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let subject: MotionSubject
    public let role: MotionRole
    public let kind: MotionRecipeKind
    public let direction: MotionRecipeDirection
    public let curveName: String
    public let bezier: BezierFit?
    public let spring: SpringFit?
    public let durationMs: Double
    public let stagger: StaggerSpec?
    public let offsetPx: Double
    public let fromOpacity: Double
    public let toOpacity: Double
    public let fromScale: Double
    public let toScale: Double
    public let blurPx: Double?
    public let clippedMask: Bool
    public let notes: String?
    public let source: String?

    /// Convenience accessor for stagger step in ms (nil when not staggered).
    public var staggerMs: Double? {
        stagger.flatMap { $0.stepMs > 0 ? $0.stepMs : nil }
    }

    public init(
        id: String,
        name: String,
        subject: MotionSubject? = nil,
        role: MotionRole? = nil,
        kind: MotionRecipeKind? = nil,
        direction: MotionRecipeDirection = .up,
        curveName: String = "Dease 2",
        bezier: BezierFit? = BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
        spring: SpringFit? = nil,
        durationMs: Double = 360,
        stagger: StaggerSpec? = nil,
        staggerMs: Double? = nil,
        offsetPx: Double = 24,
        fromOpacity: Double = 0,
        toOpacity: Double = 1,
        fromScale: Double = 1,
        toScale: Double = 1,
        blurPx: Double? = nil,
        clippedMask: Bool = false,
        notes: String? = nil,
        source: String? = nil
    ) {
        let resolvedSubject = subject ?? kind?.defaultSubject ?? .card
        let resolvedRole = role ?? kind?.defaultRole ?? .entrance
        let resolvedStagger: StaggerSpec? = stagger ?? staggerMs.flatMap { ($0.isFinite && $0 > 0) ? StaggerSpec(stepMs: $0) : nil }
        let safeDuration = durationMs.isFinite ? max(40, min(6000, durationMs)) : 360
        let safeOffset = offsetPx.isFinite ? max(0, min(400, offsetPx)) : 24
        let safeFromOpacity = fromOpacity.isFinite ? max(0, min(1, fromOpacity)) : 0
        let safeToOpacity = toOpacity.isFinite ? max(0, min(1, toOpacity)) : 1
        let safeFromScale = fromScale.isFinite ? max(0.2, min(2.0, fromScale)) : 1
        let safeToScale = toScale.isFinite ? max(0.2, min(2.0, toScale)) : 1
        let safeBlur = blurPx.flatMap { ($0.isFinite && $0 > 0.05) ? min(40, $0) : nil }
        let safeBezier = bezier.map(MotionPreset.sanitizeBezier)
        let safeSpring = spring.map(MotionPreset.sanitizeSpring)
        let resolvedKind: MotionRecipeKind
        if let kind {
            resolvedKind = kind
        } else if resolvedRole == .exit {
            resolvedKind = .exit
        } else if resolvedSubject == .text {
            resolvedKind = .textReveal
        } else if resolvedSubject == .sheet {
            resolvedKind = .sheet
        } else if resolvedStagger != nil {
            resolvedKind = .stagger
        } else if abs(safeFromScale - safeToScale) > 0.01 && safeOffset < 1 {
            resolvedKind = .pop
        } else {
            resolvedKind = .entrance
        }

        self.id = id
        self.name = name
        self.subject = resolvedSubject
        self.role = resolvedRole
        self.kind = resolvedKind
        self.direction = direction
        self.curveName = curveName
        self.bezier = safeBezier
        self.spring = safeSpring
        self.durationMs = safeDuration
        self.stagger = resolvedStagger
        self.offsetPx = safeOffset
        self.fromOpacity = safeFromOpacity
        self.toOpacity = safeToOpacity
        self.fromScale = safeFromScale
        self.toScale = safeToScale
        self.blurPx = safeBlur
        self.clippedMask = clippedMask
        self.notes = notes
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, subject, role, kind, direction, curveName, bezier, spring
        case durationMs, stagger, staggerMs, offsetPx, fromOpacity, toOpacity
        case fromScale, toScale, blurPx, clippedMask, notes, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let kind = try c.decodeIfPresent(MotionRecipeKind.self, forKey: .kind)
        let subject = try c.decodeIfPresent(MotionSubject.self, forKey: .subject)
        let role = try c.decodeIfPresent(MotionRole.self, forKey: .role)
        let direction = try c.decodeIfPresent(MotionRecipeDirection.self, forKey: .direction) ?? .up
        let curveName = try c.decodeIfPresent(String.self, forKey: .curveName) ?? "Dease 2"
        let decodedBezier: BezierFit?
        if c.contains(.bezier) {
            if let b = try? c.decodeIfPresent(BezierFit.self, forKey: .bezier) {
                decodedBezier = MotionPreset.sanitizeBezier(b)
            } else if let arr = try? c.decode([Double].self, forKey: .bezier), arr.count == 4 {
                decodedBezier = MotionPreset.sanitizeBezier(
                    BezierFit(x1: arr[0], y1: arr[1], x2: arr[2], y2: arr[3], rmse: 0, rSquared: 1)
                )
            } else {
                decodedBezier = nil
            }
        } else {
            decodedBezier = nil
        }
        let decodedSpring: SpringFit?
        if c.contains(.spring) {
            if let s = try? c.decodeIfPresent(SpringFit.self, forKey: .spring) {
                decodedSpring = MotionPreset.sanitizeSpring(s)
            } else {
                decodedSpring = nil
            }
        } else {
            decodedSpring = nil
        }
        let bezier = decodedBezier ?? (decodedSpring == nil
            ? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0)
            : nil)
        let spring = decodedSpring
        let durationMs = try c.decodeIfPresent(Double.self, forKey: .durationMs) ?? 360
        let stagger = try c.decodeIfPresent(StaggerSpec.self, forKey: .stagger)
        let legacyStaggerMs = try c.decodeIfPresent(Double.self, forKey: .staggerMs)
        let offsetPx = try c.decodeIfPresent(Double.self, forKey: .offsetPx) ?? 24
        let fromOpacity = try c.decodeIfPresent(Double.self, forKey: .fromOpacity) ?? 0
        let toOpacity = try c.decodeIfPresent(Double.self, forKey: .toOpacity) ?? 1
        let fromScale = try c.decodeIfPresent(Double.self, forKey: .fromScale) ?? 1
        let toScale = try c.decodeIfPresent(Double.self, forKey: .toScale) ?? 1
        let blurPx = try c.decodeIfPresent(Double.self, forKey: .blurPx)
        let clippedMask = try c.decodeIfPresent(Bool.self, forKey: .clippedMask) ?? false
        let notes = try c.decodeIfPresent(String.self, forKey: .notes)
        let source = try c.decodeIfPresent(String.self, forKey: .source)

        self.init(
            id: id,
            name: name,
            subject: subject,
            role: role,
            kind: kind,
            direction: direction,
            curveName: curveName,
            bezier: bezier,
            spring: spring,
            durationMs: durationMs,
            stagger: stagger,
            staggerMs: legacyStaggerMs,
            offsetPx: offsetPx,
            fromOpacity: fromOpacity,
            toOpacity: toOpacity,
            fromScale: fromScale,
            toScale: toScale,
            blurPx: blurPx,
            clippedMask: clippedMask,
            notes: notes,
            source: source
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(subject, forKey: .subject)
        try c.encode(role, forKey: .role)
        try c.encode(kind, forKey: .kind)
        try c.encode(direction, forKey: .direction)
        try c.encode(curveName, forKey: .curveName)
        try c.encodeIfPresent(bezier, forKey: .bezier)
        try c.encodeIfPresent(spring, forKey: .spring)
        try c.encode(durationMs, forKey: .durationMs)
        try c.encodeIfPresent(stagger, forKey: .stagger)
        try c.encode(offsetPx, forKey: .offsetPx)
        try c.encode(fromOpacity, forKey: .fromOpacity)
        try c.encode(toOpacity, forKey: .toOpacity)
        try c.encode(fromScale, forKey: .fromScale)
        try c.encode(toScale, forKey: .toScale)
        try c.encodeIfPresent(blurPx, forKey: .blurPx)
        try c.encode(clippedMask, forKey: .clippedMask)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encodeIfPresent(source, forKey: .source)
    }

    /// Evaluate the recipe's easing curve at normalized item progress `u` in `[0, 1]`.
    public func evaluate(at u: Double) -> Double {
        let clamped = max(0, min(1, u))
        if let s = spring, bezier == nil {
            let durSec = max(0.08, durationMs / 1000.0)
            return CurveMath.evalSpring(
                tSec: clamped * durSec,
                mass: s.mass,
                stiffness: s.stiffness,
                damping: s.damping,
                initialVelocity: s.initialVelocity
            )
        }
        let b = bezier ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
        return CurveMath.evalCubicBezier(x: clamped, x1: b.x1, y1: b.y1, x2: b.x2, y2: b.y2)
    }

    /// Preview specimen item count (display-only; exported specs are always count-agnostic).
    public var previewItemCount: Int {
        switch subject {
        case .list: return 4
        case .text: return 3
        case .grid: return 6
        case .carousel: return 3
        default: return 1
        }
    }

    /// Total duration of one full preview playback cycle in milliseconds.
    public var totalCycleMs: Double {
        let count = previewItemCount
        guard count > 1, let stagger else { return durationMs }
        let maxDelay = (0..<count).map { stagger.delayMs(index: $0, count: count) }.max() ?? 0
        return durationMs + maxDelay
    }

    /// Concise parameter summary without middle dots.
    public var parameterSummary: String {
        var parts: [String] = []
        parts.append("\(Int(round(durationMs)))ms")
        if let stagger, stagger.stepMs > 0 {
            parts.append("+\(Int(round(stagger.stepMs)))ms step (cap \(Int(round(stagger.maxTotalDelayMs)))ms)")
        }
        if offsetPx > 0.5, direction != .none {
            let axis = (direction == .up || direction == .down) ? "Y" : "X"
            let signed = Int(round(offsetPx))
            if role == .exit {
                parts.append("translate\(axis) 0->\(signed)px")
            } else {
                parts.append("translate\(axis) \(signed)px->0")
            }
        }
        if abs(fromScale - toScale) > 0.005 {
            parts.append(String(format: "scale %.2f->%.2f", fromScale, toScale))
        }
        if let blur = blurPx, blur > 0.5 {
            parts.append("blur \(Int(round(blur)))px->0")
        }
        if clippedMask {
            parts.append("masked")
        }
        if abs(fromOpacity - toOpacity) > 0.01 {
            parts.append("opacity \(Int(round(fromOpacity)))->\(Int(round(toOpacity)))")
        }
        if let b = bezier {
            parts.append("\(curveName) \(b.css)")
        } else if let s = spring {
            parts.append(String(format: "spring(k=%.0f, c=%.1f)", s.stiffness, s.damping))
        }
        return parts.joined(separator: " / ")
    }

    public var promptReference: String {
        "\(name) (\(subject.rawValue) \(role.rawValue) / \(parameterSummary))"
    }

    public var timingBadge: String {
        let dur = "\(Int(round(durationMs))) ms"
        if let step = staggerMs, step > 0 {
            return "\(dur) / +\(Int(round(step)))"
        }
        return dur
    }

    /// Universal, count-agnostic JSON specification (`momo.motion/v1`) for coding agents.
    /// Works identically whether applied to 2, 4, 6, 8, 10, or 100 items.
    public func compactAgentJSON() -> String {
        let vec = direction.offsetVector(distance: offsetPx)
        let isExit = (role == .exit)
        let fromX = isExit ? 0 : Int(round(vec.dx))
        let fromY = isExit ? 0 : Int(round(vec.dy))
        let toX = isExit ? Int(round(vec.dx)) : 0
        let toY = isExit ? Int(round(vec.dy)) : 0
        let blurVal = blurPx.map { round($0 * 10) / 10 } ?? 0

        var curveObj: [String: Any] = ["name": curveName]
        if let b = bezier {
            curveObj["type"] = "cubic-bezier"
            curveObj["value"] = [b.x1, b.y1, b.x2, b.y2]
            curveObj["css"] = b.css
        } else if let s = spring {
            curveObj["type"] = "spring"
            curveObj["mass"] = s.mass
            curveObj["stiffness"] = s.stiffness
            curveObj["damping"] = s.damping
        }

        var obj: [String: Any] = [
            "schema": "momo.motion/v1",
            "id": id,
            "name": name,
            "subject": subject.rawValue,
            "role": role.rawValue,
            "direction": direction.rawValue,
            "timing": [
                "durationMs": Int(round(durationMs)),
                "curve": curveObj
            ],
            "transform": [
                "from": ["x": fromX, "y": fromY, "scale": fromScale, "opacity": fromOpacity, "blur": isExit ? 0 : blurVal],
                "to": ["x": toX, "y": toY, "scale": toScale, "opacity": toOpacity, "blur": isExit ? blurVal : 0],
                "clippedMask": clippedMask
            ],
            "principles": [
                "preserveLayout": true,
                "transformOnly": subject != .accordion && subject != .morph,
                "repeat": role == .ambient ? "continuous" : (role == .emphasis ? "perInteraction" : "oncePerPresentation"),
                "reducedMotion": "instantFinalState"
            ]
        ]

        if let stagger, stagger.stepMs > 0 {
            obj["stagger"] = [
                "stepMs": Int(round(stagger.stepMs)),
                "maxTotalDelayMs": Int(round(stagger.maxTotalDelayMs)),
                "order": stagger.order.rawValue,
                "capStrategy": stagger.capStrategy.rawValue,
                "overflow": stagger.overflow,
                "formula": stagger.formulaDescription
            ]
        }

        if let notes, !notes.isEmpty { obj["notes"] = notes }
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return promptReference
    }

    public func cssSnippet() -> String {
        let ease = bezier?.css ?? "cubic-bezier(0.22, 1.00, 0.36, 1.00)"
        let dur = Int(round(durationMs))
        let vec = direction.offsetVector(distance: offsetPx)
        let isExit = (role == .exit)
        let fromTransform = cssTransform(dx: isExit ? 0 : vec.dx, dy: isExit ? 0 : vec.dy, scale: fromScale)
        let toTransform = cssTransform(dx: isExit ? vec.dx : 0, dy: isExit ? vec.dy : 0, scale: toScale)
        let blurFrom = (blurPx ?? 0) > 0 ? " filter: blur(\(Int(round(blurPx!)))px);" : ""
        let blurTo = (blurPx ?? 0) > 0 ? " filter: blur(0px);" : ""
        let slug = id.replacingOccurrences(of: "_", with: "-")
        let delayLine: String
        if let stagger, stagger.stepMs > 0 {
            let step = Int(round(stagger.stepMs))
            let cap = Int(round(stagger.maxTotalDelayMs))
            delayLine = "\n  animation-delay: calc(var(--index, 0) * min(\(step)ms, \(cap)ms / max(1, var(--count, 1) - 1)));"
        } else {
            delayLine = ""
        }
        return """
        @keyframes \(slug) {
          from { opacity: \(formatNum(fromOpacity)); transform: \(fromTransform);\(blurFrom) }
          to { opacity: \(formatNum(toOpacity)); transform: \(toTransform);\(blurTo) }
        }
        .\(slug) {
          animation: \(slug) \(dur)ms \(ease) both;\(delayLine)
        }
        """
    }

    public func framerMotionSnippet() -> String {
        let vec = direction.offsetVector(distance: offsetPx)
        let isExit = (role == .exit)
        let dx0 = isExit ? 0 : vec.dx
        let dy0 = isExit ? 0 : vec.dy
        let dx1 = isExit ? vec.dx : 0
        let dy1 = isExit ? vec.dy : 0
        let easeStr: String
        if let b = bezier {
            easeStr = String(format: "[%.2f, %.2f, %.2f, %.2f]", b.x1, b.y1, b.x2, b.y2)
        } else {
            easeStr = "[0.22, 1.00, 0.36, 1.00]"
        }
        let delayStr: String
        if let stagger, stagger.stepMs > 0 {
            delayStr = String(
                format: ", delay: index * Math.min(%.3f, %.3f / Math.max(1, count - 1))",
                stagger.stepMs / 1000.0,
                stagger.maxTotalDelayMs / 1000.0
            )
        } else {
            delayStr = ""
        }
        let blurInit = (blurPx ?? 0) > 0 ? ", filter: \"blur(\(Int(round(blurPx!)))px)\"" : ""
        let blurAnim = (blurPx ?? 0) > 0 ? ", filter: \"blur(0px)\"" : ""
        return """
        initial={{ opacity: \(formatNum(fromOpacity)), x: \(Int(round(dx0))), y: \(Int(round(dy0))), scale: \(formatNum(fromScale))\(blurInit) }}
        animate={{ opacity: \(formatNum(toOpacity)), x: \(Int(round(dx1))), y: \(Int(round(dy1))), scale: \(formatNum(toScale))\(blurAnim) }}
        transition={{ duration: \(String(format: "%.3f", durationMs / 1000.0)), ease: \(easeStr)\(delayStr) }}
        """
    }

    public func swiftUISnippet() -> String {
        let b = bezier ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
        let vec = direction.offsetVector(distance: offsetPx)
        let delayPart: String
        if let stagger, stagger.stepMs > 0 {
            delayPart = String(
                format: ".delay(Double(index) * min(%.3f, %.3f / Double(max(1, count - 1))))",
                stagger.stepMs / 1000.0,
                stagger.maxTotalDelayMs / 1000.0
            )
        } else {
            delayPart = ""
        }
        let curve = String(format: ".timingCurve(%.2f, %.2f, %.2f, %.2f, duration: %.3f)%@", b.x1, b.y1, b.x2, b.y2, durationMs / 1000.0, delayPart)
        return """
        .opacity(isVisible ? \(formatNum(toOpacity)) : \(formatNum(fromOpacity)))
        .offset(x: isVisible ? 0 : \(Int(round(vec.dx))), y: isVisible ? 0 : \(Int(round(vec.dy))))
        .scaleEffect(isVisible ? \(formatNum(toScale)) : \(formatNum(fromScale)))
        .animation(\(curve), value: isVisible)
        """
    }

    public func reanimatedSnippet() -> String {
        let b = bezier ?? BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, rmse: 0, rSquared: 1.0)
        let timing = String(format: "withTiming(1, { duration: %d, easing: Easing.bezier(%.2f, %.2f, %.2f, %.2f) })", Int(round(durationMs)), b.x1, b.y1, b.x2, b.y2)
        if let stagger, stagger.stepMs > 0 {
            let step = Int(round(stagger.stepMs))
            let cap = Int(round(stagger.maxTotalDelayMs))
            return "const step = Math.min(\(step), \(cap) / Math.max(1, count - 1)); progress.value = withDelay(index * step, \(timing)); // offset \(Int(round(offsetPx)))pt \(direction.rawValue)"
        }
        return "progress.value = \(timing); // offset \(Int(round(offsetPx)))pt \(direction.rawValue)"
    }

    private func cssTransform(dx: Double, dy: Double, scale: Double) -> String {
        var parts: [String] = []
        if abs(dx) > 0.5 || abs(dy) > 0.5 {
            parts.append("translate3d(\(Int(round(dx)))px, \(Int(round(dy)))px, 0)")
        }
        if abs(scale - 1.0) > 0.005 {
            parts.append("scale(\(formatNum(scale)))")
        }
        return parts.isEmpty ? "none" : parts.joined(separator: " ")
    }

    private func formatNum(_ v: Double) -> String {
        abs(v.rounded() - v) < 0.005 ? "\(Int(round(v)))" : String(format: "%.2f", v)
    }

    fileprivate func stored(id: String, replacing old: MotionRecipe? = nil) -> MotionRecipe {
        MotionRecipe(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject,
            role: role,
            kind: kind,
            direction: direction,
            curveName: curveName,
            bezier: bezier,
            spring: spring,
            durationMs: durationMs,
            stagger: stagger,
            offsetPx: offsetPx,
            fromOpacity: fromOpacity,
            toOpacity: toOpacity,
            fromScale: fromScale,
            toScale: toScale,
            blurPx: blurPx,
            clippedMask: clippedMask,
            notes: notes ?? old?.notes,
            source: source ?? old?.source
        )
    }
}

public enum RecipeStoreError: LocalizedError, Equatable {
    case emptyName
    case nameInUse(String)
    case notFound(String)
    case ambiguousName(String, ids: [String])
    case unreadableFile(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Motion recipe name cannot be empty."
        case .nameInUse(let name):
            return "A motion recipe named \"\(name)\" already exists."
        case .notFound(let key):
            return "No saved motion recipe matched \"\(key)\"."
        case .ambiguousName(let name, let ids):
            return "Multiple motion recipes are named \"\(name)\" (\(ids.joined(separator: ", "))). Specify an id."
        case .unreadableFile(let path):
            return "Could not read motion recipes file at \(path). Fix or remove the file before saving."
        }
    }
}

/// Persists reusable motion recipes in `~/.momo/recipes.json`.
/// Starter favorites are seeded once when the file does not exist yet so the user can edit or delete any of them.
public final class RecipeStore: @unchecked Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = MomoPaths.momoDirectory.appendingPathComponent("recipes.json", isDirectory: false)
        }
    }

    public static let defaultStarterRecipes: [MotionRecipe] = [
        MotionRecipe(
            id: "rcp_row_stagger",
            name: "Row Stagger",
            subject: .list,
            role: .entrance,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 360,
            stagger: StaggerSpec(stepMs: 100, maxTotalDelayMs: 600, order: .reading, capStrategy: .compress),
            offsetPx: 24,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: false,
            notes: "Universal reading-order row entrance (scales from 2 to 100+ items within 600ms cap)"
        ),
        MotionRecipe(
            id: "rcp_grid_stagger",
            name: "Grid Cascade",
            subject: .grid,
            role: .entrance,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 320,
            stagger: StaggerSpec(stepMs: 55, maxTotalDelayMs: 420, order: .reading, capStrategy: .compress),
            offsetPx: 16,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 0.96,
            toScale: 1,
            clippedMask: false,
            notes: "Universal tile grid entrance (auto-compresses step for large grids)"
        ),
        MotionRecipe(
            id: "rcp_text_mask",
            name: "Text Mask Reveal",
            subject: .text,
            role: .entrance,
            direction: .up,
            curveName: "Dease",
            bezier: BezierFit(x1: 0.16, y1: 1.0, x2: 0.30, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 420,
            stagger: StaggerSpec(stepMs: 55, maxTotalDelayMs: 380, order: .reading, capStrategy: .compress),
            offsetPx: 18,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: true,
            notes: "Clipped line-by-line upward headline reveal"
        ),
        MotionRecipe(
            id: "rcp_text_blur",
            name: "Text Blur In",
            subject: .text,
            role: .entrance,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 380,
            stagger: StaggerSpec(stepMs: 45, maxTotalDelayMs: 340, order: .reading, capStrategy: .compress),
            offsetPx: 10,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            blurPx: 6,
            clippedMask: false,
            notes: "Soft focus-in word or line stagger"
        ),
        MotionRecipe(
            id: "rcp_slide_entrance",
            name: "Card Slide In",
            subject: .card,
            role: .entrance,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 320,
            offsetPx: 20,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: false,
            notes: "Crisp upward card or panel entrance"
        ),
        MotionRecipe(
            id: "rcp_sheet_rise",
            name: "Sheet Rise",
            subject: .sheet,
            role: .entrance,
            direction: .up,
            curveName: "Dease",
            bezier: BezierFit(x1: 0.16, y1: 1.0, x2: 0.30, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 380,
            offsetPx: 36,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: true,
            notes: "Bottom sheet presentation inside clipped viewport"
        ),
        MotionRecipe(
            id: "rcp_modal_pop",
            name: "Modal Pop",
            subject: .modal,
            role: .entrance,
            direction: .none,
            curveName: "Dease 3",
            bezier: BezierFit(x1: 0.19, y1: 1.0, x2: 0.22, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 280,
            offsetPx: 0,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 0.94,
            toScale: 1.0,
            clippedMask: false,
            notes: "Restrained centered modal scale-in without overshoot"
        ),
        MotionRecipe(
            id: "rcp_toast_drop",
            name: "Toast Drop",
            subject: .toast,
            role: .entrance,
            direction: .down,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 260,
            offsetPx: 14,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 0.96,
            toScale: 1.0,
            clippedMask: false,
            notes: "Compact top notification pill arrival"
        ),
        MotionRecipe(
            id: "rcp_soft_exit",
            name: "Soft Exit",
            subject: .card,
            role: .exit,
            direction: .down,
            curveName: "Fast Out",
            bezier: BezierFit(x1: 0.40, y1: 0.0, x2: 1.0, y2: 1.0, family: "Ease In", rmse: 0, rSquared: 1.0),
            durationMs: 180,
            offsetPx: 12,
            fromOpacity: 1,
            toOpacity: 0,
            fromScale: 1,
            toScale: 0.98,
            clippedMask: false,
            notes: "Quick, quiet dismissal downward"
        ),
        MotionRecipe(
            id: "rcp_tab_slide",
            name: "Tab Indicator Slide",
            subject: .tabs,
            role: .transition,
            direction: .right,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 240,
            offsetPx: 0,
            fromOpacity: 1,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: false,
            notes: "Shared-element segmented indicator glide"
        ),
        MotionRecipe(
            id: "rcp_button_press",
            name: "Button Press",
            subject: .button,
            role: .emphasis,
            direction: .none,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 160,
            offsetPx: 0,
            fromOpacity: 1,
            toOpacity: 0.86,
            fromScale: 1.0,
            toScale: 0.96,
            clippedMask: false,
            notes: "Crisp tactile press detent and release"
        )
    ]

    /// Load recipes, seeding starter favorites on first run inside the file lock if the file does not exist yet.
    public func allRecipes() -> [MotionRecipe] {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            return (try? readRecipes()) ?? Self.defaultStarterRecipes
        }
        return (try? seedIfMissing()) ?? Self.defaultStarterRecipes
    }

    public func readRecipes() throws -> [MotionRecipe] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return Self.defaultStarterRecipes
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            throw RecipeStoreError.unreadableFile(fileURL.path)
        }
        if data.isEmpty { return [] }
        guard let recipes = try? JSONDecoder().decode([MotionRecipe].self, from: data) else {
            throw RecipeStoreError.unreadableFile(fileURL.path)
        }
        return recipes
    }

    public func recipe(id: String) -> MotionRecipe? {
        allRecipes().first { $0.id == id }
    }

    @discardableResult
    public func upsert(_ recipe: MotionRecipe) throws -> (recipe: MotionRecipe, created: Bool) {
        let nameKey = PresetStore.key(recipe.name)
        guard !nameKey.isEmpty else { throw RecipeStoreError.emptyName }

        return try mutate { recipes in
            let byId = recipe.id.isEmpty ? nil : recipes.firstIndex { $0.id == recipe.id }
            let byName = recipes.firstIndex { PresetStore.key($0.name) == nameKey }

            if let byId {
                if recipes.enumerated().contains(where: { $0.offset != byId && PresetStore.key($0.element.name) == nameKey }) {
                    throw RecipeStoreError.nameInUse(recipe.name)
                }
                recipes[byId] = recipe.stored(id: recipe.id, replacing: recipes[byId])
                return (recipes[byId], false)
            }
            if let byName {
                recipes[byName] = recipe.stored(id: recipes[byName].id, replacing: recipes[byName])
                return (recipes[byName], false)
            }
            let id = recipe.id.isEmpty ? Self.newId(for: recipe.name, taken: Set(recipes.map(\.id))) : recipe.id
            let saved = recipe.stored(id: id)
            recipes.insert(saved, at: 0)
            return (saved, true)
        }
    }

    @discardableResult
    public func delete(idOrName: String) throws -> MotionRecipe {
        let nameKey = PresetStore.key(idOrName)
        return try mutate { recipes in
            if let index = recipes.firstIndex(where: { $0.id == idOrName }) {
                return recipes.remove(at: index)
            }
            let matches = recipes.indices.filter { PresetStore.key(recipes[$0].name) == nameKey }
            if matches.count > 1 {
                throw RecipeStoreError.ambiguousName(idOrName, ids: matches.map { recipes[$0].id })
            }
            if let index = matches.first {
                return recipes.remove(at: index)
            }
            throw RecipeStoreError.notFound(idOrName)
        }
    }

    public func delete(id: String) throws {
        try mutate { $0.removeAll { $0.id == id } }
    }

    private static func newId(for name: String, taken: Set<String>) -> String {
        let slug = name.lowercased()
            .split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
            .joined(separator: "_")
        let base = "rcp_" + (slug.isEmpty ? "motion" : slug)
        var id = base
        var n = 2
        while taken.contains(id) {
            id = "\(base)_\(n)"
            n += 1
        }
        return id
    }

    private func seedIfMissing() throws -> [MotionRecipe] {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let lockPath = directory.appendingPathComponent(".\(fileURL.lastPathComponent).lock").path
        let lock = open(lockPath, O_CREAT | O_RDWR, 0o644)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            return try readRecipes()
        }
        let starter = Self.defaultStarterRecipes
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(starter).write(to: fileURL, options: .atomic)
        return starter
    }

    private func mutate<Result>(_ change: (inout [MotionRecipe]) throws -> Result) throws -> Result {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let lockPath = directory.appendingPathComponent(".\(fileURL.lastPathComponent).lock").path
        let lock = open(lockPath, O_CREAT | O_RDWR, 0o644)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }

        var recipes = try readRecipes()
        let result = try change(&recipes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(recipes).write(to: fileURL, options: .atomic)
        return result
    }
}
