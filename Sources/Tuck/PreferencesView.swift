import AppKit
import ServiceManagement
import SwiftUI
import TuckCore

struct PreferencesView: View {
    @ObservedObject var model: AppModel
    @State private var recording: String?
    @State private var loginMessage: String?
    @State private var loginEnabled: Bool?
    @State private var updatingLogin = false
    @State private var page = SettingsTab.shortcuts
    @State private var requestedAccess = false
    @State private var accessMessage: String?
    @State private var restarting = false

    var body: some View {
        VStack(spacing: 0) {
            if model.isTranslocated || !model.settings.didOnboard {
                onboarding
            } else {
                settings
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(ShortcutMonitor(recording: $recording) { event in
            capture(event)
        })
    }

    private var settings: some View {
        VStack(spacing: 0) {
            if !model.accessibilityTrusted {
                accessibilitySetup
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }
            // Toolbar-style tabs, like the system's own settings windows and Headroom's.
            HStack(spacing: 4) {
                ForEach(Array(SettingsTab.allCases.enumerated()), id: \.element) { index, tab in
                    SettingsTabButton(tab: tab, selected: page == tab) { page = tab }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 6)
            Divider()

            switch page {
            case .shortcuts:
                VStack(spacing: 12) {
                    CommandStudio(model: model, recording: $recording)
                    HStack {
                        Spacer()
                        Button("Restore Default Shortcuts") { model.resetShortcuts() }
                    }
                }
                .padding(12)
            case .snapping: optionsPage { snappingCards }
            case .general: optionsPage { generalCards }
            case .health: optionsPage { HealthPanel() }
            }
        }
    }

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Set up Tuck").font(.largeTitle.weight(.semibold))
            if model.isTranslocated || !model.accessibilityTrusted {
                accessibilitySetup
            } else {
                Text("Tuck is ready to move windows. Choose Snap Left from the Tuck icon in the menu bar to try it.")
                toggle("Show Tuck in Dock", \.showsDockIcon)
                HStack {
                    Spacer()
                    Button("Done") { model.completeOnboarding() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(maxWidth: 500, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var accessibilitySetup: some View {
        card(model.isTranslocated ? "Move Tuck to Applications" : "Allow Accessibility") {
            VStack(alignment: .leading, spacing: 8) {
                if model.isTranslocated {
                    Text("Quit Tuck, move the downloaded app into Applications in Finder, and open it from there.")
                } else if let accessMessage {
                    Text(accessMessage)
                } else if requestedAccess {
                    Text("Turn on Tuck in Privacy & Security → Accessibility. Tuck checks automatically while this window is open.")
                } else if model.settings.didOnboard {
                    Text("Tuck can no longer move windows. Turn Accessibility back on in System Settings to resume snapping.")
                } else {
                    Text("Tuck needs Accessibility to move windows. Choose Allow Access, then turn on Tuck in System Settings.")
                }
                Text(model.isTranslocated ? "Running from a temporary macOS folder" : (model.bundleURL.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if !model.isTranslocated {
                    HStack {
                        if requestedAccess {
                            Button("Check Again") {
                                AppDelegate.shared?.refreshInput()
                                if !model.accessibilityTrusted {
                                    accessMessage = "macOS still reports no access. If Tuck is already on, restart Tuck. If that fails, remove its entry with − and add this copy with +."
                                }
                            }
                        } else {
                            Button("Allow Access") {
                                requestedAccess = true
                                _ = WindowAX.isTrusted(prompt: true)
                                AppDelegate.shared?.refreshInput()
                            }
                        }
                        Button("Open System Settings", action: openAccessibilitySettings)
                        if accessMessage != nil {
                            Button("Restart Tuck", action: restartTuck).disabled(restarting)
                        } else {
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([model.bundleURL])
                            }
                        }
                    }
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .onDisappear {
            requestedAccess = false
            accessMessage = nil
        }
    }

    private func optionsPage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content() }
                .padding(20)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var snappingCards: some View {
        card("Mouse") {
            toggle("Snap windows by dragging", \.snapByDragging)
            divider
            toggle("Restore windows to original size", \.restoreOnDragAway, footnote: "Dragging a snapped window off a target puts its previous size back.")
        }

        card("Activation") {
            toggle("Highlight activation areas when dragging", \.highlightZones)
            divider
            stepper("Screen edge thickness", \.edgeWidth, range: 2...32, step: 1, unit: "pt")
            divider
            stepper("Corner zone length", \.cornerLength, range: 48...280, step: 4, unit: "pt")
            divider
            Text("Edges snap to halves. Corners snap to quarters. The middle of the top edge fills the screen.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        card("Spacing") {
            stepper("Margins around windows", \.margin, range: 0...48, step: 1, unit: "pt")
            divider
            toggle("Fit tightly to screen edges", \.fitTightly, footnote: "Margins stay between panes and drop off along the screen edge.")
        }
    }

    @ViewBuilder private var generalCards: some View {
        card("General") {
            toggle("Show Tuck in Dock", \.showsDockIcon)
            divider
            row {
                Text("Launch at login")
                Spacer()
                Toggle("", isOn: launchBinding)
                    .labelsHidden()
                    .disabled(loginEnabled == nil || updatingLogin)
            }
            if let loginMessage {
                Text(loginMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else if !runningAsApp {
                Text("Launch at login is available from Tuck.app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            if !model.settings.ignoredBundleIDs.isEmpty {
                divider
                ForEach(model.settings.ignoredBundleIDs, id: \.self) { bundle in
                    row {
                        Text(bundle)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Remove") { model.toggleIgnored(bundle) }
                    }
                    if bundle != model.settings.ignoredBundleIDs.last { divider }
                }
            }
        }
        .task {
            guard runningAsApp, !updatingLogin else { return }
            let enabled = await Task.detached(priority: .utility) {
                SMAppService.mainApp.status == .enabled
            }.value
            guard !Task.isCancelled, !updatingLogin else { return }
            loginEnabled = enabled
        }

        card("Keyboard") {
            toggle("Use Shift–Option–Arrow to cycle layouts", \.foldWithShiftOptionArrows,
                   footnote: "These shortcuts replace standard text selection in apps where Tuck shortcuts are active.")
        }

        card("Codex") {
            toggle("Reduce snap animation in Codex", \.reduceCodexSnapAnimation,
                   footnote: "Temporarily suspends Codex’s enhanced accessibility mode during a combined move and resize. VoiceOver, Switch Control, and explicit accessibility requests keep their usual behavior.")
        }
    }

    private var runningAsApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { loginEnabled ?? false },
            set: { enabled in
                updatingLogin = true
                Task {
                    let result = await Task.detached(priority: .utility) { () -> (Bool, String?) in
                        let service = SMAppService.mainApp
                        do {
                            if enabled { try service.register() } else { try service.unregister() }
                            return (service.status == .enabled, nil)
                        } catch {
                            return (service.status == .enabled, error.localizedDescription)
                        }
                    }.value
                    loginEnabled = result.0
                    loginMessage = result.1
                    updatingLogin = false
                }
            }
        )
    }

    private func capture(_ event: NSEvent) -> NSEvent? {
        guard let recording else { return event }
        if event.keyCode == 53 {
            self.recording = nil
            return nil
        }
        let bareModifiers: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        if bareModifiers.contains(event.keyCode) { return nil }
        if event.keyCode == 51 {
            model.assignShortcut(nil, to: recording)
            self.recording = nil
            return nil
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasChord = flags.contains(.command) || flags.contains(.option) || flags.contains(.control)
        guard hasChord else {
            model.shortcutMessage = "Add Control, Option, or Command."
            return nil
        }
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= CarbonMod.control }
        if flags.contains(.option) { carbon |= CarbonMod.option }
        if flags.contains(.shift) { carbon |= CarbonMod.shift }
        if flags.contains(.command) { carbon |= CarbonMod.command }
        model.assignShortcut(Shortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbon), to: recording)
        self.recording = nil
        return nil
    }

    private func toggle(_ title: String, _ keyPath: WritableKeyPath<TuckSettings, Bool>, footnote: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            row {
                Text(title)
                Spacer()
                Toggle("", isOn: bind(keyPath)).labelsHidden()
            }
            if let footnote {
                Text(footnote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stepper(
        _ title: String,
        _ keyPath: WritableKeyPath<TuckSettings, Double>,
        range: ClosedRange<Double>,
        step: Double,
        unit: String
    ) -> some View {
        let binding = bind(keyPath)
        return row {
            Text(title)
            Spacer()
            Text("\(Int(binding.wrappedValue.rounded())) \(unit)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Stepper("", value: binding, in: range, step: step)
                .labelsHidden()
        }
    }

    private func bind<Value>(_ keyPath: WritableKeyPath<TuckSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { model.set(keyPath, $0) }
        )
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            VStack(spacing: 0) { content() }
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
        }
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) { content() }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }

    private var divider: some View {
        Divider().padding(.leading, 12)
    }

    private func restartTuck() {
        restarting = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: model.bundleURL, configuration: configuration) { app, _ in
            DispatchQueue.main.async {
                if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    NSApp.terminate(nil)
                } else {
                    restarting = false
                    accessMessage = "Tuck couldn’t restart. Quit it and reopen the copy shown below."
                }
            }
        }
    }

    private func openAccessibilitySettings() {
        requestedAccess = true
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ]
        for string in candidates {
            guard let url = URL(string: string), NSWorkspace.shared.open(url) else { continue }
            return
        }
    }
}

private struct ShortcutMonitor: NSViewRepresentable {
    @Binding var recording: String?
    var handler: (NSEvent) -> NSEvent?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.recording = $recording
        context.coordinator.handler = handler
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(recording: $recording, handler: handler)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator {
        var recording: Binding<String?>
        var handler: (NSEvent) -> NSEvent?
        private var monitor: Any?

        init(recording: Binding<String?>, handler: @escaping (NSEvent) -> NSEvent?) {
            self.recording = recording
            self.handler = handler
        }

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.recording.wrappedValue != nil else { return event }
                return self.handler(event)
            }
        }

        func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

final class PreferencesController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private(set) var isOpen = false
    var onVisibilityChanged: (() -> Void)?

    init(model: AppModel) {
        let host = NSHostingController(rootView: PreferencesView(model: model))
        window = NSWindow(contentViewController: host)
        super.init()
        window.delegate = self
        window.title = "Tuck Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 860, height: 640))
        window.minSize = NSSize(width: 780, height: 560)
        window.isReleasedWhenClosed = false
        window.center()
    }

    func show() {
        if !isOpen {
            isOpen = true
            onVisibilityChanged?()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        DispatchQueue.main.async { [weak self] in self?.onVisibilityChanged?() }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case shortcuts, snapping, general, health
    var id: String { rawValue }
    var title: String {
        switch self {
        case .shortcuts: return "Shortcuts"
        case .snapping: return "Snapping"
        case .general: return "General"
        case .health: return "Health"
        }
    }
    var symbol: String {
        switch self {
        case .shortcuts: return "keyboard"
        case .snapping: return "rectangle.split.2x2"
        case .general: return "gearshape"
        case .health: return "waveform.path.ecg"
        }
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol).font(.system(size: 18)).frame(height: 22)
                Text(tab.title).font(.system(size: 11))
            }
            .frame(width: 72, height: 50)
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help(tab.title)
    }
}
