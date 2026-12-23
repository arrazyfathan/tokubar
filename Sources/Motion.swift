import AppKit
import Foundation
import QuartzCore

/// Design engineering motion tokens following strong custom easing curves,
/// sub-250ms UI responsiveness, boundary damping, and macOS Reduced Motion respect.
enum Motion {
    /// Strong ease-out: cubic-bezier(0.23, 1, 0.32, 1) — enter, exit, button press.
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)

    /// Strong ease-in-out: cubic-bezier(0.77, 0, 0.175, 1) — on-screen movement & reordering.
    static let easeInOut = CAMediaTimingFunction(controlPoints: 0.77, 0.0, 0.175, 1.0)

    static let pressDuration: TimeInterval = 0.13
    static let reorderDuration: TimeInterval = 0.18
    static let transitionDuration: TimeInterval = 0.18

    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Soft boundary friction past a drag limit (no harsh wall stop).
    static func rubberBand(_ value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat, resistance: CGFloat = 0.28) -> CGFloat {
        if value < minVal {
            let overscroll = minVal - value
            return minVal - (overscroll * resistance) / (1.0 + overscroll / 60.0)
        }
        if value > maxVal {
            let overscroll = value - maxVal
            return maxVal + (overscroll * resistance) / (1.0 + overscroll / 60.0)
        }
        return value
    }

    /// Applies tactile `scale(0.97)` press transform anchored around view center (skipped under Reduced Motion).
    static func animatePress(on layer: CALayer?, pressed: Bool, scale: CGFloat = 0.97) {
        guard let layer = layer, !reduceMotion else { return }
        let bounds = layer.bounds
        let target: CATransform3D
        if pressed {
            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, bounds.midX, bounds.midY, 0)
            t = CATransform3DScale(t, scale, scale, 1.0)
            t = CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0)
            target = t
        } else {
            target = CATransform3DIdentity
        }

        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = layer.presentation()?.transform ?? layer.transform
        anim.toValue = target
        anim.duration = pressDuration
        anim.timingFunction = easeOut
        layer.transform = target
        layer.add(anim, forKey: "pressScale")
    }
}
