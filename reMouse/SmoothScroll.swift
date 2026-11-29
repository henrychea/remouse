import Foundation
import CoreGraphics

final class SmoothScroll {
    static let shared = SmoothScroll()
    static let userData: Int64 = 0x524D_5343
    static let bypassModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
    private static let modifierMask: CGEventFlags = [.maskShift, .maskCommand, .maskControl, .maskAlternate]
    private static let zoomSource = CGEventSource(stateID: .privateState)
    private static let gestureType = CGEventType(rawValue: 29)!
    private static let gestureHIDTypeField = CGEventField(rawValue: 110)!
    private static let gestureMagnificationField = CGEventField(rawValue: 113)!
    private static let gesturePhaseField = CGEventField(rawValue: 132)!
    private static let gestureBeginSubtype: Int64 = 61
    private static let gestureEndSubtype: Int64 = 62
    private static let gestureZoomSubtype: Int64 = 8
    private static let gesturePhaseBegan: Int64 = 1
    private static let gesturePhaseChanged: Int64 = 2
    private static let gesturePhaseEnded: Int64 = 4

    private let source = CGEventSource(stateID: .hidSystemState)
    private var timer: Timer?
    private var remaining = ScrollPixels(axis1: 0, axis2: 0)
    private var flags: CGEventFlags = []
    private var zoomTimer: Timer?
    private var zoomTotal = 0.0
    private var zoomApplied = 0.0
    private var zoomStart: CFTimeInterval = 0
    private var zoomLocation: CGPoint = .zero
    private var zoomActive = false

    private init() {}

    func add(_ pixels: ScrollPixels, flags: CGEventFlags) {
        if flags.intersection(Self.modifierMask) != self.flags.intersection(Self.modifierMask) {
            remaining = ScrollPixels(axis1: 0, axis2: 0)
        }
        remaining.axis1 += pixels.axis1
        remaining.axis2 += pixels.axis2
        self.flags = flags
        guard timer == nil else { return }

        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        remaining = ScrollPixels(axis1: 0, axis2: 0)
        flags = []
    }

    private func tick() {
        if !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: Self.bypassModifiers) {
            stop()
            return
        }
        let step1 = Int32(easeStep(remaining.axis1).rounded())
        let step2 = Int32(easeStep(remaining.axis2).rounded())
        guard step1 != 0 || step2 != 0 else {
            stop()
            return
        }

        remaining.axis1 -= Double(step1)
        remaining.axis2 -= Double(step2)
        post(step1, step2)
    }

    private func post(_ wheel1: Int32, _ wheel2: Int32) {
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: wheel1,
            wheel2: wheel2,
            wheel3: 0
        ) else { return }

        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: Self.userData)
        event.post(tap: .cgSessionEventTap)
    }

    func addZoom(_ magnification: Double, at location: CGPoint) {
        guard magnification != 0 else { return }
        zoomLocation = location
        let remaining = zoomTotal - zoomApplied
        zoomTotal = zoomTarget(remaining: remaining, delta: magnification)
        zoomApplied = 0
        zoomStart = CFAbsoluteTimeGetCurrent()
        if !zoomActive {
            zoomActive = true
            Self.postGesture(
                subtype: Self.gestureBeginSubtype, phase: nil,
                magnification: 0, at: location
            )
            Self.postGesture(
                subtype: Self.gestureZoomSubtype, phase: Self.gesturePhaseBegan,
                magnification: 0, at: location
            )
        }
        guard zoomTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.tickZoom()
        }
        RunLoop.main.add(timer, forMode: .common)
        zoomTimer = timer
    }

    func endZoom() {
        zoomTimer?.invalidate()
        zoomTimer = nil
        if zoomActive {
            zoomActive = false
            Self.postGesture(
                subtype: Self.gestureZoomSubtype, phase: Self.gesturePhaseEnded,
                magnification: 0, at: zoomLocation
            )
            Self.postGesture(
                subtype: Self.gestureEndSubtype, phase: nil,
                magnification: 0, at: zoomLocation
            )
        }
        zoomTotal = 0
        zoomApplied = 0
    }

    private func tickZoom() {
        let progress = (CFAbsoluteTimeGetCurrent() - zoomStart) / zoomEaseDuration
        let eased = cubicEaseOut(progress)
        let target = zoomTotal * eased
        let delta = target - zoomApplied
        zoomApplied = target
        if abs(delta) > 1e-6 {
            Self.postGesture(
                subtype: Self.gestureZoomSubtype, phase: Self.gesturePhaseChanged,
                magnification: delta, at: zoomLocation
            )
        }
        if progress >= 1.0 {
            endZoom()
        }
    }

    private static func postGesture(subtype: Int64, phase: Int64?, magnification: Double, at location: CGPoint) {
        guard let event = CGEvent(source: zoomSource) else { return }
        event.type = gestureType
        event.location = location
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: userData)
        event.setIntegerValueField(gestureHIDTypeField, value: subtype)
        event.setDoubleValueField(gestureMagnificationField, value: magnification)
        if let phase = phase {
            event.setIntegerValueField(gesturePhaseField, value: phase)
        }
        event.post(tap: .cgSessionEventTap)
    }
}
