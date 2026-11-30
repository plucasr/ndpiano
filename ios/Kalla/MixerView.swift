import SwiftUI
import NordRemoteKit

/// Tier 1 mixer: per-channel gain faders + mute, plus the master fader.
/// Vertical sliders are UIKit-style rotated Sliders; drags are throttled in
/// RemoteClient (~30 Hz unreliable, reliable on touch-up).
struct MixerView: View {
    @EnvironmentObject private var client: RemoteClient
    /// Landscape phones have little vertical room: shrink the faders to fit.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var faderHeight: CGFloat { verticalSizeClass == .compact ? 110 : 180 }
    /// Channel whose FX panel is open (nil = closed).
    @State private var fxChannelID: UUID?

    var body: some View {
        ZStack {
            NordColor.background.ignoresSafeArea()
            if client.channels.isEmpty {
                Text("No channels loaded — recall a scene or add a sound on the Mac.")
                    .font(.footnote)
                    .foregroundStyle(NordColor.subtext)
                    .multilineTextAlignment(.center)
                    .padding(32)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 20) {
                        ForEach(client.channels) { channel in
                            channelStrip(channel)
                        }
                        masterStrip()
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { fxChannelID != nil },
            set: { if !$0 { fxChannelID = nil } }
        )) {
            if let fxChannelID {
                ChannelFXPanel(channelID: fxChannelID)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(NordColor.background)
            }
        }
    }

    private func fader(value: Binding<Float>, range: ClosedRange<Float> = 0...1.5,
                       onEditingChanged: @escaping (Bool) -> Void = { _ in }) -> some View {
        Slider(value: value, in: range, onEditingChanged: onEditingChanged)
            .frame(width: faderHeight)
            .rotationEffect(.degrees(-90))
            .frame(width: 56, height: faderHeight)
            .tint(NordColor.red)
    }

    private func channelStrip(_ channel: ChannelMixState) -> some View {
        VStack(spacing: 8) {
            Text(channel.name)
                .font(.caption2)
                .foregroundStyle(NordColor.text)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 64, height: 30)
            fader(value: Binding(
                get: { channel.gain },
                set: { client.setChannelGain(channel.id, value: $0) }
            )) { editing in
                if !editing { client.setChannelGain(channel.id, value: channel.gain, final: true) }
            }
            Text(String(format: "%.0f%%", channel.gain * 100))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(NordColor.subtext)
            HStack(spacing: 8) {
                Button {
                    client.setChannelMuted(channel.id, muted: !channel.muted)
                } label: {
                    Text("M")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(channel.muted ? NordColor.red : NordColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(channel.muted ? .white : NordColor.subtext)
                }
                .buttonStyle(.plain)
                Button {
                    fxChannelID = channel.id
                } label: {
                    Text("FX")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(NordColor.card)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(NordColor.subtext)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(NordColor.card.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func masterStrip() -> some View {
        VStack(spacing: 8) {
            Text("MASTER")
                .font(.caption2.weight(.bold))
                .foregroundStyle(NordColor.red)
                .frame(width: 64, height: 30)
            fader(value: Binding(
                get: { client.masterVolume },
                set: { client.setMasterVolume($0) }
            ), range: 0...1) { editing in
                if !editing { client.setMasterVolume(client.masterVolume, final: true) }
            }
            Text(String(format: "%.0f%%", client.masterVolume * 100))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(NordColor.subtext)
            Spacer().frame(height: 28)
        }
        .padding(8)
        .background(NordColor.card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
