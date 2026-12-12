import Foundation
import Darwin

/// Optional runtime hooks into the sandbox-escape PoCs (hotd0g / blobswap).
///
/// This app contains no exploit code of its own. It looks the PoC entry points up
/// with dlsym at runtime, so it builds and runs even when they are not linked in.
/// Once you add either PoC's sources to this target (see README), the same binary
/// starts finding `hd_grant` / `hd_fid_grant` / `bs_grant` and the
/// "Grant access" button can hand the app a sandbox extension for the plist path.
enum EscapeBridge {

    /// Entry points we know how to call, and which are actually present in the binary.
    static var linked: [String] {
        candidateSymbols.filter { symbol($0) != nil }
    }

    static var isAvailable: Bool { !linked.isEmpty }

    private static let candidateSymbols = [
        "hd_connect",
        "hd_grant",
        "hd_fid_grant",
        "hd_photos_grant",
        "bs_grant",
    ]

    // MARK: - Symbol plumbing

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? {
        // RTLD_DEFAULT
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }

    private typealias ObjCNoArgFn = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias ObjCPathFn = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    private typealias CPathFn = @convention(c) (UnsafePointer<CChar>) -> Void

    /// Asks whichever PoC is linked in for access to `path`, then reports what
    /// POSIX says about the result. Safe to call repeatedly.
    ///
    /// Order matters for hotd0g: `hd_grant` is the plain bookmark route, and it is
    /// what bootstraps the carrier bookmark that `hd_fid_grant` / `hd_photos_grant`
    /// need, so those two are only tried after it, and only while access is missing.
    /// `force` skips that shortcut and calls every route, which is what the launch
    /// escape on a directory does.
    static func grant(path: String, force: Bool = false) -> [String] {
        var log: [String] = []

        guard isAvailable else {
            return ["No PoC symbols found in this build. Add hotd0g's Hotd0gShim.m or blobswap's exploit sources to the target first."]
        }

        let nsPath = NSString(string: path)
        let object = Unmanaged.passUnretained(nsPath).toOpaque()

        if let raw = symbol("hd_connect") {
            let fn = unsafeBitCast(raw, to: ObjCNoArgFn.self)
            _ = fn()
            log.append("hd_connect()")
        }

        for name in ["hd_grant", "hd_fid_grant", "hd_photos_grant"] {
            if !force && canRead(path) && canWrite(path) { break }
            guard let raw = symbol(name) else { continue }
            log.append("\(name) -> \(describePathCall(raw, object))")
        }

        if let raw = symbol("bs_grant") {
            let fn = unsafeBitCast(raw, to: CPathFn.self)
            path.withCString { fn($0) }
            log.append("bs_grant(path)")
        }

        log.append(contentsOf: statusLines(for: path))
        return log
    }

    /// Calls a `NSDictionary *(NSString *)` entry point and flattens the fields that
    /// say why a grant did or did not land.
    private static func describePathCall(_ raw: UnsafeMutableRawPointer, _ object: UnsafeMutableRawPointer?) -> String {
        let fn = unsafeBitCast(raw, to: ObjCPathFn.self)
        guard let result = fn(object) else { return "(no result)" }

        let dictionary = Unmanaged<NSDictionary>.fromOpaque(result).takeUnretainedValue()
        let fields = ["ok", "stage", "error", "detail", "tokenClass", "handle",
                      "gainedAccess", "resolvedPath", "resolved", "writable"]

        var parts: [String] = []
        for key in fields {
            guard let value = dictionary.object(forKey: key) else { continue }
            parts.append("\(key)=\(value)")
        }
        return parts.isEmpty ? "(empty dictionary)" : parts.joined(separator: " ")
    }

    static func statusLines(for path: String) -> [String] {
        var out: [String] = []
        out.append("readable: \(canRead(path) ? "yes" : "no")")
        out.append("writable: \(canWrite(path) ? "yes" : "no")")
        if let err = accessError(path, R_OK) {
            out.append("R_OK -> \(err)")
        }
        return out
    }

    // MARK: - POSIX checks

    static func exists(_ path: String) -> Bool {
        path.withCString { access($0, F_OK) } == 0
    }

    static func canRead(_ path: String) -> Bool {
        path.withCString { access($0, R_OK) } == 0
    }

    static func canWrite(_ path: String) -> Bool {
        path.withCString { access($0, W_OK) } == 0
    }

    static func accessError(_ path: String, _ mode: Int32) -> String? {
        errno = 0
        let result = path.withCString { access($0, mode) }
        if result == 0 { return nil }
        let code = errno
        return "errno \(code): \(String(cString: strerror(code)))"
    }
}
