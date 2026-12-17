import Foundation
import OSLog
import MetricKit
import Darwin

private nonisolated(unsafe) var veritasCrashPathCStr: UnsafeMutablePointer<CChar>?
private nonisolated(unsafe) var veritasAltStackBuffer: UnsafeMutableRawPointer?

// Best-effort async-signal-safe backtrace capture. `backtrace` / `backtrace_symbols_fd` are looked
// up with `dlsym` at handler-install time (the same pattern already used for `sigaction`) so this
// compiles without importing `execinfo.h`, and the frame buffer is pre-allocated so the handler
// itself never allocates.
private let veritasBacktraceMaxFrames = 128
private nonisolated(unsafe) var veritasBacktraceBuffer: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
private nonisolated(unsafe) var veritasBacktraceFn: (@convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>?, Int32) -> Int32)?
private nonisolated(unsafe) var veritasBacktraceSymbolsFdFn: (@convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>?, Int32, Int32) -> Void)?

private func veritasSignalHandler(_ sig: Int32) {
    if let path = veritasCrashPathCStr {
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_APPEND, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)
        if fd >= 0 {
            let banner: StaticString = "\n[FATAL SIGNAL] Process received termination signal ("
            _ = banner.withUTF8Buffer { buf in
                Darwin.write(fd, buf.baseAddress, buf.count)
            }
            // Write ASCII digits of signal number async-signal-safely
            var num = sig < 0 ? -sig : sig
            var digits: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
            var idx = digits.count
            if num == 0 {
                idx -= 1
                digits[idx] = 48
            } else {
                while num > 0 && idx > 0 {
                    idx -= 1
                    digits[idx] = UInt8(48 + (num % 10))
                    num /= 10
                }
            }
            digits.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    _ = Darwin.write(fd, base + idx, digits.count - idx)
                }
            }
            let suffix: StaticString = ")\nCheck iPad Settings > Privacy & Security > Analytics & Improvements for full IPS trace if needed.\n"
            _ = suffix.withUTF8Buffer { buf in
                Darwin.write(fd, buf.baseAddress, buf.count)
            }

            // Best-effort backtrace of the faulting thread. `backtrace_symbols_fd` writes
            // directly to the descriptor without allocating, which is the only symbolication
            // path safe enough to run inside a signal handler.
            if let buffer = veritasBacktraceBuffer, let backtraceFn = veritasBacktraceFn {
                let frames = backtraceFn(buffer, 128)
                let header: StaticString = "=== BACKTRACE (best effort) ===\n"
                _ = header.withUTF8Buffer { buf in
                    Darwin.write(fd, buf.baseAddress, buf.count)
                }
                if frames > 0, let symbolsFd = veritasBacktraceSymbolsFdFn {
                    symbolsFd(buffer, frames, fd)
                } else {
                    let unavailable: StaticString = "(backtrace unavailable: 0 frames or no symbolizer)\n"
                    _ = unavailable.withUTF8Buffer { buf in
                        Darwin.write(fd, buf.baseAddress, buf.count)
                    }
                }
            }

            Darwin.close(fd)
        }
    }
    Darwin.signal(sig, SIG_DFL)
    Darwin.raise(sig)
}

/// Offline, thread-safe application & crash diagnostics logger for Veritas.
/// Writes bounded persistent logs directly inside the iPadOS Files-visible app folder:
/// `Documents/Logs/Veritas-AppLog.txt` (`On My iPad -> Veritas -> Logs -> Veritas-AppLog.txt`)
/// so users can share it like any document even if the app crashes at startup.
public final class AppLogManager: @unchecked Sendable {
    public enum Level: String, Sendable {
        case info = "INFO"
        case warning = "WARN"
        case error = "ERROR"
        case crash = "CRASH"
    }

    public static let shared = AppLogManager()
    public static let buildCommitTag = "os-commit-C"

