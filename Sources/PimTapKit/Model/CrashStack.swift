import Darwin
import Foundation

/// A short-lived projection of a macOS .ips file. Never persist the source report,
/// symbols, paths, absolute addresses, exception messages or process identifiers.
struct CrashStack: Sendable {
    static let limit = 3
    private static let frameLimit = 64
    private static let fileLimit = 4 * 1024 * 1024
    private let time: Date
    let text: String

    private struct Header: Decodable {
        let bug_type: String
        let bundleID: String?
        let slice_uuid: UUID?
        let timestamp: String?
    }

    private struct Report: Decodable {
        struct BundleInfo: Decodable {
            let CFBundleIdentifier: String
            let CFBundleVersion: String?
        }
        struct Exception: Decodable {
            let type: String?
            let signal: String?
        }
        struct Thread: Decodable {
            let triggered: Bool?
            let frames: [Frame]?
        }
        struct Frame: Decodable {
            let imageIndex: Int?
            let imageOffset: UInt64?
        }
        struct Image: Decodable {
            let name: String?
            let uuid: String?
            let arch: String?
            let size: UInt64?
        }
        let procName: String
        let bundleInfo: BundleInfo?
        let captureTime: String?
        let exception: Exception?
        let faultingThread: Int?
        let threads: [Thread]
        let lastExceptionBacktrace: [Frame]?
        let usedImages: [Image]
    }

    // Emit only known module names. In particular, an injected library name can
    // contain a user or product name. Only the main binary needs a UUID for atos.
    private static let systemImages: Set<String> = [
        "AppKit", "CoreFoundation", "Foundation", "SwiftUI", "SwiftUICore", "QuartzCore", "CoreGraphics",
        "HIToolbox", "dyld", "libswiftCore.dylib", "libswift_Concurrency.dylib", "libobjc.A.dylib",
        "libsystem_kernel.dylib", "libsystem_pthread.dylib", "libsystem_c.dylib", "libdispatch.dylib",
        "libsystem_malloc.dylib", "libc++abi.dylib", "libc++.1.dylib"
    ]

    private static func frames(_ frames: [Report.Frame], images: [Report.Image], main: Int) -> [String] {
        frames.prefix(frameLimit).enumerated().map { index, frame in
            guard let i = frame.imageIndex, images.indices.contains(i), let name = images[i].name,
                  i == main || systemImages.contains(name), let offset = frame.imageOffset,
                  let size = images[i].size, offset < size, offset <= UInt32.max else { return "#\(index) <omitted>" }
            return "#\(index) \(name) +0x\(String(offset, radix: 16))"
        }
    }

    private init?(data: Data, now: Date, dates: DateFormatter) {
        // Modern IPS crash reports have a one-line metadata object followed by
        // a separate, often multiline JSON object. Ignore hangs and resource logs.
        let decoder = JSONDecoder()
        guard let newline = data.firstIndex(of: 10), newline < 16384,
              let header = try? decoder.decode(Header.self, from: data[..<newline]), header.bug_type == "309",
              let report = try? decoder.decode(Report.self, from: data[(newline + 1)...]), report.procName == "PimTap" else { return nil }
        let ids = [header.bundleID, report.bundleInfo?.CFBundleIdentifier].compactMap { $0 }
        let triggered = report.threads.firstIndex(where: { $0.triggered == true })
        guard !ids.isEmpty, ids.allSatisfy({ $0 == "org.pimtap.app" }),
              let stamp = report.captureTime ?? header.timestamp, stamp.utf8.count <= 48,
              let time = dates.date(from: stamp), time <= now, now.timeIntervalSince(time) <= DiagnosticLog.lifetime,
              let main = report.usedImages.firstIndex(where: { $0.name == "PimTap" }),
              let uuid = report.usedImages[main].uuid.flatMap(UUID.init(uuidString:)), header.slice_uuid == nil || header.slice_uuid == uuid,
              let arch = report.usedImages[main].arch, ["arm64", "arm64e", "x86_64", "x86_64h"].contains(arch),
              let index = report.faultingThread ?? triggered, triggered == nil || triggered == index,
              report.threads.indices.contains(index), report.threads[index].triggered != false,
              let fault = report.threads[index].frames, !fault.isEmpty else { return nil }

        let crashed = Self.frames(fault, images: report.usedImages, main: main)
        let thrown = Self.frames(report.lastExceptionBacktrace ?? [], images: report.usedImages, main: main)
        guard (crashed + thrown).contains(where: { $0.contains(" +0x") }) else { return nil }
        var summary = "\(time.ISO8601Format(.init(includingFractionalSeconds: true))) CRASH PimTap arch=\(arch) imageUUID=\(uuid.uuidString)"
        if let build = report.bundleInfo?.CFBundleVersion.flatMap(UInt32.init) { summary += " build=\(build)" }
        if let type = report.exception?.type, ["EXC_BAD_ACCESS", "EXC_BAD_INSTRUCTION", "EXC_ARITHMETIC", "EXC_BREAKPOINT",
            "EXC_CRASH", "EXC_GUARD", "EXC_RESOURCE", "EXC_SOFTWARE"].contains(type) { summary += " exception=\(type)" }
        if let signal = report.exception?.signal, ["SIGABRT", "SIGSEGV", "SIGBUS", "SIGILL", "SIGFPE", "SIGTRAP",
            "SIGKILL", "SIGSYS", "SIGTERM", "SIGQUIT"].contains(signal) { summary += " signal=\(signal)" }
        var lines = [summary, "Crashed thread"] + crashed
        if !thrown.isEmpty { lines += ["Last exception backtrace"] + thrown }
        self.time = time
        text = lines.joined(separator: "\n")
    }

    static func recent(in directory: URL, now: Date) -> [CrashStack] {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        let manager = FileManager.default
        var candidates = [URL]()
        for folder in [directory, directory.appendingPathComponent("Retired", isDirectory: true)] {
            guard folder.isFileURL, folder.localPath == folder.resolvingSymlinksInPath().localPath,
                  let names = try? manager.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names where name.wholeMatch(of: /PimTap-[0-9][0-9.-]*\.ips/) != nil {
                candidates.append(folder.appendingPathComponent(name, isDirectory: false))
            }
        }
        // Standard names sort by local timestamp. Bound I/O even after a crash loop,
        // and use the captured time, never mtime, to enforce the retention window.
        var stacks = [CrashStack]()
        for url in candidates.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(12) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
                  let data = try? SharedPreferences.readBytes(url, maxBytes: fileLimit),
                  let stack = CrashStack(data: data, now: now, dates: dates),
                  !stacks.contains(where: { $0.text == stack.text }) else { continue }
            stacks.append(stack)
        }
        return Array(stacks.sorted { $0.time > $1.time }.prefix(limit))
    }
}
