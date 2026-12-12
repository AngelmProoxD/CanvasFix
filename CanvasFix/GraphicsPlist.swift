import Foundation

struct CanvasPreset {
    let name: String
    let width: Int
    let height: Int
}

struct CanvasSnapshot {
    var path: String
    var exists = false
    var readable = false
    var writable = false
    var size = 0
    var isBinary = false
    var rawText: String?
    var width: Int?
    var height: Int?
    var widthKey = "canvas_width"
    var heightKey = "canvas_height"
    var message: String?
    /// Log lines from the directory read attempt that runs before the file is touched.
    var warmUp: [String] = []
}

enum PlistError: LocalizedError {
    case badDimensions
    case notAPlist
    case encoding

    var errorDescription: String? {
        switch self {
        case .badDimensions: return "Width and height must be whole numbers."
        case .notAPlist: return "That text is not a valid plist, so it was not written."
        case .encoding: return "Could not encode the text as UTF-8."
        }
    }
}

enum GraphicsPlist {
    static let preferencesPath = "/private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist"
    static let managedPath = "/var/Managed Preferences/mobile/com.apple.iokit.IOMobileGraphicsFamily.plist"

    static let presets: [CanvasPreset] = [
        CanvasPreset(name: "iPhone 14 Pro / 15 Pro", width: 1179, height: 2556),
        CanvasPreset(name: "iPhone 14 Pro Max / 15 Pro Max", width: 1290, height: 2796),
        CanvasPreset(name: "iPhone 16 Pro", width: 1206, height: 2622),
        CanvasPreset(name: "iPhone 13 / 14 / 16e", width: 1170, height: 2532),
        CanvasPreset(name: "iPhone X / 11 Pro", width: 1125, height: 2436),
    ]

    struct SaveResult {
        var backups: [String]
        var warmUp: [String] = []
    }

    // MARK: - Warm-up

    /// The directory that gets a read attempt before `path` itself.
    ///
    /// On device, the file only becomes reachable after the app has tried to read
    /// the containing directory (written without a trailing slash). `/private/var/mobile/Library`
    /// is the directory that was found to work, so it is used for anything below it.
    static func warmUpDirectory(for path: String) -> String? {
        let library = "/private/var/mobile/Library"
        let libraryAlias = "/var/mobile/Library"
        let managed = "/var/Managed Preferences/mobile"

        if path.hasPrefix(library + "/") { return library }
        if path.hasPrefix(libraryAlias + "/") { return libraryAlias }
        if path.hasPrefix(managed + "/") { return managed }
        if path == library || path == libraryAlias || path == managed { return nil }

        let parent = (path as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != path, parent != "/" else { return nil }
        return parent
    }

    /// Reads a directory using the same calls `load` uses for a file, and reports
    /// what each one said. Never throws: a directory is expected to fail the open.
    static func readAttempt(at directory: String) -> [String] {
        var lines = ["warm-up: read \(directory)"]

        let exists = EscapeBridge.exists(directory)
        let readable = EscapeBridge.canRead(directory)
        let writable = EscapeBridge.canWrite(directory)
        lines.append("  exists=\(exists) readable=\(readable) writable=\(writable)")

        if let error = EscapeBridge.accessError(directory, R_OK) {
            lines.append("  R_OK -> \(error)")
        }

        if let opened = (try? Data(contentsOf: URL(fileURLWithPath: directory)))?.count {
            lines.append("  open: \(opened) bytes")
        } else {
            lines.append("  open: failed (a directory is expected to fail here)")
        }

        return lines
    }

    // MARK: - Read

    static func load(path: String) -> CanvasSnapshot {
        var snapshot = CanvasSnapshot(path: path)

        if let directory = warmUpDirectory(for: path) {
            snapshot.warmUp = readAttempt(at: directory)
        }

        snapshot.exists = EscapeBridge.exists(path)
        snapshot.readable = EscapeBridge.canRead(path)
        snapshot.writable = EscapeBridge.canWrite(path)

        // Try the open even when access() says no: once a sandbox extension is in
        // place the two can disagree, and the open is what actually matters.
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            if !snapshot.exists {
                snapshot.message = "Not found. A sandboxed build reports this for paths it cannot see, too."
            } else if !snapshot.readable {
                snapshot.message = "Not readable from this process. Grant access first, or install the app unsandboxed."
            } else {
                snapshot.message = "Opening the file failed even though access() said it was readable."
            }
            return snapshot
        }

        snapshot.size = data.count
        snapshot.isBinary = isBinaryPlist(data)

        if snapshot.isBinary {
            snapshot.rawText = xmlText(for: data)
        } else {
            snapshot.rawText = String(data: data, encoding: .utf8)
        }

        if let dict = dictionary(from: data) {
            if let found = find(in: dict, names: ["canvas_width", "CanvasWidth"]) {
                snapshot.widthKey = found.0
                snapshot.width = found.1
            }
            if let found = find(in: dict, names: ["canvas_height", "CanvasHeight"]) {
                snapshot.heightKey = found.0
                snapshot.height = found.1
            }
        } else if snapshot.rawText != nil {
            snapshot.message = "Could not parse this file as a plist."
        }

        return snapshot
    }

