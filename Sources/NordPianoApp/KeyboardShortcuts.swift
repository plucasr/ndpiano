import SwiftUI
import AppKit

/// Computer-keyboard control: letter/digit/F-keys recall the scenes they're
/// bound to (right-click a scene tile → Assign Key…), ←/→ moves the selected
/// mixer channel, ↑/↓ rides its volume. Installed once as a local key monitor.
///
/// The monitor stands down while a text field has focus (renaming, prompts),
/// while any command/control/option modifier is held (real shortcuts pass
/// through), and while the assign-key capture dialog is up (it has its own
/// monitor that consumes the key).
func installKeyboardShortcuts(model: PlayerModel) -> Any {
    let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        guard model.keyCaptureScene == nil else { return event }
        // While sounds load, swallow scene keys and arrows — presses during a
        // load are almost always repeats, and queueing them would fire stale
        // recalls once the engine catches up.
        guard !model.isLoading else { return nil }
        // The field editor (an NSTextView) is first responder while typing.
        if NSApp.keyWindow?.firstResponder is NSTextView { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Reserved ⌘ shortcuts: channel mute, save/update scene, scenes view.
        if flags == [.command] {
            switch Int(event.keyCode) {
            case 46: model.toggleMuteOfSelectedChannel(); return nil // ⌘M
            case 1: model.uiCommand = .saveScene; return nil // ⌘S
            case 36: model.uiCommand = .togglePerformView; return nil // ⌘↩
            default: return event
            }
        }
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return event }
        switch Int(event.keyCode) {
        case 123: model.stepChannelSelection(-1); return nil
        case 124: model.stepChannelSelection(1); return nil
        case 125: model.nudgeSelectedChannelGain(-0.05); return nil
        case 126: model.nudgeSelectedChannelGain(0.05); return nil
        default:
            return model.applyScene(withKeyCode: Int(event.keyCode)) ? nil : event
        }
    } as Any
    // Shift flips the scene tiles into giant key labels (model.shiftHeld).
    let flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
        model.shiftHeld = event.modifierFlags.contains(.shift)
        return event
    } as Any
    return [keyMonitor, flagsMonitor]
}

/// Display label for an assignable key ("A", "7", "F5"). Letters, digits,
/// punctuation and F1–F12 only — anything else (arrows, media keys, Esc…) is
/// reserved and can't be bound. nil = not assignable.
func shortcutLabel(for event: NSEvent) -> String? {
    let fKeys = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
                 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
    if let f = fKeys[Int(event.keyCode)] { return f }
    guard let chars = event.charactersIgnoringModifiers, chars.count == 1,
          let scalar = chars.unicodeScalars.first,
          CharacterSet.alphanumerics.contains(scalar)
            || CharacterSet.punctuationCharacters.contains(scalar)
            || CharacterSet.symbols.contains(scalar) else { return nil }
    return chars.uppercased()
}

/// Modal capture dialog for "Assign Key…": the next assignable keypress becomes
/// the scene's shortcut, Esc cancels. Its own monitor consumes every key while
/// up, so the global scene monitor never sees them.
struct KeyCaptureOverlay: View {
    @EnvironmentObject private var model: PlayerModel
    let scene: PlayerModel.Scene
    @State private var monitor: Any?

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { close() }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(NordColor.red)
                        .frame(width: 6, height: 16)
                    Text("ASSIGN KEY — \(scene.name)")
                        .font(NordFont.font(13, weight: .bold))
                        .foregroundStyle(NordColor.text)
                        .lineLimit(1)
                }
                Text("Press a letter, digit or F-key. Esc cancels.")
                    .font(NordFont.font(11, weight: .medium))
                    .foregroundStyle(NordColor.subtext)
                HStack {
                    Spacer()
                    Button("Cancel") { close() }
                        .buttonStyle(.bordered)
                        .tint(.gray)
                }
            }
            .padding(16)
            .frame(width: 320)
            .background(NordColor.card)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(NordColor.red.opacity(0.35), lineWidth: 1))
            .shadow(radius: 20)
        }
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { close() } // Esc
                else if let label = shortcutLabel(for: event) {
                    model.assignKey(.init(code: Int(event.keyCode), label: label), to: scene)
                    close()
                }
                return nil // swallow every key while capturing
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private func close() {
        model.keyCaptureScene = nil
    }
}
