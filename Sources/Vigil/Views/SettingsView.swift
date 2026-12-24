import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralPane()
                .tabItem { Label("General", systemImage: "gearshape") }
            HeadlessPane()
                .tabItem { Label("Headless", systemImage: "laptopcomputer.slash") }
            BatteryPane()
                .tabItem { Label("Battery", systemImage: "battery.75percent") }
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

// MARK: - Headless

private struct HeadlessPane: View {
    @Environment(AppState.self) private var state
    private let _message = State<String?>(initialValue: nil)
    private var message: String? { get { _message.wrappedValue } nonmutating set { _message.wrappedValue = newValue } }

    var body: some View {
        @Bindable var prefs = state.prefs
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    GlyphBadge(systemName: "laptopcomputer.slash", isOn: true, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Use your Mac as an always-on desktop")
                            .font(.headline)
                        Text("On power, the Mac stays awake with the lid closed. When no built-in or external display is left, Vigil connects a virtual display for Screen Sharing and turns the built-in panel off. On battery, or with headless mode off, closing the lid puts the Mac to sleep.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)

                Toggle("Headless mode", isOn: Binding(
                    get: { state.prefs.displayMode == .automatic },
                    set: { state.setDisplayMode($0 ? .automatic : .off) }
                ))
                LabeledContent("Lid sleep") {
                    HStack(spacing: 6) {
                        StatusDot(isOn: state.lid.sleepDisabled)
                        Text(state.lid.sleepDisabled ? "Off · lid can close" : "Normal")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Virtual display") {
                    HStack(spacing: 6) {
                        StatusDot(isOn: state.display.isActive)
                        Text(displayStatus).foregroundStyle(.secondary)
                    }
                }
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
                Text("Virtual display")
            } footer: {
                Text("Changes apply immediately to a connected display.")
                    .foregroundStyle(.secondary)
            }
            .onChange(of: prefs.displayPresetID) { state.displaySettingsChanged() }
            .onChange(of: prefs.displayHiDPI) { state.displaySettingsChanged() }
            .onChange(of: prefs.displayRefreshRate) { state.displaySettingsChanged() }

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
                                if case .failed(let text) = failure { message = text } else { message = nil }
                                state.lidHelperChanged()
                            }
                        }
                        .disabled(state.lid.isBusy)
                    }
                }
                if !state.lid.helperInstalled {
                    Label("Install the helper to use headless mode and let Vigil restore sleep automatically when you unplug.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Authorization")
            } footer: {
                Text("Installing the helper requires an administrator. It lets your account run only “pmset -a disablesleep 0/1” without a prompt.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Label("A closed Mac in a bag can overheat. Keep it ventilated.", systemImage: "thermometer.high")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await state.lid.refresh() }
    }

    private var displayStatus: String {
        if state.display.isActive { return "Connected · built-in panel off" }
        guard state.prefs.displayMode == .automatic else { return "Off" }
        return state.onACPower ? "Standing by" : "Inactive on battery"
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
