import OwrxKit
import SwiftUI
import UniformTypeIdentifiers

private struct Draft: Identifiable {
    var id: UUID
    var name: String
    var frequency: String
    var mode: OwrxMode?

    init(_ preset: Preset) {
        id = preset.id; name = preset.name; mode = preset.mode
        frequency = FrequencyText.mhz(preset.frequencyHz)
    }
    init() { id = UUID(); name = ""; frequency = "" }

    var preset: Preset? {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Always MHz here, unless a unit is typed.
        let hasUnit = frequency.contains { $0.isLetter }
        guard !label.isEmpty, let hz = FrequencyText.parse(hasUnit ? frequency : frequency + " MHz") else { return nil }
        return Preset(id: id, name: String(label.prefix(PresetFile.maxNameLength)), frequencyHz: hz, mode: mode)
    }
}

private struct DraftRow: View {
    @Binding var draft: Draft
    var body: some View {
        HStack(spacing: 8) {
            TextField("Name", text: $draft.name)
                .autocorrectionDisabled()
                .onChange(of: draft.name) { _, new in
                    if new.count > PresetFile.maxNameLength { draft.name = String(new.prefix(PresetFile.maxNameLength)) }
                }
            TextField("MHz", text: $draft.frequency)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(draft.frequency.isEmpty || draft.preset != nil || draft.name.isEmpty ? Color.primary : Color.red)
                .frame(maxWidth: 120)
            Picker("Mode", selection: $draft.mode) {
                Text("Keep").tag(OwrxMode?.none)
                ForEach(OwrxMode.allCases) { Text($0.label).tag(Optional($0)) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// One preset, from its long-press menu.
struct PresetEditorSheet: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft

    init(preset: Preset) { _draft = State(initialValue: Draft(preset)) }

    var body: some View {
        NavigationStack {
            Form { DraftRow(draft: $draft) }
                .navigationTitle("Edit Preset")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if let preset = draft.preset { radio.updatePreset(preset) }
                            dismiss()
                        }
                        .disabled(draft.preset == nil)
                    }
                }
        }
    }
}

struct PresetListEditor: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [Draft] = []
    @State private var confirmsReset = false
    @State private var imports = false
    @State private var exports = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($drafts) { DraftRow(draft: $0) }
                        .onDelete { drafts.remove(atOffsets: $0) }
                        .onMove { drafts.move(fromOffsets: $0, toOffset: $1) }
                } header: { Text("\(drafts.count) of \(PresetFile.maxPresets)") } footer: {
                    Text("Names have up to \(PresetFile.maxNameLength) characters. Frequencies are in MHz.")
                }
                Section {
                    Button("Add preset", systemImage: "plus") { drafts.append(Draft()) }
                    Button("Add current frequency", systemImage: "plus.circle") {
                        let hz = radio.tune.frequencyHz
                        drafts.append(Draft(Preset(name: String(FrequencyText.mhz(hz).prefix(PresetFile.maxNameLength)),
                                                   frequencyHz: hz, mode: radio.tune.mode)))
                    }
                }
                .disabled(drafts.count >= PresetFile.maxPresets)
                Section {
                    Button("Import quicktune.txt", systemImage: "square.and.arrow.down") { imports = true }
                    Button("Export quicktune.txt", systemImage: "square.and.arrow.up") { exports = true }
                    Button("Reset to defaults", systemImage: "arrow.counterclockwise", role: .destructive) { confirmsReset = true }
                } footer: { Text("The same file format as the desktop client.") }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Quick Tune")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: save) }
            }
            .confirmationDialog("Replace all presets with the defaults?", isPresented: $confirmsReset, titleVisibility: .visible) {
                Button("Reset to defaults", role: .destructive) { drafts = PresetFile.defaults.map(Draft.init) }
            }
            .fileImporter(isPresented: $imports, allowedContentTypes: [.plainText]) { load($0) }
            .fileExporter(isPresented: $exports, document: TextFile(text: PresetFile.format(drafts.compactMap(\.preset))),
                          contentType: .plainText, defaultFilename: "quicktune") { result in
                if case .failure(let error) = result { message = error.localizedDescription }
            }
            .alert("Quick Tune", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {} message: {
                Text(message ?? "")
            }
        }
        .onAppear { if drafts.isEmpty { drafts = radio.settings.presets.map(Draft.init) } }
    }

    private func save() {
        if let index = drafts.firstIndex(where: { $0.preset == nil }) {
            message = "Preset \(index + 1) needs a name and a frequency in MHz."
            return
        }
        radio.setPresets(drafts.compactMap(\.preset))
        dismiss()
    }

    private func load(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let parsed = PresetFile.parse(String(decoding: try Data(contentsOf: url), as: UTF8.self))
            if !parsed.presets.isEmpty { drafts = parsed.presets.map(Draft.init) }
            let summary = parsed.presets.isEmpty ? "No presets found in this file." : "Imported \(parsed.presets.count) presets. Tap Done to keep them."
            message = ([summary] + parsed.warnings.prefix(5)).joined(separator: "\n")
        } catch {
            message = error.localizedDescription
        }
    }
}

struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
