import Foundation
import MomoCore
import SwiftUI
import AppKit

/// Authentic anodized MacBook aluminum & glass finishes matching Apple hardware.
public enum MacBookFinish: String, Codable, CaseIterable, Sendable, Identifiable {
    case dynamicBlack = "dynamic_black"
    case spaceGray = "space_gray"
    case spaceBlack = "space_black"
    case midnight = "midnight"
    case starlight = "starlight"
    case silver = "silver"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .dynamicBlack: return "Dynamic Black"
        case .spaceGray: return "Space Gray"
        case .spaceBlack: return "Space Black"
        case .midnight: return "Midnight"
        case .starlight: return "Starlight"
        case .silver: return "Silver"
        }
    }

    public var isLightFinish: Bool {
        self == .silver || self == .starlight
    }

    /// True flat-black OLED / Apple Dynamic Island finish (no aluminum gradient, noise, or 3D bevels).
    public var isFlatOLED: Bool {
        self == .dynamicBlack
    }

    /// Swatch dot color in top bezel
    public var swatchColor: Color {
        switch self {
        case .dynamicBlack: return Color.black
        case .spaceGray: return Color(red: 0.43, green: 0.45, blue: 0.48)
        case .spaceBlack: return Color(red: 0.16, green: 0.17, blue: 0.18)
        case .midnight: return Color(red: 0.16, green: 0.21, blue: 0.29)
        case .starlight: return Color(red: 0.84, green: 0.81, blue: 0.75)
        case .silver: return Color(red: 0.85, green: 0.86, blue: 0.88)
        }
    }

    /// Outer chamfered anodized aluminum deck gradient
    public var chassisGradient: [Color] {
        switch self {
        case .dynamicBlack:
            return [Color.black, Color.black]
        case .spaceGray:
            return [Color(red: 0.30, green: 0.315, blue: 0.335), Color(red: 0.22, green: 0.23, blue: 0.25)]
        case .spaceBlack:
            return [Color(red: 0.145, green: 0.15, blue: 0.16), Color(red: 0.095, green: 0.10, blue: 0.11)]
        case .midnight:
            return [Color(red: 0.14, green: 0.17, blue: 0.23), Color(red: 0.095, green: 0.12, blue: 0.165)]
        case .starlight:
            return [Color(red: 0.84, green: 0.815, blue: 0.775), Color(red: 0.75, green: 0.72, blue: 0.68)]
        case .silver:
            return [Color(red: 0.86, green: 0.87, blue: 0.885), Color(red: 0.76, green: 0.775, blue: 0.795)]
        }
    }

    /// Recessed matte etched glass trackpad surface gradient
    public var trackpadGradient: [Color] {
        switch self {
        case .dynamicBlack:
            return [Color.black, Color.black]
        case .spaceGray:
            return [Color(red: 0.225, green: 0.235, blue: 0.255), Color(red: 0.195, green: 0.205, blue: 0.22)]
        case .spaceBlack:
            return [Color(red: 0.105, green: 0.11, blue: 0.118), Color(red: 0.082, green: 0.086, blue: 0.094)]
        case .midnight:
            return [Color(red: 0.105, green: 0.13, blue: 0.18), Color(red: 0.08, green: 0.10, blue: 0.14)]
        case .starlight:
            return [Color(red: 0.78, green: 0.755, blue: 0.715), Color(red: 0.725, green: 0.70, blue: 0.66)]
        case .silver:
            return [Color(red: 0.80, green: 0.81, blue: 0.83), Color(red: 0.745, green: 0.755, blue: 0.775)]
        }
    }

    /// Preview stage recessed well background
    public var stageWellColor: Color {
        if isFlatOLED {
            return Color.black
        }
        return isLightFinish
            ? Color(red: 0.13, green: 0.14, blue: 0.16).opacity(0.92)
            : Color(red: 0.055, green: 0.06, blue: 0.07).opacity(0.88)
    }

    public var primaryInk: Color {
        if isFlatOLED { return Color.white.opacity(0.95) }
        return isLightFinish ? Color(red: 0.12, green: 0.13, blue: 0.15) : Color.white.opacity(0.92)
    }

    public var secondaryInk: Color {
        if isFlatOLED { return Color.white.opacity(0.52) }
        return isLightFinish ? Color(red: 0.24, green: 0.25, blue: 0.28).opacity(0.75) : Color.white.opacity(0.55)
    }

    public var subtleFill: Color {
        if isFlatOLED { return Color.white.opacity(0.065) }
        return isLightFinish ? Color.black.opacity(0.08) : Color.white.opacity(0.08)
    }

    public var subtleBorder: Color {
        if isFlatOLED { return Color.white.opacity(0.11) }
        return isLightFinish ? Color.black.opacity(0.14) : Color.white.opacity(0.13)
    }

    public var specularTopHighlight: Color {
        if isFlatOLED { return Color.white.opacity(0.12) }
        return isLightFinish ? Color.white.opacity(0.65) : Color.white.opacity(0.16)
    }

    public var padGridLine: Color {
        if isFlatOLED { return Color.white.opacity(0.05) }
        return isLightFinish ? Color.black.opacity(0.07) : Color.white.opacity(0.055)
    }

    public var accentColor: Color {
        switch self {
        case .dynamicBlack:
            return Color.white.opacity(0.96) // Pure crisp Dynamic Island white
        case .midnight:
            return Color(red: 0.75, green: 0.92, blue: 1.00) // Cool pearl-ice
        case .silver, .starlight:
            return Color(red: 0.58, green: 0.39, blue: 0.20) // Deep warm bronze on pale glass
        case .spaceBlack, .spaceGray:
            return Color(red: 1.00, green: 0.83, blue: 0.60) // Warm honey amber
        }
    }

    // MARK: - Finish-Adaptive Digital Touch Luminous Ink Tokens

    /// Incandescent contact core right under the finger tip
    public var inkCore: Color {
        switch self {
        case .dynamicBlack: return Color.white
        case .midnight: return Color(red: 0.97, green: 0.99, blue: 1.00)
        case .silver, .starlight: return Color(red: 1.00, green: 0.995, blue: 0.96)
        case .spaceBlack, .spaceGray: return Color(red: 1.00, green: 0.97, blue: 0.92)
        }
    }

    /// Inner luminous halo around the contact core
    public var inkInnerLight: Color {
        switch self {
        case .dynamicBlack: return Color.white.opacity(0.88)
        case .midnight: return Color(red: 0.75, green: 0.92, blue: 1.00)
        case .silver, .starlight: return Color(red: 1.00, green: 0.91, blue: 0.71)
        case .spaceBlack, .spaceGray: return Color(red: 1.00, green: 0.83, blue: 0.60)
        }
    }

    /// Cooling trail RGB components (hot -> old)
    public var inkHotRGB: (Double, Double, Double) {
        switch self {
        case .dynamicBlack: return (1.00, 1.00, 1.00)
        case .midnight: return (0.97, 0.99, 1.00)
        case .silver, .starlight: return (1.00, 0.98, 0.91)
        case .spaceBlack, .spaceGray: return (1.00, 0.955, 0.88)
        }
    }

    public var inkCoolRGB: (Double, Double, Double) {
        switch self {
        case .dynamicBlack: return (0.62, 0.64, 0.68)
        case .midnight: return (0.51, 0.73, 0.89)
        case .silver, .starlight: return (0.58, 0.39, 0.20)
        case .spaceBlack, .spaceGray: return (0.94, 0.58, 0.40)
        }
    }

    /// Settled post-reveal hairline vector stroke
    public var settledCurveInk: Color {
        switch self {
        case .dynamicBlack: return Color.white.opacity(0.92)
        case .midnight: return Color(red: 0.88, green: 0.91, blue: 0.95)
        case .silver, .starlight: return Color(red: 0.20, green: 0.195, blue: 0.22)
        case .spaceBlack, .spaceGray: return Color(red: 0.925, green: 0.915, blue: 0.89)
        }
    }

    // MARK: - FactMachine-Inspired Tactile Keycap & Capsule Lighting Tokens

    public var keycapFaceTop: Color {
        switch self {
        case .dynamicBlack: return Color.white.opacity(0.11)
        case .midnight: return Color(red: 0.80, green: 0.89, blue: 1.00).opacity(0.15)
        case .silver, .starlight: return Color.white.opacity(0.54)
        case .spaceBlack, .spaceGray: return Color.white.opacity(0.135)
        }
    }

    public var keycapFaceBottom: Color {
        switch self {
        case .dynamicBlack: return Color.white.opacity(0.11)
        case .midnight: return Color(red: 0.65, green: 0.78, blue: 0.94).opacity(0.085)
        case .silver, .starlight: return Color.white.opacity(0.28)
        case .spaceBlack, .spaceGray: return Color.white.opacity(0.085)
        }
    }

    public var keycapHairline: Color {
        if isFlatOLED { return Color.white.opacity(0.13) }
        return isLightFinish ? Color.black.opacity(0.20) : Color.black.opacity(0.46)
    }

    public var keycapInnerTop: Color {
        switch self {
        case .dynamicBlack: return Color.clear
        case .midnight: return Color(red: 0.86, green: 0.95, blue: 1.00).opacity(0.26)
        case .silver, .starlight: return Color.white.opacity(0.84)
        case .spaceBlack, .spaceGray: return Color.white.opacity(0.22)
        }
    }

    public var keycapInnerBottom: Color {
        if isFlatOLED { return Color.clear }
        return isLightFinish ? Color.black.opacity(0.08) : Color.black.opacity(0.22)
    }

    public var keycapDropShadow: Color {
        if isFlatOLED { return Color.clear }
        return isLightFinish ? Color.black.opacity(0.14) : Color.black.opacity(0.32)
    }

    public var recessedCapsuleFill: Color {
        if isFlatOLED { return Color.white.opacity(0.06) }
        return isLightFinish ? Color.black.opacity(0.085) : Color.black.opacity(0.34)
    }

    public var checkInk: Color {
        switch self {
        case .dynamicBlack: return Color.white
        case .midnight: return Color(red: 0.95, green: 0.98, blue: 1.00)
        case .silver, .starlight: return Color(red: 0.43, green: 0.29, blue: 0.14)
        case .spaceBlack, .spaceGray: return Color(red: 1.00, green: 0.97, blue: 0.92)
        }
    }

    public var rowHoverFill: Color {
        if isFlatOLED { return Color.white.opacity(0.08) }
        return isLightFinish ? Color.black.opacity(0.065) : Color.white.opacity(0.085)
    }

    /// Auto-detect sensible default finish for this Mac, falling back to Space Gray / Space Black.
    public static func detectDefault() -> MacBookFinish {
        if let saved = loadSaved() {
            return saved
        }
        // Check macOS model identifier via sysctl hw.model
        var size: size_t = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        if size > 0 {
            var buf = [CChar](repeating: 0, count: size)
            sysctlbyname("hw.model", &buf, &size, nil, 0)
            let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let model = String(decoding: bytes, as: UTF8.self)
            // M3/M4 Pro & Max MacBook Pros (Mac15,x / Mac16,x) shipped with Space Black; M1/M2 (MacBookPro18,x / Mac14,x) with Space Gray & Silver
            if model.hasPrefix("Mac15,") || model.hasPrefix("Mac16,") {
                return .spaceBlack
            }
            if model.hasPrefix("MacBookPro18,") || model.hasPrefix("Mac14,") {
                return .spaceGray
            }
        }
        return .spaceGray
    }

    public static func loadSaved() -> MacBookFinish? {
        MomoConfig.string(for: "finish").flatMap(Self.init(rawValue:))
    }

    public func save() {
        try? MomoConfig.update(["finish": rawValue])
    }
}

/// Generates a single cached fine anodized-aluminum noise texture tile at startup (zero per-frame CPU cost).
public enum MetallicNoiseTexture {
    public static let tileImage: NSImage = {
        let size = 128
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<(size * size) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8((seed >> 56) & 0xFF)
            let base = i * 4
            pixels[base] = v
            pixels[base + 1] = v
            pixels[base + 2] = v
            pixels[base + 3] = 255
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let cg = CGImage(
            width: size,
            height: size,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
        return NSImage(cgImage: cg, size: NSSize(width: size, height: size))
    }()
}