    /// Human-readable build label, e.g. `"1.B.3 (42)"`.
    ///
    /// CI injects `VeritasVersionLabel` into `Info.plist` (`1.B.<n>` on the `BugFixes` branch),
    /// while `CFBundleShortVersionString` / `CFBundleVersion` stay strictly numeric for
    /// SideStore / LiveContainer. Local Xcode builds without the label fall back to the
    /// numeric short version string.
    public static var formattedAppVersion: String {
        let info = Bundle.main.infoDictionary
        let displayLabel = ((info?["VeritasVersionLabel"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortVersion = ((info?["CFBundleShortVersionString"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let buildNumber = ((info?["CFBundleVersion"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let label: String
        if !displayLabel.isEmpty {
            label = displayLabel
        } else if !shortVersion.isEmpty {
            label = shortVersion
        } else {
            label = "1.0.0"
        }
        return "\(label) (\(buildNumber.isEmpty ? "1" : buildNumber))"
    }

    private let osLogger = Logger(subsystem: "com.veritas.notes", category: "VeritasApp")
    private let queue = DispatchQueue(label: "com.veritas.applog.serial")
    private let isoFormatter: ISO8601DateFormatter
    private let isoFormatterLock = NSLock()

    private let logsDirectory: URL
    public let logFileURL: URL
    public let crashFileURL: URL
    public let crashHistoryURL: URL

    private var handlersInstalled = false
    private let crashStateLock = NSLock()
    private var storedHasPreviousCrashReport = false
    private var storedPreviousCrashSummary: String?

    /// Thread-safe read of the recovered-crash flag (`clearLogs()` may write concurrently).
    public var hasPreviousCrashReport: Bool {
        crashStateLock.lock()
        defer { crashStateLock.unlock() }
        return storedHasPreviousCrashReport
    }

    /// Thread-safe snapshot of the last recovered crash report, if any.
    public var previousCrashSummary: String? {
        crashStateLock.lock()
        defer { crashStateLock.unlock() }
        return storedPreviousCrashSummary
    }

    private func setCrashReportState(hasReport: Bool, summary: String?) {
        crashStateLock.lock()
        storedHasPreviousCrashReport = hasReport
        storedPreviousCrashSummary = summary
        crashStateLock.unlock()
    }

    private let maxLogBytes = 1_500_000
    private let maxCrashHistoryBytes = 250_000
    private var approxLogBytes = 0

    private func formattedTimestamp(_ date: Date = Date()) -> String {
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        return isoFormatter.string(from: date)
    }

    private init() {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.isoFormatter = fmt

        // Saved inside iPadOS Files-visible app Documents/Logs folder (`UIFileSharingEnabled = true`)
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.logsDirectory = docsDir.appendingPathComponent("Logs", isDirectory: true)
        self.logFileURL = logsDirectory.appendingPathComponent("Veritas-AppLog.txt")
        self.crashFileURL = logsDirectory.appendingPathComponent("Veritas-Crash-Last.txt")
        self.crashHistoryURL = logsDirectory.appendingPathComponent("Veritas-Crash-History.txt")

        try? FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
           let size = attrs[.size] as? Int {
            approxLogBytes = size
        }
        rotateIfOversized()
        ingestPreviousCrashIfAny()
    }

    /// Installs Objective-C exception & POSIX signal crash hooks and records startup environment info.
    public func installCrashHandlersAndLogLaunch() {
        queue.sync {
            guard !handlersInstalled else { return }
            handlersInstalled = true

            if veritasCrashPathCStr == nil {
                veritasCrashPathCStr = strdup(crashFileURL.path)
            }

            NSSetUncaughtExceptionHandler { exception in
                let reason = exception.reason ?? "Unknown reason"
                let stack = exception.callStackSymbols.joined(separator: "\n")
                let text = """
                [UNCAUGHT EXCEPTION] \(Date())
                Name: \(exception.name.rawValue)
                Reason: \(reason)
                Stack Trace:
                \(stack)

                """
                if let cstr = veritasCrashPathCStr {
                    let path = String(cString: cstr)
                    let url = URL(fileURLWithPath: path)
                    if let data = text.data(using: .utf8) {
                        try? data.write(to: url, options: .atomic)
                    }
                }
            }

            if veritasAltStackBuffer == nil {
                let stackSize = max(Int(SIGSTKSZ), 65_536)
                let mem = UnsafeMutableRawPointer.allocate(byteCount: stackSize, alignment: 16)
                veritasAltStackBuffer = mem
                var ss = stack_t(ss_sp: mem, ss_size: stackSize, ss_flags: 0)
                _ = Darwin.sigaltstack(&ss, nil)
            }

            // Resolve + pre-allocate the async-signal-safe backtrace machinery once, here, so the
            // signal handler never has to allocate or link against `execinfo.h`.
            if veritasBacktraceBuffer == nil {
                let buf = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: veritasBacktraceMaxFrames)
                buf.initialize(repeating: nil, count: veritasBacktraceMaxFrames)
                veritasBacktraceBuffer = buf
            }
            if veritasBacktraceFn == nil,
               let sym = Darwin.dlsym(UnsafeMutableRawPointer(bitPattern: -2), "backtrace") {
                veritasBacktraceFn = unsafeBitCast(
                    sym,
                    to: (@convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>?, Int32) -> Int32).self
                )
            }
            if veritasBacktraceSymbolsFdFn == nil,
               let sym = Darwin.dlsym(UnsafeMutableRawPointer(bitPattern: -2), "backtrace_symbols_fd") {
                veritasBacktraceSymbolsFdFn = unsafeBitCast(
                    sym,
                    to: (@convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>?, Int32, Int32) -> Void).self
                )
            }

            typealias CSigactionFn = @convention(c) (Int32, UnsafePointer<sigaction>?, UnsafeMutablePointer<sigaction>?) -> Int32
            let sigactionSym = Darwin.dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sigaction")
            let sigactionFn: CSigactionFn? = sigactionSym.map { unsafeBitCast($0, to: CSigactionFn.self) }

            let actPtr = UnsafeMutablePointer<sigaction>.allocate(capacity: 1)
            defer { actPtr.deallocate() }
            memset(actPtr, 0, MemoryLayout<sigaction>.stride)
            actPtr.pointee.__sigaction_u.__sa_handler = veritasSignalHandler
            actPtr.pointee.sa_flags = SA_ONSTACK | SA_RESETHAND

            for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE] {
                if let sigactionFn, sigactionFn(sig, actPtr, nil) == 0 {
                    continue
                }
                Darwin.signal(sig, veritasSignalHandler)
            }
        }

        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let machine = hardwareModelIdentifier()
        log(.info, category: "APP", "Launch Veritas \(AppLogManager.formattedAppVersion) on \(machine), OS: \(osVersion)")
    }

    public func log(_ level: Level = .info, category: String, _ message: String) {
        let timestamp = formattedTimestamp()
        let line = "[\(timestamp)] [\(level.rawValue)] [\(category)] \(message)\n"

        switch level {
        case .info:
            osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
        case .warning:
            osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
        case .error, .crash:
            osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
        }

        queue.async { [weak self] in
            guard let self, let data = line.data(using: .utf8) else { return }
            self.appendDataToLog(data)
        }
    }

    public func logSync(_ level: Level = .info, category: String, _ message: String) {
        let timestamp = formattedTimestamp()
        let line = "[\(timestamp)] [\(level.rawValue)] [\(category)] \(message)\n"

        switch level {
        case .info:
            osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
        case .warning:
            osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
        case .error, .crash:
            osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
        }

        queue.sync {
            guard let data = line.data(using: .utf8) else { return }
            self.appendDataToLog(data)
        }
    }

    public func recentLogText(maxLines: Int = 220) -> String {
        queue.sync {
            let content = (try? String(contentsOf: logFileURL, encoding: .utf8)) ?? ""
            var lines = content.components(separatedBy: .newlines)
            if lines.count > maxLines {
                lines = Array(lines.suffix(maxLines))
            }
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                return "No log entries recorded yet."
            }
            return body
        }
    }

    public func exportCombinedReportFile() -> URL? {
        queue.sync {
            let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
            let machine = hardwareModelIdentifier()
            let numericVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
            let buildNum = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"

            var parts: [String] = []
            parts.append("=== VERITAS DIAGNOSTICS REPORT ===")
            parts.append("Generated: \(formattedTimestamp())")
            parts.append("App Version: \(AppLogManager.formattedAppVersion)")
            parts.append("Bundle Version: \(numericVersion) (\(buildNum))")
            parts.append("Device Model: \(machine)")
            parts.append("OS Version: \(osVersion)")
            parts.append("")

            if let crash = previousCrashSummary, !crash.isEmpty {
                parts.append("=== PREVIOUS SESSION CRASH REPORT ===")
                parts.append(crash)
                parts.append("")
            }

            if let activeCrash = try? String(contentsOf: crashFileURL, encoding: .utf8),
               !activeCrash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append("=== RAW CRASH BUFFER ===")
                parts.append(activeCrash)
                parts.append("")
            }

            let sessionText = (try? String(contentsOf: logFileURL, encoding: .utf8)) ?? "(empty)"
            parts.append("=== APPLICATION LOG ===")
            parts.append(sessionText)

            let combined = parts.joined(separator: "\n")
            let exportURL = logsDirectory.appendingPathComponent("Veritas-Diagnostics-Report.txt")
            do {
                try combined.write(to: exportURL, atomically: true, encoding: .utf8)
                return exportURL
            } catch {
                return nil
            }
        }
    }

    public func clearLogs() {
        queue.sync {
            try? "".write(to: logFileURL, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: crashFileURL)
            try? FileManager.default.removeItem(at: crashHistoryURL)
            approxLogBytes = 0
            setCrashReportState(hasReport: false, summary: nil)
        }
        log(.info, category: "APP", "Logs cleared by user.")
    }

    // MARK: - Internal Storage

    private func ingestPreviousCrashIfAny() {
        guard FileManager.default.fileExists(atPath: crashFileURL.path),
              let raw = try? String(contentsOf: crashFileURL, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        setCrashReportState(hasReport: true, summary: raw)

        let header = "\n[PREVIOUS CRASH RECOVERED AT STARTUP]\n\(raw)\n"
        if let data = header.data(using: .utf8) {
            appendDataToLog(data)
            if FileManager.default.fileExists(atPath: crashHistoryURL.path),
               let handle = try? FileHandle(forWritingTo: crashHistoryURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: crashHistoryURL, options: .atomic)
            }
            trimUTF8FileIfNeeded(at: crashHistoryURL, maxBytes: maxCrashHistoryBytes)
        }
        try? FileManager.default.removeItem(at: crashFileURL)
    }

    private func appendDataToLog(_ data: Data) {
        if !FileManager.default.fileExists(atPath: logFileURL.path) {
            try? data.write(to: logFileURL, options: .atomic)
            approxLogBytes = data.count
            return
        }
        if let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                approxLogBytes += data.count
            } catch {
                // Ignore transient disk write failures
            }
        }
        if approxLogBytes > maxLogBytes {
            rotateIfOversized()
        }
    }

    private func rotateIfOversized() {
        let updatedSize = trimUTF8FileIfNeeded(at: logFileURL, maxBytes: maxLogBytes)
        if let updatedSize {
            approxLogBytes = updatedSize
        }
    }

    @discardableResult
    private func trimUTF8FileIfNeeded(at url: URL, maxBytes: Int) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int else {
            return nil
        }
        guard size > maxBytes,
              let data = try? Data(contentsOf: url) else {
            return size
        }
        let keepCount = maxBytes / 2
        let tail = data.suffix(keepCount)
        let rewritten: Data
        // Slicing raw bytes can split a multi-byte UTF-8 scalar; start strictly
        // after the first newline (0x0A) so the file stays decodable as UTF-8.
        if let newlineIndex = tail.firstIndex(of: 0x0A) {
            rewritten = Data(tail[tail.index(after: newlineIndex)...])
        } else {
            let text = String(decoding: tail, as: UTF8.self)
            rewritten = Data(text.utf8)
        }
        if (try? rewritten.write(to: url, options: .atomic)) != nil {
            return rewritten.count
        }
        return size
    }

