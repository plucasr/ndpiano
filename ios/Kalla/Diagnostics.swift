import MultipeerConnectivity
import SwiftUI
import UIKit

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

extension ScenePhase {
    var logName: String {
        switch self {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }
}

/// Diagnostics log written through to a file on disk (one line per event), so
/// the report survives app relaunches, crashes and backgrounding. Exported as
/// a .txt file via the share sheet from a TestFlight build — for diagnosing
/// session drops we can't reproduce locally. Always on; the file is tiny.
@MainActor
final class Diagnostics {
    static let shared = Diagnostics()

    let sessionStart = Date()
    private let fileURL: URL
    /// Keep the file under ~256 KB: when it grows past, the oldest half is
    /// dropped on the next write.
    private let maxBytes = 256 * 1024

    private static let wallClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    private init() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("kalla-diagnostics.log")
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

    func clear() {
        try? "".write(to: fileURL, atomically: true, encoding: .utf8)
        log("log cleared")
    }

    var eventCount: Int {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return 0 }
        return content.reduce(into: 0) { if $1 == "\n" { $0 += 1 } }
    }

    /// Plain-text report: environment header + full event timeline.
    func report() -> String {
        let stamp = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("Kalla Diagnostics Report")
        lines.append("generated: \(stamp.string(from: Date()))")
        lines.append("app: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
        lines.append("device: \(UIDevice.current.model) — \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
        lines.append("session started: \(stamp.string(from: sessionStart))")
        lines.append(String(repeating: "-", count: 40))
        lines.append((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "(log file unreadable)")
        return lines.joined(separator: "\n")
    }

    /// Write the report to a temp file for sharing (a file attachment survives
    /// every share target; a bare string can arrive empty in some).
    func reportFile() -> URL? {
        let name = "kalla-report-\(Int(Date().timeIntervalSince1970)).txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try report().write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}


