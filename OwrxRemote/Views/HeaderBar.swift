import OwrxKit
import SwiftUI

/// Receiver, status, profile and the buttons that open other screens.
struct HeaderBar: View {
    let isCompact: Bool
    let open: (SheetScreen) -> Void

    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme
    @State private var pendingServer: SavedServer?
    @State private var showsStatus = false

    var body: some View {
        Group {
            if isCompact {
                VStack(spacing: 8) {
                    HStack(spacing: 14) { serverMenu; Spacer(minLength: 0); connectButton; buttons }
                    HStack(spacing: 8) { statusView; Spacer(minLength: 0); profileMenu }
                }
            } else {
                HStack(spacing: 14) {
                    serverMenu
                    Divider().frame(height: 18)
                    statusView
                    Spacer(minLength: 0)
                    profileMenu
                    connectButton
                    buttons
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background(theme.window)
        .alert("Stop recording and switch?", isPresented: Binding(get: { pendingServer != nil }, set: { if !$0 { pendingServer = nil } }),
               presenting: pendingServer) { server in
            Button("Switch") { Task { await radio.connect(to: server) } }
            Button("Cancel", role: .cancel) {}
        } message: { server in
            Text("Your recording will be saved before connecting to \(server.title).")
        }
    }

    private var serverMenu: some View {
        Menu {
            ForEach(radio.settings.servers) { server in
                Button {
                    if radio.isRecording { pendingServer = server } else { Task { await radio.connect(to: server) } }
                } label: {
                    if server.address == radio.address { Label(server.title, systemImage: "checkmark") } else { Text(server.title) }
                }
            }
            Divider()
            Button("Receivers and settings…", systemImage: "gearshape") { open(.settings) }
        } label: {
            HStack(spacing: 4) {
                Text(radio.receiverTitle).font(.subheadline.weight(.bold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(theme.text)
        }
        .accessibilityLabel("Receiver: \(radio.receiverTitle)")
    }

    private var statusColor: Color {
        switch radio.status {
        case .idle: .gray
        case .connecting, .reconnecting: .orange
        case .streaming: .green
        case .failed: .red
        }
    }

    private var statusView: some View {
        let text = radio.notice ?? radio.statusText
        return Button { showsStatus = true } label: {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 9, height: 9)
                Text(text)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(radio.status == .failed ? Color.red : theme.text)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Status: \(text)")
        .popover(isPresented: $showsStatus) {
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.subheadline.weight(.semibold))
                if let receiver = radio.receiver {
                    Text([receiver.name, receiver.location].filter { !$0.isEmpty }.joined(separator: " · "))
                }
                if radio.hasSession {
                    Text(["OpenWebRX \(radio.serverVersion)", radio.clients.map { $0 == 1 ? "1 listener" : "\($0) listeners" }]
                        .compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                Button("Show log") { showsStatus = false; open(.log) }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .padding()
            .frame(width: 300, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder
    private var profileMenu: some View {
        if !radio.profiles.isEmpty {
            Menu {
                Picker("Profile", selection: Binding(get: { radio.profileID ?? "" }, set: { radio.selectProfile($0) })) {
                    ForEach(radio.profiles) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(radio.profileName, systemImage: "dial.medium")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Profile: \(radio.profileName)")
            .accessibilityHint("Changes the receiver for every listener")
        }
    }

    private var connectButton: some View {
        Button(radio.hasSession ? "Disconnect" : "Connect") {
            if radio.address.isEmpty { open(.settings) } else { Task { await radio.toggleConnection() } }
        }
        .foregroundStyle(.white)
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(radio.hasSession ? .red : theme.accent)
        .fixedSize()
    }

    private var buttons: some View {
        HStack(spacing: 14) {
            Button { open(.recordings) } label: {
                Image(systemName: "list.bullet.rectangle").foregroundStyle(radio.isRecording ? Color.red : theme.text)
            }
            .accessibilityLabel("Recordings")
            Button { open(.settings) } label: { Image(systemName: "gearshape").foregroundStyle(theme.text) }
                .accessibilityLabel("Settings")
        }
        .buttonStyle(.borderless)
    }
}
