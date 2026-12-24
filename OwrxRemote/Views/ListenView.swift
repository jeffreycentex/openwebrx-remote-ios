import OwrxKit
import SwiftUI

enum SheetScreen: String, Identifiable {
    case settings, recordings, presets, log
    var id: String { rawValue }
}

/// Root screen.
///
/// - Regular width and height (the iPhone Duo's inner display, iPad): an
///   `ArrangementView` split. Radio pane: waterfall, frequency, mode, signal.
///   Controls pane: presets, digital, packets, DSP. Each fits the inner
///   display without scrolling; the waterfall takes the spare height.
/// - Otherwise (iPhone, the closed Duo's cover display): one scrolling column.
struct ListenView: View {
    @Environment(RadioController.self) private var radio
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    // Kept here so folding or unfolding doesn't lose them.
    @State private var sheet: SheetScreen?
    @State private var editingPreset: Preset?
    @State private var tab = ControlTab.presets
    @State private var paneHeight: CGFloat = 0
    @State private var isPortrait = false
    @State private var radioCardHeight: CGFloat = 300

    private var isSplit: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }

    var body: some View {
        Group {
            if isSplit { split } else { column }
        }
        .safeAreaInset(edge: .top, spacing: 0) { HeaderBar(isCompact: !isSplit) { sheet = $0 } }
        .background(theme.window.ignoresSafeArea())
        .sheet(item: $sheet) { screen in
            sheetContent(screen).themedSheet(radio.theme)
        }
        .sheet(item: $editingPreset) { preset in
            PresetEditorSheet(preset: preset).themedSheet(radio.theme).presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func sheetContent(_ screen: SheetScreen) -> some View {
        switch screen {
        case .settings: SettingsSheet()
        case .presets: PresetListEditor()
        case .log: LogView()
        case .recordings:
            NavigationStack {
                RecordingsView(isRecording: radio.isRecording)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private var split: some View {
        ArrangementView {
            ScrollView {
                VStack(spacing: 8) {
                    WaterfallCard(height: max(120, paneHeight - radioCardHeight - 84), isInnerDisplay: true)
                        .card(padding: 10)
                    RadioCard(isCompact: true)
                        .card(padding: 12)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { radioCardHeight = $0 }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { paneHeight = $0 }
            // Stacked panes: the controls need less than half the height.
            .splitArrangementLayoutRatio(isPortrait ? 0.68 : 0.55)
        } secondary: {
            VStack(spacing: 8) {
                ControlTabPicker(tab: $tab)
                ScrollView {
                    controls(isCompact: true).card(padding: 10)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .arrangementViewStyle(.split)
        .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { isPortrait = $0 }
    }

    private var column: some View {
        ScrollView {
            VStack(spacing: 12) {
                RadioCard(isCompact: false).card(padding: 14)
                WaterfallCard(height: 170, isInnerDisplay: false).card(padding: 12)
                ControlTabPicker(tab: $tab)
                controls(isCompact: false).card(padding: 12)
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private func controls(isCompact: Bool) -> some View {
        switch tab {
        case .presets: PresetGrid(isCompact: isCompact, onEditAll: { sheet = .presets }, onEdit: { editingPreset = $0 })
        case .digital: DigitalView()
        case .packets: PacketView()
        case .dsp: DSPControls()
        }
    }
}

enum ControlTab: String, CaseIterable, Identifiable {
    case presets = "Presets", digital = "Digital", packets = "Packets", dsp = "DSP"
    var id: String { rawValue }
}

private struct ControlTabPicker: View {
    @Binding var tab: ControlTab
    var body: some View {
        Picker("Controls", selection: $tab) {
            ForEach(ControlTab.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}