    // MARK: - Write

    /// Writes exactly `text`, after checking it still parses as a plist.
    static func saveText(_ text: String, path: String) throws -> SaveResult {
        guard let data = text.data(using: .utf8) else { throw PlistError.encoding }

        var scratchFormat = PropertyListSerialization.PropertyListFormat.xml
        guard (try? PropertyListSerialization.propertyList(from: data,
                                                           options: PropertyListSerialization.ReadOptions(),
                                                           format: &scratchFormat)) != nil else {
            throw PlistError.notAPlist
        }

        let url = URL(fileURLWithPath: path)
        var warm: [String] = []
        if let directory = warmUpDirectory(for: path) {
            warm = readAttempt(at: directory)
        }

        var backups: [String] = []
        if let original = try? Data(contentsOf: url), !original.isEmpty {
            backups = writeBackups(original, for: path)
        }
        try write(data, to: url)
        return SaveResult(backups: backups, warmUp: warm)
    }

    /// Rewrites the text so its canvas keys carry these values. Used by the preset
    /// menu, so presets edit the text and never touch the file themselves.
    static func textBySettingCanvas(width: Int, height: Int, text: String) throws -> String {
        guard width > 0, height > 0 else { throw PlistError.badDimensions }

        var dict: [String: Any] = [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard let data = text.data(using: .utf8),
                  let parsed = dictionary(from: data) else {
                throw PlistError.notAPlist
            }
            dict = parsed
        }

        let widthKey = dict["CanvasWidth"] != nil ? "CanvasWidth" : "canvas_width"
        let heightKey = dict["CanvasHeight"] != nil ? "CanvasHeight" : "canvas_height"
        dict[widthKey] = width
        dict[heightKey] = height

        let data = try PropertyListSerialization.data(fromPropertyList: dict,
                                                      format: .xml,
                                                      options: PropertyListSerialization.WriteOptions())
        guard let out = String(data: data, encoding: .utf8) else { throw PlistError.encoding }
        return out
    }

    // MARK: - Helpers

    private static func dictionary(from data: Data) -> [String: Any]? {
        var scratchFormat = PropertyListSerialization.PropertyListFormat.xml
        guard let object = try? PropertyListSerialization.propertyList(from: data,
                                                                      options: PropertyListSerialization.ReadOptions(),
                                                                      format: &scratchFormat) else {
            return nil
        }
        return object as? [String: Any]
    }

    private static func xmlText(for data: Data) -> String? {
        var scratchFormat = PropertyListSerialization.PropertyListFormat.xml
        guard let object = try? PropertyListSerialization.propertyList(from: data,
                                                                      options: PropertyListSerialization.ReadOptions(),
                                                                      format: &scratchFormat) else {
            return nil
        }
        guard let out = try? PropertyListSerialization.data(fromPropertyList: object,
                                                            format: .xml,
                                                            options: PropertyListSerialization.WriteOptions()) else {
            return nil
        }
        return String(data: out, encoding: .utf8)
    }

    private static func find(in dict: [String: Any], names: [String]) -> (String, Int)? {
        for name in names {
            if let value = intValue(dict[name]) {
                return (name, value)
            }
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let number = any as? NSNumber { return number.intValue }
        if let text = any as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func isBinaryPlist(_ data: Data) -> Bool {
        data.starts(with: Array("bplist00".utf8))
    }

    private static func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            // .atomic needs a writable parent directory for its scratch file;
            // fall back to an in-place write for a prefs file in a read-only dir.
            try data.write(to: url)
        }
    }

    private static func writeBackups(_ data: Data, for path: String) -> [String] {
        var made: [String] = []
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")

        let sibling = "\(path).bak-\(stamp)"
        if (try? data.write(to: URL(fileURLWithPath: sibling))) != nil {
            made.append(sibling)
        }
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let copy = documents.appendingPathComponent("\(stamp)-IOMobileGraphicsFamily.plist")
            if (try? data.write(to: copy)) != nil {
                made.append(copy.path)
            }
        }
        return made
    }
}
