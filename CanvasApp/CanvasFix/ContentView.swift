import SwiftUI

struct ContentView: View {
    @State private var path = GraphicsPlist.preferencesPath
    @State private var rawText = ""
    @State private var snapshot: CanvasSnapshot?
    @State private var log: [String] = []
    @State private var prepared = false

    var body: some View {
        NavigationStack {
            Form {
                Section("File") {
                    TextField("Path", text: $path)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Menu("Known paths") {
                        Button("Preferences") { path = GraphicsPlist.preferencesPath }
                        Button("Managed Preferences") { path = GraphicsPlist.managedPath }
                    }

                    Button("Reload") { reload() }
                }

                Section("Status") {
                    LabeledContent("Exists", value: snapshot?.exists == true ? "yes" : "no")
                    LabeledContent("Readable", value: snapshot?.readable == true ? "yes" : "no")
                    LabeledContent("Writable", value: snapshot?.writable == true ? "yes" : "no")
                    LabeledContent("Size", value: "\(snapshot?.size ?? 0) bytes")
                    LabeledContent("Format", value: snapshot?.isBinary == true ? "binary" : "xml")
                    LabeledContent("PoC symbols", value: EscapeBridge.linked.isEmpty ? "none" : EscapeBridge.linked.joined(separator: ", "))

                    if let message = snapshot?.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button("Grant access via linked PoC") { grant() }
                }

                Section {
                    TextEditor(text: $rawText)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 340)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Menu("Canvas preset") {
                        ForEach(GraphicsPlist.presets, id: \.name) { preset in
                            Button("\(preset.name) — \(preset.width)x\(preset.height)") {
                                applyPreset(preset)
                            }
                        }
                    }

                    Button("Save text") { save() }
                } header: {
                    Text("Plist")
                } footer: {
                    if snapshot?.isBinary == true {
                        Text("This file is a binary plist, so the text above is a converted XML copy. Saving writes XML, which plist readers still accept.")
                    } else {
                        Text("The text is written back exactly as shown, after a plist sanity check.")
                    }
                }

                Section("Log") {
                    if log.isEmpty {
                        Text("Nothing yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(log.indices, id: \.self) { index in
                            Text(log[index])
                                .font(.system(.caption2, design: .monospaced))
                        }
                    }
                    Button("Clear log") { log.removeAll() }
                }
            }
            .navigationTitle("CanvasFix")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { start() }
        }
    }

    // MARK: - Actions

    /// Launch order: escape the sandbox on the containing directory first, then
    /// read the plist through it. Runs once per app launch, not on every redraw.
    private func start() {
        guard !prepared else {
            reload()
            return
        }
        prepared = true
        prepareAccess()
    }

    private func prepareAccess() {
        guard let directory = GraphicsPlist.warmUpDirectory(for: path) else {
            reload()
            return
        }

        append(["launch: escape on \(directory)"])

        // Off the main thread: the fid route's inode sweep can take seconds.
        DispatchQueue.global(qos: .userInitiated).async {
            let lines = EscapeBridge.grant(path: directory, force: true)
            DispatchQueue.main.async {
                self.append(lines)
                self.reload()
            }
        }
    }

    private func reload() {
        let loaded = GraphicsPlist.load(path: path)
        snapshot = loaded
        rawText = loaded.rawText ?? ""

        var lines = loaded.warmUp
        lines.append("load \(path)")
        lines.append("exists=\(loaded.exists) readable=\(loaded.readable) writable=\(loaded.writable) size=\(loaded.size)")
        if let width = loaded.width, let height = loaded.height {
            lines.append("canvas \(loaded.widthKey)=\(width) \(loaded.heightKey)=\(height)")
        }
        if let message = loaded.message {
            lines.append(message)
        }
        append(lines)
    }

    private func grant() {
        append(["grant:"])
        append(EscapeBridge.grant(path: path))
        let loaded = GraphicsPlist.load(path: path)
        snapshot = loaded
        if loaded.rawText != nil && rawText.isEmpty {
            rawText = loaded.rawText ?? ""
        }
        append(["after grant: readable=\(loaded.readable) writable=\(loaded.writable)"])
    }

    private func applyPreset(_ preset: CanvasPreset) {
        do {
            rawText = try GraphicsPlist.textBySettingCanvas(width: preset.width, height: preset.height, text: rawText)
            append(["canvas set in text to \(preset.width)x\(preset.height) — press Save text to write it"])
        } catch {
            append(["preset failed: \(error.localizedDescription)"])
        }
    }

    private func save() {
        do {
            let result = try GraphicsPlist.saveText(rawText, path: path)
            append(result.warmUp)
            append(["wrote text (\(rawText.count) chars)"])
            if !result.backups.isEmpty {
                append(["backup: " + result.backups.joined(separator: ", ")])
            }
            let loaded = GraphicsPlist.load(path: path)
            snapshot = loaded
            if let width = loaded.width, let height = loaded.height {
                append(["read back: \(loaded.widthKey)=\(width) \(loaded.heightKey)=\(height)"])
            } else {
                append(["read back: canvas values unavailable - \(loaded.message ?? "no message")"])
            }
            append(["reboot, then reopen this app: unchanged values mean the write did not survive"])
        } catch {
            append(["save failed: \(error.localizedDescription)"])
        }
    }

    private func append(_ lines: [String]) {
        log.append(contentsOf: lines)
        if log.count > 300 {
            log.removeFirst(log.count - 300)
        }
    }
}
