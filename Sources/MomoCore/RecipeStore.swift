import Foundation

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

    /// Initial CSS offset vector before settling to 0 (or final offset for `.exit`).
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

/// Reusable, curve-driven motion choreography (stagger, masked text reveal, entrance, exit, sheet, pop).
public struct MotionRecipe: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let kind: MotionRecipeKind
    public let direction: MotionRecipeDirection
    public let curveName: String
    public let bezier: BezierFit?
    public let spring: SpringFit?
    public let durationMs: Double
    public let staggerMs: Double?
    public let itemCount: Int
    public let offsetPx: Double
    public let fromOpacity: Double
    public let toOpacity: Double
    public let fromScale: Double
    public let toScale: Double
    public let blurPx: Double?
    public let clippedMask: Bool
    public let notes: String?
    public let source: String?

    public init(
        id: String,
        name: String,
        kind: MotionRecipeKind,
        direction: MotionRecipeDirection = .up,
        curveName: String = "Dease 2",
        bezier: BezierFit? = BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
        spring: SpringFit? = nil,
        durationMs: Double = 360,
        staggerMs: Double? = nil,
        itemCount: Int = 1,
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
        self.id = id
        self.name = name
        self.kind = kind
        self.direction = direction
        self.curveName = curveName
        self.bezier = bezier
        self.spring = spring
        self.durationMs = max(40, min(6000, durationMs))
        self.staggerMs = staggerMs.map { max(0, min(2000, $0)) }
        self.itemCount = max(1, min(12, itemCount))
        self.offsetPx = max(0, min(400, offsetPx))
        self.fromOpacity = max(0, min(1, fromOpacity))
        self.toOpacity = max(0, min(1, toOpacity))
        self.fromScale = max(0.2, min(2.0, fromScale))
        self.toScale = max(0.2, min(2.0, toScale))
        self.blurPx = blurPx.flatMap { $0 > 0.05 ? min(40, $0) : nil }
        self.clippedMask = clippedMask
        self.notes = notes
        self.source = source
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

    /// Total duration of one full playback cycle in milliseconds (including staggered children).
    public var totalCycleMs: Double {
        let count = max(1, previewItemCount)
        let step = staggerMs ?? 0
        return durationMs + Double(count - 1) * step
    }

    public var previewItemCount: Int {
        switch kind {
        case .stagger: return max(3, min(5, itemCount > 1 ? itemCount : 4))
        case .textReveal: return max(2, min(4, itemCount > 1 ? itemCount : 3))
        case .entrance, .exit, .sheet, .pop: return 1
        }
    }

    /// Concise parameter summary without middle dots.
    public var parameterSummary: String {
        var parts: [String] = []
        parts.append("\(Int(round(durationMs)))ms")
        if let step = staggerMs, step > 0 {
            parts.append("+\(Int(round(step)))ms step")
        }
        if offsetPx > 0.5, direction != .none {
            let axis = (direction == .up || direction == .down) ? "Y" : "X"
            let signed = Int(round(offsetPx))
            if kind == .exit {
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
        "\(name) (\(kind.shortLabel.lowercased()) / \(parameterSummary))"
    }

    public var timingBadge: String {
        let dur = "\(Int(round(durationMs))) ms"
        if let step = staggerMs, step > 0 {
            return "\(dur) / +\(Int(round(step)))"
        }
        return dur
    }

    /// Compact structured JSON for coding agents.
    public func compactAgentJSON() -> String {
        var obj: [String: Any] = [
            "id": id,
            "name": name,
            "kind": kind.rawValue,
            "direction": direction.rawValue,
            "durationMs": Int(round(durationMs)),
            "offsetPx": Int(round(offsetPx)),
            "opacity": [fromOpacity, toOpacity],
            "scale": [fromScale, toScale],
            "clippedMask": clippedMask,
            "curveName": curveName
        ]
        if let staggerMs, staggerMs > 0 { obj["staggerMs"] = Int(round(staggerMs)) }
        if itemCount > 1 { obj["itemCount"] = itemCount }
        if let blurPx, blurPx > 0 { obj["blurPx"] = round(blurPx * 10) / 10 }
        if let b = bezier {
            obj["bezier"] = ["x1": b.x1, "y1": b.y1, "x2": b.x2, "y2": b.y2, "css": b.css]
        }
        if let s = spring {
            obj["spring"] = ["mass": s.mass, "stiffness": s.stiffness, "damping": s.damping]
        }
        if let notes, !notes.isEmpty { obj["notes"] = notes }
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return promptReference
    }

    public func cssSnippet() -> String {
        let ease = bezier?.css ?? "cubic-bezier(0.22, 1.00, 0.36, 1.00)"
        let dur = Int(round(durationMs))
        let vec = direction.offsetVector(distance: offsetPx)
        let fromTransform = cssTransform(dx: kind == .exit ? 0 : vec.dx, dy: kind == .exit ? 0 : vec.dy, scale: fromScale)
        let toTransform = cssTransform(dx: kind == .exit ? vec.dx : 0, dy: kind == .exit ? vec.dy : 0, scale: toScale)
        let blurFrom = (blurPx ?? 0) > 0 ? " filter: blur(\(Int(round(blurPx!)))px);" : ""
        let blurTo = (blurPx ?? 0) > 0 ? " filter: blur(0px);" : ""
        let slug = id.replacingOccurrences(of: "_", with: "-")
        let delayLine = (staggerMs ?? 0) > 0
            ? "\n  animation-delay: calc(var(--index, 0) * \(Int(round(staggerMs!)))ms);"
            : ""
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
        let dx0 = kind == .exit ? 0 : vec.dx
        let dy0 = kind == .exit ? 0 : vec.dy
        let dx1 = kind == .exit ? vec.dx : 0
        let dy1 = kind == .exit ? vec.dy : 0
        let easeStr: String
        if let b = bezier {
            easeStr = String(format: "[%.2f, %.2f, %.2f, %.2f]", b.x1, b.y1, b.x2, b.y2)
        } else {
            easeStr = "[0.22, 1.00, 0.36, 1.00]"
        }
        let delayStr = (staggerMs ?? 0) > 0 ? String(format: ", delay: index * %.3f", staggerMs! / 1000.0) : ""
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
        let delayPart = (staggerMs ?? 0) > 0 ? String(format: ".delay(Double(index) * %.3f)", staggerMs! / 1000.0) : ""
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
        if let step = staggerMs, step > 0 {
            return "progress.value = withDelay(index * \(Int(round(step))), \(timing)); // offset \(Int(round(offsetPx)))pt \(direction.rawValue)"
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
            kind: kind,
            direction: direction,
            curveName: curveName,
            bezier: bezier,
            spring: spring,
            durationMs: durationMs,
            staggerMs: staggerMs,
            itemCount: itemCount,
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
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.fileURL = home.appendingPathComponent(".momo/recipes.json", isDirectory: false)
        }
    }

    public static let defaultStarterRecipes: [MotionRecipe] = [
        MotionRecipe(
            id: "rcp_row_stagger",
            name: "Row Stagger",
            kind: .stagger,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 360,
            staggerMs: 100,
            itemCount: 4,
            offsetPx: 24,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: false,
            notes: "Reading-order row slide-in (24pt up, 100ms step, scale 1, preserve layout)"
        ),
        MotionRecipe(
            id: "rcp_text_mask",
            name: "Text Mask Reveal",
            kind: .textReveal,
            direction: .up,
            curveName: "Dease",
            bezier: BezierFit(x1: 0.16, y1: 1.0, x2: 0.30, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 420,
            staggerMs: 55,
            itemCount: 3,
            offsetPx: 18,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: true,
            notes: "Masked line-by-line upward reveal"
        ),
        MotionRecipe(
            id: "rcp_text_blur",
            name: "Text Blur In",
            kind: .textReveal,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 380,
            staggerMs: 45,
            itemCount: 3,
            offsetPx: 10,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            blurPx: 6,
            clippedMask: false,
            notes: "Soft focus-in word/line stagger"
        ),
        MotionRecipe(
            id: "rcp_slide_entrance",
            name: "Slide-In Entrance",
            kind: .entrance,
            direction: .up,
            curveName: "Dease 2",
            bezier: BezierFit(x1: 0.22, y1: 1.0, x2: 0.36, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 320,
            staggerMs: nil,
            itemCount: 1,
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
            kind: .sheet,
            direction: .up,
            curveName: "Dease",
            bezier: BezierFit(x1: 0.16, y1: 1.0, x2: 0.30, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 380,
            staggerMs: nil,
            itemCount: 1,
            offsetPx: 36,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 1,
            toScale: 1,
            clippedMask: true,
            notes: "Bottom sheet slide-up presentation"
        ),
        MotionRecipe(
            id: "rcp_soft_exit",
            name: "Soft Exit",
            kind: .exit,
            direction: .down,
            curveName: "Fast Out",
            bezier: BezierFit(x1: 0.40, y1: 0.0, x2: 1.0, y2: 1.0, family: "Ease In", rmse: 0, rSquared: 1.0),
            durationMs: 180,
            staggerMs: nil,
            itemCount: 1,
            offsetPx: 12,
            fromOpacity: 1,
            toOpacity: 0,
            fromScale: 1,
            toScale: 0.98,
            clippedMask: false,
            notes: "Quick, quiet dismissal downward"
        ),
        MotionRecipe(
            id: "rcp_card_pop",
            name: "Card Pop",
            kind: .pop,
            direction: .none,
            curveName: "Dease 3",
            bezier: BezierFit(x1: 0.19, y1: 1.0, x2: 0.22, y2: 1.0, family: "Dease", rmse: 0, rSquared: 1.0),
            durationMs: 280,
            staggerMs: nil,
            itemCount: 1,
            offsetPx: 0,
            fromOpacity: 0,
            toOpacity: 1,
            fromScale: 0.94,
            toScale: 1.0,
            clippedMask: false,
            notes: "Restrained scale-in pop without bounce"
        )
    ]

    /// Load recipes, seeding starter favorites on first run if the file does not exist yet.
    public func allRecipes() -> [MotionRecipe] {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? writeRecipes(Self.defaultStarterRecipes)
            return Self.defaultStarterRecipes
        }
        return (try? readRecipes()) ?? Self.defaultStarterRecipes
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

    private func writeRecipes(_ recipes: [MotionRecipe]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(recipes).write(to: fileURL, options: .atomic)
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
