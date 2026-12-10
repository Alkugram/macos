import Foundation
import MachO
import SwiftSignalKit

/// AlkuGram: crash reports for the admin panel. A crash (fatal signal or uncaught Objective-C exception)
/// is written to a file in Caches right when it happens; on the next launch the report is sent to the
/// AlkuGram service (/v1/crash) and deleted. Reports carry the random install id, build, iOS and device
/// model (macOS: the Mac model) — no messages, contacts or account data.
///
/// The signal handler only uses async-signal-safe calls (open/write/backtrace_symbols_fd): everything
/// it writes is prepared in advance as C strings.
private var crashFilePath: UnsafeMutablePointer<CChar>?
private var crashHeader: UnsafeMutablePointer<CChar>?
private var crashHeaderLength: Int = 0
private var crashFrames: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
private let crashFrameCapacity: Int32 = 128
private var crashHandlingInProgress: Int32 = 0

private let crashSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP, SIGABRT]

private func crashWrite(_ fd: Int32, _ text: UnsafePointer<CChar>) {
    _ = write(fd, text, strlen(text))
}

private func crashWriteSignalName(_ fd: Int32, _ signal: Int32) {
    // String literals here are static C strings: no allocation inside the signal handler.
    switch signal {
    case SIGSEGV: crashWrite(fd, "SIGSEGV")
    case SIGBUS: crashWrite(fd, "SIGBUS")
    case SIGILL: crashWrite(fd, "SIGILL")
    case SIGFPE: crashWrite(fd, "SIGFPE")
    case SIGTRAP: crashWrite(fd, "SIGTRAP")
    case SIGABRT: crashWrite(fd, "SIGABRT")
    default: crashWrite(fd, "SIGNAL")
    }
}

private func crashWriteNumber(_ fd: Int32, _ value: Int) {
    var buffer: (CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    withUnsafeMutableBytes(of: &buffer) { raw in
        let bytes = raw.bindMemory(to: CChar.self)
        var index = 19
        var number = value
        if number == 0 {
            bytes[index] = 48
            index -= 1
        }
        while number > 0 && index >= 0 {
            bytes[index] = CChar(48 + number % 10)
            number /= 10
            index -= 1
        }
        _ = write(fd, bytes.baseAddress! + index + 1, 19 - index)
    }
}

private let crashSignalHandler: @convention(c) (Int32) -> Void = { signal in
    // Only the first crashing thread writes the report.
    if OSAtomicCompareAndSwap32(0, 1, &crashHandlingInProgress), let path = crashFilePath {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd >= 0 {
            crashWrite(fd, "kind=")
            crashWriteSignalName(fd, signal)
            crashWrite(fd, "\ntime=")
            crashWriteNumber(fd, time(nil))
            crashWrite(fd, "\n")
            if let header = crashHeader {
                _ = write(fd, header, crashHeaderLength)
            }
            crashWrite(fd, "reason=Signal ")
            crashWriteNumber(fd, Int(signal))
            crashWrite(fd, "\n--stack--\n")
            if let frames = crashFrames {
                let count = backtrace(frames, crashFrameCapacity)
                backtrace_symbols_fd(frames, count, fd)
            }
            close(fd)
        }
    }
    // Let the system finish the crash as usual.
    Darwin.signal(signal, SIG_DFL)
    raise(signal)
}

public final class AlkuGramCrashReporter {
    public static let shared = AlkuGramCrashReporter()

    private let uploadDisposable = MetaDisposable()

    private var fileUrl: URL? {
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("com.alkugram.macos", isDirectory: true).appendingPathComponent("alkugram-crash.txt")
    }

    /// Call as early as possible in app launch.
    public func install() {
        guard crashFilePath == nil, let url = self.fileUrl else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info = Bundle.main.infoDictionary
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let device = String(cString: model)
        var header = "build=\(info?["CFBundleVersion"] as? String ?? "")\nversion=\(info?["CFBundleShortVersionString"] as? String ?? "")\nos=macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\ndevice=\(device)\n"
        // Load addresses of our own binaries: with them a stack address becomes an offset that
        // tools/alkugram_symbolicate.py resolves against the build's dSYMs.
        var images: [String] = []
        for index in 0 ..< _dyld_image_count() {
            guard let namePointer = _dyld_get_image_name(index), let base = _dyld_get_image_header(index) else {
                continue
            }
            let name = (String(cString: namePointer) as NSString).lastPathComponent
            if name == "Telegram" || name.hasSuffix("Framework") || name.hasSuffix(".dylib") && name.contains("Telegram") {
                images.append("\(name)@0x\(String(UInt(bitPattern: base), radix: 16))")
            }
        }
        header += "images=\(images.joined(separator: " "))\n"

        crashFilePath = strdup(url.path)
        crashHeader = strdup(header)
        crashHeaderLength = strlen(crashHeader!)
        crashFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: Int(crashFrameCapacity))

        for signal in crashSignals {
            Darwin.signal(signal, crashSignalHandler)
        }

        NSSetUncaughtExceptionHandler { exception in
            guard let path = crashFilePath else {
                return
            }
            let report = "kind=\(exception.name.rawValue)\ntime=\(Int(Date().timeIntervalSince1970))\n" + String(cString: crashHeader!) + "reason=\((exception.reason ?? "").replacingOccurrences(of: "\n", with: " "))\n--stack--\n" + exception.callStackSymbols.joined(separator: "\n") + "\n"
            // Mark the report as written so the SIGABRT that follows doesn't overwrite it.
            if OSAtomicCompareAndSwap32(0, 1, &crashHandlingInProgress) {
                try? report.write(toFile: String(cString: path), atomically: false, encoding: .utf8)
            }
        }
    }

    /// Sends a report left by the previous run, if any.
    public func uploadPendingReport() {
        guard let url = self.fileUrl, let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else {
            return
        }
        let parts = text.components(separatedBy: "\n--stack--\n")
        var fields: [String: String] = [:]
        for line in parts[0].components(separatedBy: "\n") {
            if let separator = line.firstIndex(of: "=") {
                fields[String(line[..<separator])] = String(line[line.index(after: separator)...])
            }
        }
        let stack = parts.count > 1 ? parts[1] : ""
        let happened = Int(fields["time"] ?? "") ?? 0
        // Stale reports (or ones the service keeps rejecting) aren't worth keeping around.
        if happened > 0 && Date().timeIntervalSince1970 - Double(happened) > 14 * 24 * 60 * 60 {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let body: [String: Any] = [
            "install_id": alkuGramInstallId,
            "build": fields["build"] ?? "",
            "version": fields["version"] ?? "",
            "os": fields["os"] ?? "",
            "device": fields["device"] ?? "",
            "kind": fields["kind"] ?? "",
            "reason": fields["reason"] ?? "",
            "stack": (fields["images"].map { "images=\($0)\n" } ?? "") + stack,
            "time": happened
        ]
        self.uploadDisposable.set(alkuGramServiceRequest("POST", "/v1/crash", body: body).start(next: { _ in
            try? FileManager.default.removeItem(at: url)
        }))
    }
}
