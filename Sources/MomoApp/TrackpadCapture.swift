import Foundation
import IOKit
import CMultitouch
import MomoCore

/// Hardware-backed MacBook multitouch capture with sub-millisecond timing.
public final class TrackpadCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var _onFrame: (@Sendable (TrackpadFrame) -> Void)?
    public var onFrame: (@Sendable (TrackpadFrame) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onFrame
        }
        set {
            lock.lock()
            _onFrame = newValue
            lock.unlock()
        }
    }

    private var isRunning = false
    private var isHardwareActive = false
    private var padAspectRatio: Double?

    /// Read once per session. The capture bridge merges devices, so avoid
    /// attributing another pad's geometry when their proportions disagree.
    static func sensorAspectRatio() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var ratio: Double?
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { return ratio }
            defer { IOObjectRelease(device) }
            func dimension(_ key: String) -> Double? {
                let value = IORegistryEntryCreateCFProperty(device, key as CFString, nil, 0)?.takeRetainedValue()
                return (value as? NSNumber)?.doubleValue
            }
            guard let w = dimension("Sensor Surface Width"), let h = dimension("Sensor Surface Height"),
                  h > 0, (0.25...4).contains(w / h) else { continue }
            if let ratio, abs(ratio - w / h) > 0.01 { return nil }
            ratio = w / h
        }
    }

    public init() {}

    public var isHardwareAvailable: Bool {
        mp_mt_is_available()
    }

    public func start() -> Bool {
        lock.lock()
        if isRunning {
            let active = isHardwareActive
            lock.unlock()
            return active
        }
        padAspectRatio = Self.sensorAspectRatio()
        isRunning = true
        lock.unlock()

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let ok = mp_mt_start({ touchesPtr, count, timestamp, _, ctx in
            guard let ctx else { return }
            let capture = Unmanaged<TrackpadCapture>.fromOpaque(ctx).takeUnretainedValue()
            capture.handleHardwareFrame(touchesPtr: touchesPtr, count: Int(count), timestampSec: timestamp)
        }, selfPtr)

        lock.lock()
        if !isRunning {
            lock.unlock()
            if ok { mp_mt_stop() }
            return false
        }
        isRunning = ok
        isHardwareActive = ok
        lock.unlock()
        return ok
    }

    public func stop() {
        lock.lock()
        let wasRunning = isRunning
        isRunning = false
        isHardwareActive = false
        lock.unlock()

        if wasRunning {
            mp_mt_stop()
        }
    }

    private func handleHardwareFrame(touchesPtr: UnsafePointer<MPMTTouch>?, count: Int, timestampSec: Double) {
        let tMs = timestampSec * 1000.0
        var activeTouches: [TouchSample] = []

        if let ptr = touchesPtr, count > 0 {
            activeTouches.reserveCapacity(count)
            for i in 0..<count {
                let mt = ptr[i]
                // States: 4 = makeTouch, 5 = touching, 6 = breakTouch
                if mt.state >= 4 && mt.state <= 6 {
                    let rawX = Double(mt.normalizedVector.position.x)
                    let rawY = Double(mt.normalizedVector.position.y)
                    let x = max(0.0, min(1.0, rawX.isFinite ? rawX : 0.0))
                    // Flip Y so 0 = top of trackpad, 1 = bottom (matches screen & UI canvas)
                    let y = max(0.0, min(1.0, 1.0 - (rawY.isFinite ? rawY : 0.0)))
                    let rawVx = Double(mt.normalizedVector.velocity.x)
                    let rawVy = -Double(mt.normalizedVector.velocity.y)
                    let rawSize = Double(mt.zTotal)
                    let sample = TouchSample(
                        id: Int(mt.identifier),
                        tMs: tMs,
                        x: x,
                        y: y,
                        vx: rawVx.isFinite ? rawVx : 0.0,
                        vy: rawVy.isFinite ? rawVy : 0.0,
                        size: rawSize.isFinite ? rawSize : 0.0,
                        state: Int(mt.state)
                    )
                    activeTouches.append(sample)
                }
            }
        }

        lock.lock()
        let frame = TrackpadFrame(tMs: tMs, touches: activeTouches, padAspectRatio: padAspectRatio)
        let cb = _onFrame
        lock.unlock()
        cb?(frame)
    }

    /// Inject a pointer/synthetic touch sample (used for mouse-drag fallback inside the mini-pad).
    public func injectSyntheticFrame(touches: [TouchSample]) {
        let tMs = ProcessInfo.processInfo.systemUptime * 1000.0
        let stamped = touches.map { t in
            TouchSample(
                id: t.id,
                tMs: tMs,
                x: max(0.0, min(1.0, t.x.isFinite ? t.x : 0.0)),
                y: max(0.0, min(1.0, t.y.isFinite ? t.y : 0.0)),
                vx: t.vx.isFinite ? t.vx : 0.0,
                vy: t.vy.isFinite ? t.vy : 0.0,
                size: t.size.isFinite ? t.size : 0.0,
                state: t.state
            )
        }
        let frame = TrackpadFrame(tMs: tMs, touches: stamped)
        lock.lock()
        let cb = _onFrame
        lock.unlock()
        cb?(frame)
    }

    deinit {
        stop()
    }
}
