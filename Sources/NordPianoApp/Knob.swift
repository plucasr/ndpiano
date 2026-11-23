import AppKit
import SwiftUI

/// Drag vertically to turn. `range` is −1…1 for EQ, 0…1 for FX amounts.
/// Shared by the mixer channel strips and the global FX strip.
///
/// Double-click or right-click opens a small stepper with −/+ buttons (fine
/// and coarse) for precise edits the drag gesture makes fiddly. Holding a
/// button auto-repeats. The stepper is drawn by the nearest ancestor with
/// `.knobStepperHost()` — not an NSPopover, because knobs already live inside
/// popovers (channel FX panel) and a nested popover loses its clicks.
struct Knob: View {
    @Binding var value: Double
    let label: String
    var range: ClosedRange<Double> = 0...1
    /// Knob diameter in points; the FX strip uses 22, the velocity knob is larger.
    var diameter: CGFloat = 22
    /// Human-readable current value shown in the stepper popover. Callers that
    /// already render a readout pass the same string; nil falls back to a
    /// generic percentage / number.
    var readout: String? = nil
    /// Fine increment for the popover's −/+ buttons (coarse is 10×).
    /// Defaults to 1% of the range.
    var step: Double? = nil
    /// False when the caller draws its own caption; `label` still titles the popover.
    var showsLabel = true
    @State private var startValue = 0.0
    @State private var dragging = false
    @State private var showStepper = false

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .fill(NordColor.card)
                    .overlay(Circle().stroke(NordColor.red.opacity(value == 0 ? 0.2 : 0.7), lineWidth: 1))
                // needle: -135°…+135° across the range
                Rectangle()
                    .fill(NordColor.red)
                    .frame(width: 2, height: diameter * 0.4)
                    .offset(y: -diameter * 0.28)
                    .rotationEffect(.degrees(-135 + 270 * normalized))
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        if !dragging { startValue = value; dragging = true }
                        let span = range.upperBound - range.lowerBound
                        let next = startValue - d.translation.height / 120 * span
                        value = clamp(next)
                    }
                    .onEnded { _ in dragging = false }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { showStepper = true })
            .background(RightClickCatcher { showStepper = true })
            .anchorPreference(key: KnobStepperPreference.self, value: .bounds) { anchor in
                guard showStepper else { return [] }
                return [KnobStepperRequest(
                    anchor: anchor,
                    content: AnyView(KnobStepper(value: $value, label: label, range: range,
                                                 step: fineStep, readout: readout ?? defaultReadout)),
                    dismiss: { showStepper = false })]
            }
            if showsLabel && !label.isEmpty {
                Text(label)
                    .font(NordFont.font(7, weight: .medium))
                    .foregroundStyle(NordColor.subtext)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private var normalized: Double {
        (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    private var fineStep: Double {
        step ?? (range.upperBound - range.lowerBound) / 100
    }

    private var defaultReadout: String {
        range == 0...1 ? "\(Int((value * 100).rounded()))%" : String(format: "%.2f", value)
    }

    private func clamp(_ v: Double) -> Double {
        max(range.lowerBound, min(range.upperBound, v))
    }
}

// MARK: - Stepper host

struct KnobStepperRequest {
    let anchor: Anchor<CGRect>
    let content: AnyView
    let dismiss: () -> Void
}

struct KnobStepperPreference: PreferenceKey {
    static var defaultValue: [KnobStepperRequest] { [] }
    static func reduce(value: inout [KnobStepperRequest], nextValue: () -> [KnobStepperRequest]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// Draws any open knob stepper inside this view, under (or above, near
    /// the bottom edge) its knob. Clicking outside or pressing Esc closes it.
    func knobStepperHost() -> some View {
        overlayPreferenceValue(KnobStepperPreference.self) { requests in
            GeometryReader { geo in
                if let req = requests.last {
                    let knob = geo[req.anchor]
                    let size = KnobStepper.size
                    let below = knob.maxY + 6 + size.height <= geo.size.height
                    let x = min(max(knob.midX, size.width / 2 + 4), geo.size.width - size.width / 2 - 4)
                    let y = below ? knob.maxY + 6 + size.height / 2 : knob.minY - 6 - size.height / 2
                    ZStack {
                        // Click-away catcher (near-transparent so it receives hits).
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { req.dismiss() }
                        req.content
                            .frame(width: size.width, height: size.height)
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(NordColor.card)
                                    .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(NordColor.red.opacity(0.6), lineWidth: 1))
                            .position(x: x, y: y)
                        EscapeCatcher(onEscape: req.dismiss).frame(width: 0, height: 0)
                    }
                }
            }
            // Never block the UI underneath while no stepper is open.
            .allowsHitTesting(!requests.isEmpty)
        }
    }
}

/// Closes the stepper on Esc (local key monitor, active while shown).
private struct EscapeCatcher: NSViewRepresentable {
    let onEscape: () -> Void
    func makeNSView(context: Context) -> CatcherView { let v = CatcherView(); v.onEscape = onEscape; return v }
    func updateNSView(_ nsView: CatcherView, context: Context) { nsView.onEscape = onEscape }

    final class CatcherView: NSView {
        var onEscape: (() -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, event.window === self.window else { return event }
                self.onEscape?()
                return nil
            }
        }
        override func removeFromSuperview() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            super.removeFromSuperview()
        }
    }
}

