import SwiftUI

/// Settings › Battery: charge limit, heat protection and the helper.
struct BatteryPane: View {
    @Environment(AppState.self) private var state
    private let _message = State<String?>(initialValue: nil)
    private var message: String? { get { _message.wrappedValue } nonmutating set { _message.wrappedValue = newValue } }

    var body: some View {
        @Bindable var prefs = state.prefs
        let charging = state.charging
        Form {
            if charging.isSupported == true {
                Section {
                    Toggle(isOn: Binding(get: { prefs.manageCharging }, set: { charging.setManaged($0) })) {
                        Text("Limit charging")
                        Text("Keeping the battery below full while plugged in slows its aging. macOS enforces the limit, so it also works during sleep.")
                    }
                    if prefs.manageCharging {
                        level("Charge limit", value: prefs.chargeLimit, unit: "%",
                              range: charging.minimumLimit...100, step: 5) { charging.setLimit($0) }
                    }
                } footer: {
                    Text("Quitting Vigil restores the charging settings macOS had before. Limits above 80% pause Optimized Battery Charging; macOS may charge to 100% before it holds at 80% again.")
                        .footerStyle()
                }

                Section {
                    Toggle(isOn: $prefs.heatProtection) {
                        Text("Pause charging when the battery is warm")
                        Text("Charging resumes once it has cooled by \(Int(ChargePolicy.heatHysteresis)) °C. Works while Vigil is running and the Mac is awake.")
                    }
                    if prefs.heatProtection {
                        level("Temperature", value: prefs.heatThreshold, unit: " °C", range: 30...45, step: 1) {
                            prefs.heatThreshold = $0
                        }
                    }
                } header: {
                    Text("Heat protection")
                } footer: {
                    if let temperature = charging.details?.temperature {
                        Text("Currently \(String(format: "%.1f", temperature)) °C").footerStyle()
                    }
                }
                .disabled(!prefs.manageCharging || charging.helper != .installed || !ChargeLimitService.supportsLowLimits)

                helperSection
            } else {
                Section {
                    Label(charging.isSupported == nil ? "Checking…" : "Charge limits need macOS 26.4 or later on a supported MacBook.",
                          systemImage: "battery.75percent")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task { await charging.refreshHelper() }
    }

    private var helperSection: some View {
        let charging = state.charging
        return Section {
            LabeledContent("Battery helper") {
                HStack(spacing: 8) {
                    if charging.isHelperBusy { ProgressView().controlSize(.small) }
                    Text(helperStatus).foregroundStyle(.secondary)
                    if charging.helper != .installed {
                        Button(charging.helper == .outdated ? "Update…" : "Install…") { change { await charging.installHelper() } }
                    }
                    if charging.helper != .missing {
                        Button("Remove") { change { await charging.removeHelper() } }
                    }
                }
                .disabled(charging.isHelperBusy)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("Authorization")
        } footer: {
            Text("Needed for limits below 80%, discharging and heat protection. Installing it requires an administrator. It runs as root and accepts only Vigil's battery commands.")
                .footerStyle()
        }
    }

    private var helperStatus: String {
        switch state.charging.helper {
        case .missing: "Not installed"
        case .outdated: "Outdated"
        case .installed: "Installed"
        }
    }

    private func change(_ action: @escaping () async -> ClosedLidController.Failure?) {
        Task {
            if case .failed(let text) = await action() { message = text } else { message = nil }
        }
    }

    private func level(_ title: String, value: Int, unit: String, range: ClosedRange<Int>, step: Int,
                       set: @escaping (Int) -> Void) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { Double(value) }, set: { if Int($0) != value { set(Int($0)) } }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
                    .frame(width: 180)
                    .accessibilityLabel(title)
                Text("\(value)\(unit)")
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }
}

private extension Text {
    func footerStyle() -> some View {
        foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
