import SwiftUI

/// Battery state, the charge limit and one-time actions in the menu panel.
struct BatteryCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let charging = state.charging
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    GlyphBadge(systemName: symbol, isOn: charging.isManaging, tint: tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Battery · \(charging.level ?? 0)%")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                        Text(charging.statusText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if charging.isApplying { ProgressView().controlSize(.small) }
                    if charging.isSupported == true {
                        Chip(title: charging.isManaging ? "Limit on" : "Limit off", isSelected: charging.isManaging) {
                            withAnimation(.snappy) { charging.setManaged(!state.prefs.manageCharging) }
                        }
                        .frame(width: 72)
                        .help("Manage the macOS charge limit with Vigil")
                    }
                }

                if charging.isManaging {
                    HStack(spacing: 5) {
                        ForEach(limits, id: \.self) { limit in
                            Chip(title: "\(limit)%", isSelected: state.prefs.chargeLimit == limit) {
                                withAnimation(.snappy) { charging.setLimit(limit) }
                            }
                            .help("Stop charging at \(limit)%")
                        }
                    }
                    if charging.isChargingToFull || charging.canChargeToFull || charging.isDischarging || charging.canDischarge {
                        HStack(spacing: 5) {
                            if charging.isChargingToFull || charging.canChargeToFull {
                                Chip(title: charging.isChargingToFull ? "Cancel full charge" : "Charge to 100% once",
                                     isSelected: charging.isChargingToFull) {
                                    withAnimation(.snappy) { charging.setChargingToFull(!charging.isChargingToFull) }
                                }
                                .help("Charge fully now. The limit returns when you unplug, or after 24 hours.")
                            }
                            if charging.isDischarging || charging.canDischarge {
                                Chip(title: charging.isDischarging ? "Stop discharging" : "Discharge to \(state.prefs.chargeLimit)%",
                                     isSelected: charging.isDischarging) {
                                    withAnimation(.snappy) { charging.toggleDischarge() }
                                }
                                .help("Run from the battery while plugged in. Closing the lid stops it.")
                            }
                        }
                    }
                }

                if let details = charging.details {
                    HStack(spacing: 0) {
                        fact("Health", details.health.map { "\($0)%" })
                        fact("Cycles", details.cycles.map(String.init))
                        fact("Temp", details.temperature.map { String(format: "%.0f °C", $0) })
                        fact("Battery", details.batteryPower.map(Self.watts))
                        fact("Adapter", charging.onAdapterPower ? details.adapterPower.map { String(format: "%.0f W", $0) } : nil)
                    }
                }
            }
        }
    }

    /// Five steps, plus the current limit when Settings chose one in between.
    private var limits: [Int] {
        let steps = state.charging.minimumLimit < 80 ? [50, 60, 70, 80, 90, 100] : [80, 85, 90, 95, 100]
        return steps.contains(state.prefs.chargeLimit) ? steps
            : (steps + [state.prefs.chargeLimit]).sorted()
    }

    private var symbol: String {
        if state.charging.isDischarging { return "arrow.down" }
        if state.charging.heatHold != nil { return "thermometer.high" }
        return state.charging.details?.isCharging == true ? "bolt.fill" : "battery.75percent"
    }

    private var tint: Color {
        state.charging.isDischarging || state.charging.heatHold != nil ? .orange : .green
    }

    private static func watts(_ value: Double) -> String {
        abs(value) < 0.5 ? "0 W" : String(format: "%+.0f W", value)
    }

    private func fact(_ title: String, _ value: String?) -> some View {
        VStack(spacing: 1) {
            Text(value ?? "–")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
