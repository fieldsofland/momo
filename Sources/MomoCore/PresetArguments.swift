import Foundation

/// Validates loosely typed `add_preset` arguments and turns them into a `MotionPreset`.
/// Anything ambiguous is rejected with a message the calling agent can act on, never guessed.
struct PresetArguments {
    struct Invalid: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private let args: [String: Any]

    init(_ args: [String: Any]) {
        self.args = args.filter { !($0.value is NSNull) }
    }

    func makePreset() throws -> MotionPreset {
        let name = try string("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { throw Invalid("Missing required argument: name") }

        let hasEasing = has("cubicBezier", "bezier", "x1", "y1", "x2", "y2")
        let hasSpring = has("stiffness", "damping", "mass", "initialVelocity", "response", "dampingFraction", "bounce")
        let isSpring: Bool
        switch try string("kind")?.lowercased() {
        case "spring": isSpring = true
        case "easing", "bezier": isSpring = false
        case .some(let other): throw Invalid("Unknown kind \"\(other)\". Use \"easing\" or \"spring\"")
        case nil:
            guard hasEasing || hasSpring else {
                throw Invalid("Provide cubicBezier for an easing, or stiffness + damping, response + dampingFraction, or duration + bounce for a spring")
            }
            isSpring = hasSpring
        }
        if isSpring ? hasEasing : hasSpring {
            throw Invalid("Pass either easing parameters or spring parameters, not both")
        }

        let durationMs = try number("durationMs")
        if let ms = durationMs, !(1.0...60_000.0).contains(ms) {
            throw Invalid("durationMs must be between 1 and 60000")
        }
        let id = try string("id") ?? ""
        let source = try string("source")
        let notes = try string("notes")

        if isSpring {
            return .spring(id: id, name: name, physics: try springPhysics(), durationMs: durationMs, source: source, notes: notes)
        }
        let seconds = try self.seconds("duration")
        return .easing(
            id: id,
            name: name,
            points: try controlPoints(),
            durationMs: durationMs ?? seconds.map { $0 * 1000.0 },
            source: source,
            notes: notes
        )
    }

    private func controlPoints() throws -> BezierControlPoints {
        let forms = [has("cubicBezier"), has("bezier"), has("x1", "y1", "x2", "y2")].filter { $0 }.count
        guard forms == 1 else {
            throw Invalid("Provide exactly one of cubicBezier, bezier, or x1 + y1 + x2 + y2")
        }

        let points: BezierControlPoints?
        if let text = try string("cubicBezier") {
            points = BezierControlPoints.parse(text)
        } else if let raw = args["bezier"] {
            let values = (raw as? [Any])?.compactMap { Self.double($0) } ?? []
            points = values.count == 4 && (raw as? [Any])?.count == 4
                ? BezierControlPoints(x1: values[0], y1: values[1], x2: values[2], y2: values[3])
                : nil
        } else {
            guard let x1 = try number("x1"), let y1 = try number("y1"),
                  let x2 = try number("x2"), let y2 = try number("y2") else {
                throw Invalid("x1, y1, x2, and y2 are all required")
            }
            points = BezierControlPoints(x1: x1, y1: y1, x2: x2, y2: y2)
        }
        guard let points, points.isValid else {
            throw Invalid("Not a valid cubic-bezier. Expected four numbers with x1 and x2 between 0 and 1, and y1 and y2 between -5 and 5")
        }
        return points
    }

    private func springPhysics() throws -> SpringPhysics {
        let usesPhysics = has("stiffness", "damping")
        let usesResponse = has("response", "dampingFraction")
        let usesBounce = has("bounce") || (!usesPhysics && !usesResponse && has("duration"))
        guard [usesPhysics, usesResponse, usesBounce].filter({ $0 }).count == 1 else {
            throw Invalid("Provide exactly one spring form: stiffness + damping, response + dampingFraction, or duration + bounce")
        }
        if !usesBounce && has("duration") {
            throw Invalid("duration only combines with bounce. Use durationMs to set the playback duration")
        }

        let mass = try number("mass") ?? 1.0
        let velocity = try number("initialVelocity") ?? 0.0
        guard mass > 0 else { throw Invalid("mass must be greater than 0") }

        let physics: SpringPhysics
        if usesPhysics {
            guard let stiffness = try number("stiffness"), let damping = try number("damping") else {
                throw Invalid("stiffness and damping are both required")
            }
            physics = SpringPhysics(mass: mass, stiffness: stiffness, damping: damping, initialVelocity: velocity)
        } else if usesResponse {
            guard let response = try seconds("response"), let fraction = try number("dampingFraction") else {
                throw Invalid("response and dampingFraction are both required")
            }
            physics = SpringPhysics(response: response, dampingFraction: fraction, mass: mass, initialVelocity: velocity)
        } else {
            guard let duration = try seconds("duration") else {
                throw Invalid("duration (seconds) is required with bounce")
            }
            let bounce = try number("bounce") ?? 0.0
            guard bounce > -1 && bounce < 1 else { throw Invalid("bounce must be between -1 and 1") }
            physics = SpringPhysics(duration: duration, bounce: bounce, mass: mass, initialVelocity: velocity)
        }

        guard physics.isValid else {
            throw Invalid("Spring is out of range. Expected stiffness 1 to 20000, damping 0.1 to 2000, mass 0.05 to 100")
        }
        return physics
    }

    // MARK: - Typed Access

    private func has(_ keys: String...) -> Bool {
        keys.contains { args[$0] != nil }
    }

    private func string(_ key: String) throws -> String? {
        guard let value = args[key] else { return nil }
        guard let text = value as? String else { throw Invalid("\(key) must be a string") }
        return text
    }

    private func number(_ key: String) throws -> Double? {
        guard let value = args[key] else { return nil }
        guard let number = Self.double(value) else { throw Invalid("\(key) must be a number") }
        return number
    }

    /// A seconds value. Rejects numbers that are almost certainly milliseconds.
    private func seconds(_ key: String) throws -> Double? {
        guard let value = try number(key) else { return nil }
        guard value > 0 && value <= 20 else {
            throw Invalid("\(key) is in seconds and must be between 0 and 20. Use durationMs for milliseconds")
        }
        return value
    }

    private static func double(_ value: Any) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return nil
        }
        let number = (value as? String).map { Double($0.trimmingCharacters(in: .whitespaces)) } ?? (value as? Double)
        return number.flatMap { $0.isFinite ? $0 : nil }
    }
}
