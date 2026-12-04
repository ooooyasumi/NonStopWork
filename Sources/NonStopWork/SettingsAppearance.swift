import AppKit
import QuartzCore

enum SettingsPalette {
    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    static let canvas = rgb(0x202024)
    static let text = rgb(0xf3f2f8)
    static let secondary = rgb(0xb6b4c2)
    static let muted = rgb(0x94939f)
    static let accent = rgb(0xc1befb)
    static let digits = rgb(0xe1e0ff)
    static let dimDigits = rgb(0x9695a7)
    static let warning = rgb(0xf0c595)
}

@MainActor
final class TimerPanel: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        NSGradient(starting: SettingsPalette.rgb(0x302e3b), ending: SettingsPalette.rgb(0x26262d))?
            .draw(in: shape, angle: -18)
        SettingsPalette.rgb(0x45434f).setStroke()
        shape.stroke()
        let divider = NSBezierPath()
        divider.move(to: NSPoint(x: bounds.midX, y: 17))
        divider.line(to: NSPoint(x: bounds.midX, y: bounds.height - 17))
        SettingsPalette.rgb(0x494652).setStroke()
        divider.stroke()
    }
}

// Keep AppKit's switch tracking, keyboard actions and accessibility role. Only
// the face is drawn here; its layer animation does not drive application state.
@MainActor
final class AwakeSwitch: NSSwitch {
    private let face = SwitchFace(frame: .zero)
    static let faceSize = NSSize(width: 54, height: 26)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        face.setAccessibilityElement(false)
        addSubview(face)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override var intrinsicContentSize: NSSize { Self.faceSize }

    override func layout() {
        super.layout()
        face.frame = bounds
        refreshFace()
    }

    func show(on: Bool) {
        let value: NSControl.StateValue = on ? .on : .off
        if state != value { state = value }
        refreshFace()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let action else { return false }
        state = state == .on ? .off : .on
        refreshFace()
        return sendAction(action, to: target)
    }

    private func refreshFace() {
        let animate = window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        face.update(on: state == .on, enabled: isEnabled, animated: animate)
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

@MainActor
private final class SwitchFace: NSView {
    private let thumb = CALayer()
    private let stars = CAShapeLayer()
    private var lastOn: Bool?
    private var lastEnabled: Bool?
    private var lastSize = NSSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 1
        let points = CGMutablePath()
        for (x, y, size) in [(7.0, 13.0, 1.6), (12, 18, 1.1), (17, 9, 2), (23, 16, 1.5), (28, 11, 1)] {
            points.addEllipse(in: CGRect(x: x, y: y, width: size, height: size))
        }
        stars.path = points
        stars.fillColor = SettingsPalette.rgb(0xd9d7ff).cgColor
        layer?.addSublayer(stars)
        layer?.addSublayer(thumb)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(on: Bool, enabled: Bool, animated: Bool) {
        guard let track = layer, bounds.height > 0,
              lastOn != on || lastEnabled != enabled || lastSize != bounds.size else { return }
        let move = animated && lastOn != nil && lastOn != on && lastSize == bounds.size
        let oldPosition = thumb.presentation()?.position ?? thumb.position
        let oldColor = track.presentation()?.backgroundColor ?? track.backgroundColor
        lastOn = on
        lastEnabled = enabled
        lastSize = bounds.size
        let radius = bounds.height / 2
        let diameter = bounds.height - 5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.cornerRadius = radius
        let fill = on ? (enabled ? 0x6969c5 : 0x48465e) : (enabled ? 0x444449 : 0x303035)
        track.backgroundColor = SettingsPalette.rgb(fill).cgColor
        track.borderColor = SettingsPalette.rgb(enabled ? (on ? 0x8987dd : 0x58585f) : 0x424249).cgColor
        stars.frame = bounds
        stars.opacity = on ? (enabled ? 0.88 : 0.32) : 0
        thumb.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        thumb.cornerRadius = diameter / 2
        thumb.backgroundColor = SettingsPalette.rgb(enabled ? 0xf8f7fd : 0xa4a3ad).cgColor
        thumb.position = CGPoint(x: on ? bounds.width - radius : radius, y: bounds.midY)
        if move {
            let slide = CABasicAnimation(keyPath: "position")
            slide.fromValue = NSValue(point: oldPosition)
            slide.toValue = NSValue(point: thumb.position)
            slide.duration = 0.16
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            thumb.add(slide, forKey: "slide")
            let tint = CABasicAnimation(keyPath: "backgroundColor")
            tint.fromValue = oldColor
            tint.toValue = track.backgroundColor
            tint.duration = slide.duration
            track.add(tint, forKey: "tint")
        }
        CATransaction.commit()
    }
}
