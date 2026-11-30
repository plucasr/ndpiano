import SwiftUI

/// Discovered NordPiano Macs; tap to connect. The Mac must have the antenna
/// toggle on (it advertises the "nordpiano" service).
struct ConnectionView: View {
    @EnvironmentObject private var client: RemoteClient

    var body: some View {
        NavigationStack {
            ZStack {
                NordColor.background.ignoresSafeArea()
                VStack(spacing: 16) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 44))
                        .foregroundStyle(NordColor.red)
                        .padding(.top, 32)
                    Text("Looking for Kalla…")
                        .font(.headline)
                        .foregroundStyle(NordColor.text)
                    Text("On your Mac, enable the antenna toggle in the Kalla header.")
                        .font(.footnote)
                        .foregroundStyle(NordColor.subtext)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)

                    if client.peers.isEmpty {
                        ProgressView()
                            .tint(NordColor.subtext)
                            .padding(.top, 8)
                    } else {
                        List(client.peers) { peer in
                            Button { client.connect(to: peer) } label: {
                                HStack {
                                    Image(systemName: "desktopcomputer")
                                        .foregroundStyle(NordColor.red)
                                    Text(peer.name)
                                        .foregroundStyle(NordColor.text)
                                    Spacer()
                                    if client.connectingTo == peer.name {
                                        ProgressView().tint(NordColor.subtext)
                                    } else {
                                        Image(systemName: "chevron.right")
                                            .foregroundStyle(NordColor.subtext)
                                    }
                                }
                            }
                            .listRowBackground(NordColor.card)
                        }
                        .scrollContentBackground(.hidden)
                    }
                    Spacer()
                }
            }
            .navigationBarHidden(true)
        }
        .onAppear { client.startBrowsing() }
    }
}
