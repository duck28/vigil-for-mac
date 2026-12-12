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
                    Toggle("End session on low battery", isOn: $prefs.endOnLowBattery)
                    if prefs.endOnLowBattery {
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
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        StatusDot(isOn: state.display.isActive)
                        Text(state.display.isActive ? "Connected" : "Not connected")
                            .foregroundStyle(.secondary)
                        Button(state.display.isActive ? "Disconnect" : "Connect") {
                            state.setVirtualDisplay(!state.display.isActive)
                        }
                        .controlSize(.small)
                    }
                }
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
                Text("Virtual Display")
            } footer: {
                Text("Changes apply immediately to a connected display.")
                    .foregroundStyle(.secondary)
            }
            .onChange(of: prefs.displayPresetID) { state.displaySettingsChanged() }
            .onChange(of: prefs.displayHiDPI) { state.displaySettingsChanged() }
            .onChange(of: prefs.displayRefreshRate) { state.displaySettingsChanged() }

            if state.hasLid {
                Section {
                    Toggle(isOn: $prefs.displayAutoOnLidClose) {
                        Text("Connect automatically when the lid closes")
                        Text("Removed again when you open the lid, so it never gets in your way.")
                    }
                    Toggle("Only when no external display is connected", isOn: $prefs.displayAutoOnlyWithoutExternal)
                        .disabled(!prefs.displayAutoOnLidClose)
                } header: {
                    Text("Automation")
                } footer: {
                    Text("Pair this with Closed Lid mode so the Mac stays awake when the lid closes.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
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
                .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity)
    }
}