    private func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
    }

    fileprivate func saveMetricKitDiagnosticJSON(_ data: Data) {
        let diagURL = logsDirectory.appendingPathComponent("Veritas-MetricKit-LastDiag.json")
        queue.async {
            try? data.write(to: diagURL, options: .atomic)
        }
    }
}

/// Baseline runtime observability (`MXMetricManager` crash/hang payloads + `OSSignposter` intervals).
public final class VeritasTelemetry: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    public static let shared = VeritasTelemetry()
    public let signposter = OSSignposter(subsystem: "com.veritas.notes", category: "Performance")

    private let lock = NSLock()
    private var started = false
    private var launchState: OSSignpostIntervalState?

    private override init() {
        super.init()
    }

    public func start() {
        lock.lock()
        let shouldSubscribe = !started
        if !started {
            started = true
        }
        if launchState == nil {
            launchState = signposter.beginInterval("AppLaunch")
        }
        lock.unlock()

        if shouldSubscribe {
            MXMetricManager.shared.add(self)
        }
    }

    public func markLaunchInteractive() {
        lock.lock()
        let state = launchState
        launchState = nil
        lock.unlock()
        if let state {
            signposter.endInterval("AppLaunch", state)
        }
    }

    public func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            let bytes = payload.jsonRepresentation().count
            AppLogManager.shared.log(
                .info,
                category: "METRICKIT",
                "Received MXMetricPayload v=\(payload.latestApplicationVersion) bytes=\(bytes)"
            )
        }
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let crashes = payload.crashDiagnostics?.count ?? 0
            let hangs = payload.hangDiagnostics?.count ?? 0
            let cpuEx = payload.cpuExceptionDiagnostics?.count ?? 0
            let diskEx = payload.diskWriteExceptionDiagnostics?.count ?? 0
            let json = payload.jsonRepresentation()
            if crashes + hangs + cpuEx + diskEx > 0 {
                AppLogManager.shared.saveMetricKitDiagnosticJSON(json)
            }
            AppLogManager.shared.log(
                (crashes + hangs) > 0 ? .warning : .info,
                category: "METRICKIT",
                "Received MXDiagnosticPayload crashes=\(crashes) hangs=\(hangs) cpu=\(cpuEx) disk=\(diskEx) bytes=\(json.count)"
            )
        }
    }
}
