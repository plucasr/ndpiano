import SwiftUI
import AppKit
import UniformTypeIdentifiers
import NordPianoCore
import NordMoog

/// The empty channel's create dialog: put a sound into the channel without
/// leaving the mixer. Sources: a catalog sound, a preset file (.moog patch or
/// .synth configuration), or a NW2 program slot (.nw2p — parameters plus the
/// sample reference; the sample must already be in the library).
struct NewSoundDialog: View {
    @EnvironmentObject private var model: PlayerModel
    let channel: PlayerModel.ChannelState
    let close: () -> Void

    enum Mode: String, CaseIterable {
        case catalog = "LIBRARY"
        case preset = "PRESET FILE"
        case nw2 = "NW2 PROGRAM"
    }

    @State private var mode: Mode = .catalog
    @State private var category: SoundCategory = .synth
    @State private var selectedEntryID: CatalogEntry.ID?
    @State private var error: String?
    // NW2 import state
    @State private var nw2Program: FwProgram?
    @State private var nw2ProgramName = ""
    @State private var nw2Slot = "A"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("NEW SOUND")
                .font(NordFont.font(11, weight: .bold))
                .foregroundStyle(NordColor.red)

            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch mode {
                case .catalog: catalogPicker
                case .preset: presetImporter
                case .nw2: nw2Importer
                }
            }
            .frame(minHeight: 120)

            if let error {
                Text(error)
                    .font(NordFont.font(8, weight: .medium))
                    .foregroundStyle(NordColor.red)
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(NordColor.card)
    }

    // MARK: - Library

    private var catalogPicker: some View {
        let entries = model.catalog.entries(in: category)
        return VStack(alignment: .leading, spacing: 8) {
            Picker("Section", selection: $category) {
                ForEach(SoundCategory.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
            }
            .pickerStyle(.menu)
            List(entries, selection: $selectedEntryID) { entry in
                Text(entry.name).tag(entry.id)
            }
            .frame(minHeight: 90)
            Button("USE SOUND") { useCatalogEntry(entries) }
                .buttonStyle(.borderedProminent)
                .disabled(selectedEntryID == nil)
        }
    }

    private func useCatalogEntry(_ entries: [CatalogEntry]) {
        guard let entry = entries.first(where: { $0.id == selectedEntryID }) else { return }
        model.assign(model.pianoEntry(for: entry), to: channel)
        close()
    }

    // MARK: - Preset file

    private var presetImporter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(".moog patch or .synth configuration (sample reference + FX).\nCreated scene-local; right-click the channel to save it to the library.")
                .font(NordFont.font(8, weight: .medium))
                .foregroundStyle(NordColor.subtext)
                .fixedSize(horizontal: false, vertical: true)
            Button("CHOOSE FILE…") { importPresetFile() }
                .buttonStyle(.borderedProminent)
        }
    }

    private func importPresetFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "moog") ?? .json,
                                     UTType(filenameExtension: "synth") ?? .json]
        panel.allowsMultipleSelection = false
        panel.message = "Import a .moog patch or .synth configuration"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            let name: String
            switch ext {
            case "moog": name = try MoogPreset.decode(from: data).name
            case "synth": name = try SynthPreset.decode(from: data).name
            default: throw CatalogError.unsupportedType(ext)
            }
            let scratch = try model.writeScratchSound(data, name: name, ext: ext)
            model.assign(PlayerModel.PianoEntry(url: scratch, name: name, version: "", folder: ""), to: channel)
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - NW2 program

    /// Slots of the decoded program that can become channels: enabled sample
    /// slots, with the sample's name when it's in the library.
    private var nw2SampleSlots: [(slot: String, sampleName: String, available: Bool)] {
        guard let p = nw2Program else { return [] }
        return FwProgram.nw2Slots.compactMap { slot in
            guard p.nw2SlotEnabled(slot) == true,
                  let src = p.nw2SlotSource(slot), src.isSample,
                  let hash = p.value("slot\(slot)Common.smpNameHash") else { return nil }
            let url = model.resolveSample(hash: UInt32(truncatingIfNeeded: hash), name: "")
            return (slot, url.map { soundLibraryName(ofFile: $0.lastPathComponent) } ?? "sample not in library",
                    url != nil)
        }
    }

    private var nw2Importer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(nw2Program == nil ? "CHOOSE .NW2P…" : nw2ProgramName) { pickNw2File() }
                .buttonStyle(.bordered)
            if !nw2SampleSlots.isEmpty {
                Picker("Slot", selection: $nw2Slot) {
                    ForEach(nw2SampleSlots, id: \.slot) { s in
                        Text("\(s.slot) · \(s.sampleName)").tag(s.slot)
                    }
                }
                .pickerStyle(.menu)
                Button("CREATE SYNTH") { createFromNw2() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!(nw2SampleSlots.first { $0.slot == nw2Slot }?.available ?? false))
            } else if nw2Program != nil {
                Text("No playable sample slots in this program")
                    .font(NordFont.font(8, weight: .medium))
                    .foregroundStyle(NordColor.subtext)
            } else {
                Text("Import a slot's parameters + sample reference from a Nord Wave 2 program file.")
                    .font(NordFont.font(8, weight: .medium))
                    .foregroundStyle(NordColor.subtext)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func pickNw2File() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "nw2p") ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "Import a Nord Wave 2 program"
        guard panel.runModal() == .OK, let url = panel.url,
              let bytes = try? [UInt8](Data(contentsOf: url)) else { return }
        let p = FwDecoder.decodeNw2(bytes)
        guard p.layoutMatched else {
            error = "Not a recognized NW2 program"
            return
        }
        error = nil
        nw2Program = p
        nw2ProgramName = url.deletingPathExtension().lastPathComponent
        nw2Slot = nw2SampleSlots.first?.slot ?? "A"
    }

    private func createFromNw2() {
        guard let p = nw2Program else { return }
        let name = "\(nw2ProgramName) \(nw2Slot)"
        guard let preset = model.synthPreset(fromNw2: p, slot: nw2Slot, name: name) else {
            error = "Sample for slot \(nw2Slot) is not in the library"
            return
        }
        do {
            let url = try model.writeScratchSound(preset.encode(), name: name, ext: "synth")
            model.assign(PlayerModel.PianoEntry(url: url, name: name, version: "", folder: ""), to: channel)
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
