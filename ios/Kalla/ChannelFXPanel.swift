import SwiftUI
import NordRemoteKit

/// Per-channel FX panel: swipeable pages (EQ, Filter, Drive, Comp, Delay,
/// Reverb, Mod & Pan) over the performance slice of the Mac's LayerFX.
/// Knob drags stream through RemoteClient.updateChannelFX (throttled,
/// reliable on touch-up); toggles send immediately.
struct ChannelFXPanel: View {
    @EnvironmentObject private var client: RemoteClient
    @Environment(\.dismiss) private var dismiss
    let channelID: UUID

    private var channel: ChannelMixState? {
        client.channels.first { $0.id == channelID }
    }

    var body: some View {
        ZStack {
            NordColor.background.ignoresSafeArea()
            if let channel {
                VStack(spacing: 0) {
                    HStack {
                        Button { client.stepChannelSound(channel.id, delta: -1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 44, height: 44)
                                .background(NordColor.background)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(NordColor.text)
                        }
                        .buttonStyle(.plain)
                        Text(channel.name)
                            .font(.headline)
                            .foregroundStyle(NordColor.text)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                        Button { client.stepChannelSound(channel.id, delta: 1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.bold))
                                .frame(width: 44, height: 44)
                                .background(NordColor.background)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(NordColor.text)
                        }
                        .buttonStyle(.plain)
                        Button { dismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(NordColor.subtext)
                        }
                    }
                    .padding()
                    .background(NordColor.card)
                    TabView {
                        fxPage("EQ") {
                            sliderRow("LOW", channel.fx.eqLow, -1...1, format: db, onChange: { v, f in update { $0.eqLow = v } })
                            sliderRow("MID", channel.fx.eqMid, -1...1, format: db, onChange: { v, f in update { $0.eqMid = v } })
                            sliderRow("HIGH", channel.fx.eqHigh, -1...1, format: db, onChange: { v, f in update { $0.eqHigh = v } })
                        }
                        fxPage("FILTER") {
                            toggleRow("ON", channel.fx.filterOn) { on in update { $0.filterOn = on } }
                            sliderRow("CUTOFF", channel.fx.filterNorm, 0...1, onChange: { v, f in update { $0.filterNorm = v } })
                            sliderRow("RES", channel.fx.filterRes, 0...1, onChange: { v, f in update { $0.filterRes = v } })
                        }
                        fxPage("DRIVE") {
                            toggleRow("ON", channel.fx.driveOn) { on in update { $0.driveOn = on } }
                            sliderRow("AMOUNT", channel.fx.driveNorm, 0...1, onChange: { v, f in update { $0.driveNorm = v } })
                            sliderRow("MIX", channel.fx.driveMix, 0...1, onChange: { v, f in update { $0.driveMix = v } })
                        }
                        fxPage("COMP") {
                            toggleRow("ON", channel.fx.compOn) { on in update { $0.compOn = on } }
                            sliderRow("AMOUNT", channel.fx.compAmount, 0...1, onChange: { v, f in update { $0.compAmount = v } })
                        }
                        fxPage("DELAY") {
                            toggleRow("ON", channel.fx.delayOn) { on in update { $0.delayOn = on } }
                            sliderRow("TIME", channel.fx.delayTime, 0...2, format: { String(format: "%.2f s", $0) }, onChange: { v, f in update { $0.delayTime = v } })
                            sliderRow("FEEDBACK", channel.fx.delayFeedback, 0...1, onChange: { v, f in update { $0.delayFeedback = v } })
                            sliderRow("MIX", channel.fx.delayMix, 0...1, onChange: { v, f in update { $0.delayMix = v } })
                        }
                        fxPage("REVERB") {
                            toggleRow("ON", channel.fx.reverbOn) { on in update { $0.reverbOn = on } }
                            sliderRow("MIX", channel.fx.reverbMix, 0...1, onChange: { v, f in update { $0.reverbMix = v } })
                            sliderRow("SIZE", channel.fx.reverbSize, 0...1, onChange: { v, f in update { $0.reverbSize = v } })
                        }
                        fxPage("MOD & PAN") {
                            toggleRow("CHORUS", channel.fx.chorusOn) { on in update { $0.chorusOn = on } }
                            sliderRow("RATE", channel.fx.chorusRate, 0...1, onChange: { v, f in update { $0.chorusRate = v } })
                            sliderRow("DEPTH", channel.fx.chorusDepth, 0...1, onChange: { v, f in update { $0.chorusDepth = v } })
                            sliderRow("PAN", channel.fx.pan, -1...1, format: pan, onChange: { v, f in update { $0.pan = v } })
                            sliderRow("ATTACK", channel.fx.attackNorm, 0...1, onChange: { v, f in update { $0.attackNorm = v } })
                            sliderRow("RELEASE", channel.fx.releaseTimeNorm, 0...1, onChange: { v, f in update { $0.releaseTimeNorm = v } })
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                }
            } else {
                Text("Channel no longer loaded.")
                    .foregroundStyle(NordColor.subtext)
            }
        }
    }

    private func update(final: Bool = false, _ mutate: @escaping (inout LayerFXDTO) -> Void) {
        client.updateChannelFX(channelID, final: final, mutate: mutate)
    }

    private func db(_ v: Double) -> String { String(format: "%+.1f dB", v * 12) }
    private func pan(_ v: Double) -> String {
        v == 0 ? "C" : String(format: "%@%d", v < 0 ? "L" : "R", Int(abs(v) * 100))
    }
    private func percent(_ v: Double) -> String { String(format: "%.0f%%", v * 100) }

    private func fxPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Text(title)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(NordColor.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                content()
            }
            .padding()
        }
    }

    /// Slider rows take (newValue, isFinal): drags stream, touch-up confirms.
    private func sliderRow(_ label: String, _ value: Double, _ range: ClosedRange<Double>,
                           format: @escaping (Double) -> String = { String(format: "%.0f%%", $0 * 100) },
                           onChange: @escaping (Double, Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(NordColor.subtext)
                Spacer()
                Text(format(value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(NordColor.text)
            }
            Slider(value: Binding(get: { value }, set: { onChange($0, false) }),
                   in: range) { editing in
                if !editing { onChange(value, true) }
            }
            .tint(NordColor.red)
        }
    }

    private func toggleRow(_ label: String, _ isOn: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NordColor.subtext)
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: { onChange($0) }))
                .labelsHidden()
                .tint(NordColor.red)
        }
    }
}
