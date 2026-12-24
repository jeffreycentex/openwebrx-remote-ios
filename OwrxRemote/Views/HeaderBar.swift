import OwrxKit
import SwiftUI

/// Receiver, status, profile, Connect and the buttons that open other screens,
/// with any error on a dismissible line below. The single column has the status
/// and profile under the receiver's name; the split layout has room for them
/// side by side.
struct HeaderBar: View {
    let isCompact: Bool
    let open: (SheetScreen) -> Void

    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var pendingServer: SavedServer?
    @State private var showsStatus = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isCompact {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        statusDot
                        VStack(alignment: .leading, spacing: 0) {
                            serverMenu
                            // The green dot already says "Connected", and
                            // profile names need the whole line.
                            if radio.status == .streaming, radio.notice == nil, !radio.profiles.isEmpty {
                                profileMenu
                            } else {
                                statusButton
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    connectButton
                    buttons
                }
                // One row can't fit larger text; navigation bars stop growing too.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            } else {
                HStack(spacing: 12) {
                    serverMenu
                    Divider().frame(height: 18)
                    HStack(spacing: 6) { statusDot; statusButton }
                    Spacer(minLength: 0)
                    profileMenu
                    connectButton
                    buttons
                }
            }
            if radio.status == .failed { errorLine(radio.statusText) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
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
                Text(radio.receiverTitle).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(theme.text)
            .frame(maxWidth: isCompact ? nil : 220, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, isCompact ? 2 : 0)
            .contentShape(Rectangle())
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

    /// A failure's message is on the error line.
    private var statusText: String {
        radio.notice ?? (radio.status == .failed ? "Not connected" : radio.statusText)
    }

    private var statusDot: some View {
        Button { showsStatus = true } label: {
            Circle().fill(statusColor).frame(width: 10, height: 10).padding(.vertical, 12).contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Status: \(statusText)")
        .accessibilityHint("Shows details and the log")
        .popover(isPresented: $showsStatus) { statusDetails }
    }

    private var statusButton: some View {
        Button { showsStatus = true } label: {
            Text(statusText)
                .font(isCompact ? .caption : .caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isCompact ? theme.subtext : theme.text)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The dot beside it has the label.
        .accessibilityHidden(true)
    }

    private var statusDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(radio.notice ?? radio.statusText).font(.subheadline.weight(.semibold))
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
        .dynamicTypeSize(dynamicTypeSize)
        .themed(theme)
        .presentationCompactAdaptation(.popover)
    }

    private func errorLine(_ message: String) -> some View {
        Button { radio.dismissError() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(message).multilineTextAlignment(.leading).lineLimit(3)
                Image(systemName: "xmark.circle.fill")
            }
            .font(.caption)
            .foregroundStyle(.red)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Error: \(message)")
        .accessibilityHint("Dismisses this message")
    }

    // MARK: Profile

    @ViewBuilder
    private var profileMenu: some View {
        if !radio.profiles.isEmpty {
            Menu {
                Picker("Profile", selection: Binding(get: { radio.profileID ?? "" }, set: { radio.selectProfile($0) })) {
                    ForEach(radio.profiles) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            } label: {
                if isCompact {
                    HStack(spacing: 3) {
                        Text(radio.profileName).lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.accent)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                } else {
                    Label(radio.profileName, systemImage: "dial.medium")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .foregroundStyle(theme.text)
                        .background(theme.control, in: Capsule())
                        .contentShape(Capsule())
                }
            }
            .accessibilityLabel("Profile: \(radio.profileName)")
            .accessibilityHint("Changes the receiver for every listener")
        }
    }

    // MARK: Buttons

    private var connectButton: some View {
        Button {
            if radio.address.isEmpty { open(.settings) } else { Task { await radio.toggleConnection() } }
        } label: {
            Text(radio.hasSession ? "Disconnect" : "Connect")
                .foregroundStyle(radio.hasSession ? .white : theme.accentText)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(radio.hasSession ? .red : theme.accent)
        .fixedSize()
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            iconButton("list.bullet.rectangle", color: radio.isRecording ? .red : nil,
                       label: radio.isRecording ? "Recordings (recording active)" : "Recordings") { open(.recordings) }
            iconButton("gearshape", label: "Settings") { open(.settings) }
        }
    }

    private func iconButton(_ symbol: String, color: Color? = nil, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(color ?? theme.text)
                .frame(width: 34, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
