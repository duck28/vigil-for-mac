import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralPane()
                .tabItem { Label("General", systemImage: "gearshape") }
            DisplayPane()
                .tabItem { Label("Display", systemImage: "display") }
            ClosedLidPane()
                .tabItem { Label("Closed Lid", systemImage: "laptopcomputer") }
            AboutPane()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Environment(AppState.self) private var state
    private let durations = [0, 15, 30, 60, 120, 240, 480]

    var body: some View {
        @Bindable var prefs = state.prefs
        Form {
            Section("Session") {
                Picker("Default duration", selection: $prefs.defaultMinutes) {
                    ForEach(durations, id: \.self) { Text(Format.duration(minutes: $0)).tag($0) }
                }
                Toggle(isOn: $prefs.allowDisplaySleep) {
                    Text("Allow display to sleep")
                    Text("Keeps the Mac running but lets the screen turn off.")
                }
                .onChange(of: prefs.allowDisplaySleep) { state.displaySleepPreferenceChanged() }
                Toggle("Start a session when Vigil opens", isOn: $prefs.startSessionAtLaunch)
            }

            if state.battery != nil {
                Section {
                    Toggle(isOn: $prefs.onlyOnPower) {
                        Text("Only keep awake on power adapter")
                        Text("On battery, sessions pause and your Mac sleeps normally — including with the lid closed. They resume when you plug back in.")
                    }
                    .onChange(of: prefs.onlyOnPower) { state.powerPreferenceChanged() }
                    if !prefs.onlyOnPower {
                        Toggle("End session on low battery", isOn: $prefs.endOnLowBattery)
                    }
                    if !prefs.onlyOnPower && prefs.endOnLowBattery {
                        LabeledContent("Threshold") {
                            HStack {
                                Slider(value: Binding(
                                    get: { Double(prefs.lowBatteryThreshold) },
                                    set: { prefs.lowBatteryThreshold = Int($0) }
                                ), in: 5...80, step: 5)
                                .frame(width: 160)
                                Text("\(prefs.lowBatteryThreshold)%")
                                    .monospacedDigit()
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                } header: {
                    Text("Battery")
                } footer: {
                    if let b = state.battery {
                        Text("Currently \(b.level)% · \(b.onBattery ? "on battery" : "on power adapter")")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("System") {
                Toggle("Open at login", isOn: Binding(
                    get: { state.launchAtLogin },
                    set: { state.setLaunchAtLogin($0) }
                ))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Display

private struct DisplayPane: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var prefs = state.prefs
        Form {
            Section {
                Picker("Mode", selection: Binding(
                    get: { state.prefs.displayMode },
                    set: { state.setDisplayMode($0) }
                )) {
                    ForEach(VirtualDisplayMode.allCases) { mode in
                        VStack(alignment: .leading) {
                            Text(mode.title)
                            Text(mode.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        StatusDot(isOn: state.display.isActive)
                        Text(statusText).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Virtual Display")
            } footer: {
                Text("Automatic mode gives Screen Sharing a screen when the Mac is closed and headless, and removes it the moment you open the lid or plug in a monitor. Pair it with Closed Lid mode.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Resolution", selection: $prefs.displayPresetID) {
                    ForEach(DisplayPreset.all) { preset in
                        Text("\(preset.label)  ·  \(preset.note)").tag(preset.id)
                    }
                }
                Toggle(isOn: $prefs.displayHiDPI) {
                    Text("HiDPI (Retina)")
                    Text("Sharper text, but doubles the pixels sent to remote clients.")
                }
                Picker("Refresh rate", selection: $prefs.displayRefreshRate) {
                    Text("30 Hz").tag(30)
                    Text("60 Hz").tag(60)
                }
            } header: {
                Text("Resolution")
            } footer: {
                Text("Changes apply immediately to a connected display.")
                    .foregroundStyle(.secondary)
            }
            .onChange(of: prefs.displayPresetID) { state.displaySettingsChanged() }
            .onChange(of: prefs.displayHiDPI) { state.displaySettingsChanged() }
            .onChange(of: prefs.displayRefreshRate) { state.displaySettingsChanged() }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        if state.display.isActive { return "Connected" }
        return state.prefs.displayMode == .automatic ? "Standing by — another screen is available" : "Not connected"
    }
}

// MARK: - Closed lid

private struct ClosedLidPane: View {
    @Environment(AppState.self) private var state
    private let _message = State<String?>(initialValue: nil)
    private var message: String? { get { _message.wrappedValue } nonmutating set { _message.wrappedValue = newValue } }

    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    GlyphBadge(systemName: "laptopcomputer", isOn: true, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Stay awake with the lid closed")
                            .font(.headline)
                        Text("While a session runs, Vigil turns off system sleep so you can close the lid — no external display, keyboard or mouse needed. Normal sleep is restored when the session ends or Vigil quits.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)

                Toggle("Enable during sessions", isOn: Binding(
                    get: { state.prefs.closedLidEnabled },
                    set: { state.setClosedLid($0) }
                ))
                LabeledContent("System sleep") {
                    HStack(spacing: 6) {
                        StatusDot(isOn: state.lid.sleepDisabled)
                        Text(state.lid.sleepDisabled ? "Disabled — lid can close" : "Normal")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                LabeledContent("Passwordless switching") {
                    HStack(spacing: 8) {
                        if state.lid.isBusy { ProgressView().controlSize(.small) }
                        Text(state.lid.helperInstalled ? "Installed" : "Not installed")
                            .foregroundStyle(.secondary)
                        Button(state.lid.helperInstalled ? "Remove" : "Install…") {
                            Task {
                                let failure = state.lid.helperInstalled
                                    ? await state.lid.removeHelper()
                                    : await state.lid.installHelper()
                                if case .failed(let text) = failure { message = text }
                            }
                        }
                        .disabled(state.lid.isBusy)
                    }
                }
                if !state.lid.helperInstalled && state.prefs.onlyOnPower && state.battery != nil {
                    Label("Recommended: when you unplug with the lid closed, macOS would ask for your password to restore sleep — which nobody can answer. The helper lets Vigil do it on its own.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Authorization")
            } footer: {
                Text("Changing sleep settings requires an administrator. Without the helper, macOS asks for your password each time. The helper adds a sudoers rule that only permits “pmset -a disablesleep 0/1” for your account.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Label("A closed Mac in a bag can overheat. Keep it ventilated, and preferably on power.", systemImage: "thermometer.high")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await state.lid.refresh() }
    }
}

// MARK: - About

private struct AboutPane: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 10) {
            AppMark(size: 72)
                .padding(.top, 18)
            Text("Vigil")
                .font(.system(size: 22, weight: .semibold))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Keeps your Mac awake — lid open or closed — and gives remote sessions a proper screen with a built-in virtual display.")
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 340)

            HStack(spacing: 10) {
                Button("Check for Updates") { Task { await state.updates.check(userInitiated: true) } }
                    .disabled(state.updates.state == .checking)
                Link("Website", destination: URL(string: "https://vigil.rollando.dev")!)
                Link("Source", destination: URL(string: "https://github.com/duck28/vigil-for-mac")!)
            }
            .padding(.top, 6)
            Text(updateStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Check for updates automatically", isOn: Binding(
                get: { state.prefs.checkForUpdates },
                set: { state.prefs.checkForUpdates = $0; state.updates.startAutomaticChecks(enabled: $0) }
            ))
            .toggleStyle(.checkbox)
            .font(.callout)
            .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity)
    }

    private var updateStatus: String {
        switch state.updates.state {
        case .idle: return " "
        case .checking: return "Checking…"
        case .upToDate: return "Vigil is up to date."
        case .available(let u): return "Version \(u.version) is available."
        case .failed(let message): return message
        }
    }
}
