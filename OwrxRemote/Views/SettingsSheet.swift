import OwrxKit
import SwiftUI

struct SettingsSheet: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var keyDraft = ""
    @State private var hasKey = false

    var body: some View {
        @Bindable var radio = radio
        NavigationStack {
            Form {
                Section {
                    TextField("Address, e.g. 192.168.1.50:8073", text: $radio.address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(radio.hasSession)
                    TextField("Name (optional)", text: $name)
                    Button(radio.isSavedServer ? "Update saved receiver" : "Save receiver") { radio.saveServer(name: name) }
                        .disabled(OwrxServer(address: radio.address) == nil)
                    Button(radio.hasSession ? "Disconnect" : "Connect") {
                        saveKey()
                        Task { await radio.toggleConnection() }
                        dismiss()
                    }
                    .disabled(!radio.hasSession && OwrxServer(address: radio.address) == nil)
                } header: { Text("Receiver") } footer: {
                    Text(radio.hasSession ? "Disconnect to change the address." : "Use https:// for a receiver behind a secure proxy.")
                }

                if !radio.settings.servers.isEmpty {
                    Section("Saved receivers") {
                        ForEach(radio.settings.servers) { server in
                            Button {
                                Task { await radio.connect(to: server) }
                                dismiss()
                            } label: {
                                LabeledContent(server.title, value: server.name.isEmpty ? "" : server.address)
                            }
                        }
                        .onDelete { radio.removeServers(at: $0) }
                    }
                }

                Section {
                    NavigationLink { MeshChannelList() } label: {
                        LabeledContent("MeshCore channels", value: "\(radio.meshChannels.count)")
                    }
                } footer: { Text("Hashtag channels to read, besides Public.") }

                Section("Appearance") {
                    Picker("Theme", selection: $radio.themeID) {
                        ForEach(Theme.all) { Text($0.label).tag($0.id) }
                    }
                }

                Section {
                    Picker("Format", selection: $radio.recordingFormat) {
                        ForEach(RecordingFormat.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(radio.isRecording)
                } header: { Text("Recording") } footer: {
                    Text("Recordings are saved in the Files app. Changing between mono and stereo modes starts a new file.")
                }

                Section {
                    NavigationLink("Connection log") { LogList() }
                    Link("Privacy policy and support", destination: URL(string: "https://jeffreyrandow.org/projects/openwebrx-remote-ios/")!)
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }

                Section {
                    SecureField(hasKey ? "Magic key saved. Type to replace it" : "Magic key (optional)", text: $keyDraft)
                        .onSubmit(saveKey)
                    if hasKey {
                        Button("Remove saved key", role: .destructive) {
                            radio.setMagicKey("")
                            hasKey = radio.hasMagicKey
                        }
                    }
                } header: { Text("Advanced") } footer: {
                    Text("A magic key is only needed if this receiver protects profile changes. Kept in the Keychain and used from the next connection.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { saveKey(); dismiss() } } }
        }
        .onAppear { load() }
        .onChange(of: radio.address) { load() }
    }

    private func load() {
        name = radio.settings.serverName
        hasKey = radio.hasMagicKey
        keyDraft = ""
    }

    private func saveKey() {
        guard !keyDraft.isEmpty else { return }
        radio.setMagicKey(keyDraft)
        keyDraft = ""
        hasKey = radio.hasMagicKey
    }
}

private struct MeshChannelList: View {
    @Environment(RadioController.self) private var radio
    @State private var draft = ""

    private var new: String? { MeshChannel.normalized(draft).flatMap { radio.meshChannels.contains($0) ? nil : $0 } }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("#channel", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(new == nil)
                }
            } footer: { Text("Type the exact name: capitals matter, and most channels use lowercase.") }
            Section {
                ForEach(radio.meshChannels, id: \.self) { Text($0) }
                    .onDelete { radio.meshChannels.remove(atOffsets: $0) }
            }
        }
        .navigationTitle("MeshCore Channels")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }

    private func add() {
        guard let new else { return }
        radio.meshChannels.append(new)
        draft = ""
    }
}

struct LogList: View {
    @Environment(RadioController.self) private var radio
    var body: some View {
        List(radio.log.reversed()) { line in
            VStack(alignment: .leading) {
                Text(line.text).font(.footnote)
                Text(line.date.formatted(date: .omitted, time: .standard)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            LogList().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