/// Stepper body: caption, live readout, and −−/−/+/++ buttons.
private struct KnobStepper: View {
    static let size = CGSize(width: 236, height: 112)
    @Binding var value: Double
    let label: String
    let range: ClosedRange<Double>
    let step: Double
    let readout: String

    var body: some View {
        VStack(spacing: 6) {
            if !label.isEmpty {
                Text(label.uppercased())
                    .font(NordFont.font(8, weight: .semibold))
                    .foregroundStyle(NordColor.red)
            }
            Text(readout)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(NordColor.text)
                .frame(minWidth: 70)
            HStack(spacing: 8) {
                RepeatButton(symbol: "chevron.left.2", help: "Coarse down") { nudge(-10) }
                RepeatButton(symbol: "minus", help: "Down") { nudge(-1) }
                RepeatButton(symbol: "plus", help: "Up") { nudge(1) }
                RepeatButton(symbol: "chevron.right.2", help: "Coarse up") { nudge(10) }
            }
        }
        .padding(12)
    }

    private func nudge(_ steps: Double) {
        let start = value
        let direction: Double = steps > 0 ? 1 : -1
        // Snap to the step grid so repeated presses land on clean values. If
        // the binding quantizes (integer knobs) and rounds the move away,
        // keep stepping until the value really changes or the range ends.
        var k = abs(steps)
        let maxSteps = (range.upperBound - range.lowerBound) / step + 1
        while k <= maxSteps {
            let raw = start + direction * k * step
            let snapped = (raw / step).rounded() * step
            let target = max(range.lowerBound, min(range.upperBound, snapped))
            value = target
            if value != start || target == range.lowerBound || target == range.upperBound { return }
            k += 1
        }
    }
}

/// A button that fires once on press, then auto-repeats while held. Backed
/// by a continuous NSButton so the whole rounded rect is the hit area and
/// the press/repeat tracking is AppKit's own (reliable inside popovers).
private struct RepeatButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        // The box is drawn here at a fixed size (not by the NSButton, which
        // sizes itself to its icon); the button only paints the pressed tint.
        RepeatButtonRep(symbol: symbol, action: action)
            .frame(width: RepeatButtonRep.size.width, height: RepeatButtonRep.size.height)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(NordColor.subtext.opacity(0.18))
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .help(help)
    }
}

private struct RepeatButtonRep: NSViewRepresentable {
    /// Every button is exactly this size, whatever its symbol.
    static let size = CGSize(width: 46, height: 38)
    let symbol: String
    let action: () -> Void

    func makeNSView(context: Context) -> StepButton {
        let b = StepButton()
        b.title = ""
        b.isBordered = false
        b.imagePosition = .imageOnly
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .bold))
        b.contentTintColor = NSColor(NordColor.text)
        b.isContinuous = true
        b.setPeriodicDelay(0.35, interval: 0.06) // ~16 steps/s once repeating
        b.target = context.coordinator
        b.action = #selector(Coordinator.fire)
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.updateBackground(pressed: false)
        return b
    }

    func updateNSView(_ nsView: StepButton, context: Context) {
        context.coordinator.action = action
    }

    /// Always exactly `size`, so the hit area matches the drawn box.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: StepButton, context: Context) -> CGSize? {
        Self.size
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func fire() { action() }
    }

    final class StepButton: NSButton {
        // A fixed intrinsic size stops AppKit sizing each button to its icon.
        override var intrinsicContentSize: NSSize { RepeatButtonRep.size }
        override func highlight(_ flag: Bool) {
            super.highlight(flag)
            updateBackground(pressed: flag)
        }

        func updateBackground(pressed: Bool) {
            layer?.backgroundColor = pressed
                ? NSColor(NordColor.red).withAlphaComponent(0.55).cgColor
                : NSColor.clear.cgColor
        }

        // Accept the click even when the popover's window isn't key yet.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

/// Detects right-clicks over its frame without stealing left-clicks/drags
/// from the SwiftUI gestures above it: the view is invisible to hit-testing
/// and listens through a local event monitor instead.
private struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onRightClick = onRightClick
        return v
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onRightClick = onRightClick
    }

    final class CatcherView: NSView {
        var onRightClick: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let p = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(p) else { return event }
                self.onRightClick?()
                return nil
            }
        }

        override func removeFromSuperview() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            super.removeFromSuperview()
        }
    }
}
