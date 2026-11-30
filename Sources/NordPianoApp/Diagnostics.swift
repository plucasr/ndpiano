import AppKit
import Foundation
import MultipeerConnectivity

extension MCSessionState {
    var logName: String {
        switch self {
        case .notConnected: return "notConnected"
        case .connecting: return "connecting"
        case .connected: return "connected"
        @unknown default: return "unknown(\(rawValue))"
        }
    }
}

/// Diagnostics log written through to a file on disk (one line per event), so
/// the report survives app relaunches and can be correlated with the iPhone
/// app's report — for diagnosing remote-session drops we can't reproduce
/// locally. Always on; the file is tiny. Mirrors the iOS app's Diagnostics.
@MainActor
final class Diagnostics {
    static let shared = Diagnostics()

    let sessionStart = Date()
    private let fileURL: URL
    private let maxBytes = 256 * 1024

    private static let wallClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    private init() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("nordpiano-diagnostics.log")
        log("app launched")
    }

    func log(_ message: String) {
        let line = "[\(Self.wallClock.string(from: Date()))] \(message)\n"
        trimIfNeeded(adding: line.utf8.count)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: fileURL, atomically: false, encoding: .utf8)
        }
    }

    private func trimIfNeeded(adding bytes: Int) {
        guard let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size + bytes > maxBytes,
              let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let tail = String(content.suffix(content.count / 2))
        try? ("… (older events trimmed)\n" + tail).write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Plain-text report: environment header + full event timeline.
    func report() -> String {
        let stamp = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("NordPiano Mac Diagnostics Report")
        lines.append("generated: \(stamp.string(from: Date()))")
        lines.append("app: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
        lines.append("host: \(Host.current().localizedName ?? "?") — macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("session started: \(stamp.string(from: sessionStart))")
        lines.append(String(repeating: "-", count: 40))
        lines.append((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "(log file unreadable)")
        return lines.joined(separator: "\n")
    }

    /// Offer to save the report somewhere the user can grab it (Desktop etc).
    func exportReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "nordpiano-report-\(Int(Date().timeIntervalSince1970)).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? report().write(to: url, atomically: true, encoding: .utf8)
    }
}
