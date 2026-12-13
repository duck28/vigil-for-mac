import SwiftUI

struct MenuPanel: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 10) {
            Header()
            SessionCard()
            HStack(spacing: 8) {
                ClosedLidTile()
                VirtualDisplayTile()
            }
            if let update = state.updates.availableUpdate {
                UpdateBanner(update: update)
            }
            if let notice = state.notice {
                NoticeBanner(text: notice) { state.notice = nil }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            RemoteAccessCard()
            Footer()
        }
        .padding(12)
        .frame(width: 340)
        .animation(.snappy(duration: 0.25), value: state.notice)
        .onAppear { state.refreshRemoteAccess() }
    }
}

// MARK: - Header

private struct Header: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 9) {
            AppMark(size: 24)
            Text("Vigil")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            HStack(spacing: 5) {
                StatusDot(isOn: state.isActive, color: state.isPausedOnBattery ? .orange : .green)
                Text(state.isPausedOnBattery ? "Paused" : state.isActive ? "Awake" : "Idle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }
}

// MARK: - Session

private struct SessionCard: View {
    @Environment(AppState.self) private var state

    private let quick = [0, 30, 60, 120, 240]
    private let more = [5, 15, 45, 90, 180, 360, 480, 720, 1440]

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    PowerButton(isOn: state.isActive, isPaused: state.isPausedOnBattery) {
                        withAnimation(.snappy) { state.toggle() }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Keep Awake")
                            .font(.system(size: 15, weight: .semibold))
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(statusText(now: context.date))
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if state.isActive, let start = state.sessionStart, let end = state.sessionEnd {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                let total = end.timeIntervalSince(start)
                                let left = end.timeIntervalSince(context.date)
                                CapsuleProgress(value: left / max(total, 1))
                                    .padding(.top, 4)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 5) {
                    ForEach(quick, id: \.self) { minutes in
                        Chip(title: Format.short(minutes: minutes),
                             isSelected: state.isActive && state.sessionMinutes == minutes) {
                            withAnimation(.snappy) { state.start(minutes: minutes) }
                        }
                        .help(Format.duration(minutes: minutes))
                    }
                    Menu {
                        ForEach(more, id: \.self) { minutes in
                            Button(Format.duration(minutes: minutes)) { state.start(minutes: minutes) }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .background(
                                Capsule(style: .continuous).fill(
                                    isCustom ? AnyShapeStyle(Color.accentColor.gradient)
                                             : AnyShapeStyle(Color.primary.opacity(0.07)))
                            )
                            .foregroundStyle(isCustom ? Color.white : Color.primary)
                            .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(PressableStyle())
                    .menuIndicator(.hidden)
                    .help("More durations")
                }
            }
        }
    }

    private var isCustom: Bool {
        guard state.isActive, let m = state.sessionMinutes else { return false }
        return !quick.contains(m)
    }

    private func statusText(now: Date) -> String {
        guard state.isActive else { return "Your Mac sleeps normally" }
        if state.isPausedOnBattery { return "Paused on battery · resumes on power" }
        guard let end = state.sessionEnd else {
            let since = state.sessionStart.map { Format.clock(now.timeIntervalSince($0)) } ?? ""
            return "Indefinitely · \(since)"
        }
        return "\(Format.clock(end.timeIntervalSince(now))) remaining"
    }
}

private struct PowerButton: View {
    let isOn: Bool
    var isPaused = false
    let action: () -> Void
    private let _hovering = State<Bool>(initialValue: false)
    private var hovering: Bool { get { _hovering.wrappedValue } nonmutating set { _hovering.wrappedValue = newValue } }

    private var tint: Color { isPaused ? .orange : .accentColor }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isOn ? AnyShapeStyle(tint.gradient)
                               : AnyShapeStyle(Color.primary.opacity(hovering ? 0.13 : 0.09)))
                    .shadow(color: isOn ? tint.opacity(0.45) : .clear, radius: 10, y: 2)
                Image(systemName: "power")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.7))
            }
            .frame(width: 54, height: 54)
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.25), value: isOn)
        .accessibilityLabel(isOn ? "Stop keeping awake" : "Keep awake")
        .keyboardShortcut(.space, modifiers: [])
    }
}

// MARK: - Tiles

private struct ClosedLidTile: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let on = state.prefs.closedLidEnabled
        ToggleTile(
            title: "Closed Lid",
            subtitle: subtitle(on: on),
            systemName: on ? "laptopcomputer.slash" : "laptopcomputer",
            isOn: on,
            isBusy: state.lid.isBusy
        ) {
            withAnimation(.snappy) { state.setClosedLid(!on) }
        }
        .help("Keep the Mac awake with the lid closed, even without an external display.")
    }

    private func subtitle(on: Bool) -> String {
        if state.lid.isBusy { return "Authorizing…" }
        guard on else { return "Off" }
        if state.isPausedOnBattery { return "Paused on battery" }
        return state.lid.sleepDisabled ? "Lid can close" : "With sessions"
    }
}

private struct VirtualDisplayTile: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let mode = state.prefs.displayMode
        ToggleTile(
            title: "Virtual Display",
            subtitle: subtitle,
            systemName: state.display.isActive ? "display" : "rectangle.dashed",
            isOn: mode != .off
        ) {
            // Tap switches between Off and Automatic; Always On lives in the context menu.
            withAnimation(.snappy) { state.setDisplayMode(mode == .off ? .automatic : .off) }
        }
        .contextMenu { ResolutionMenuItems() }
        .help("Automatic: connects only when the lid is closed and no other display is attached. Right-click for more.")
    }

    private var subtitle: String {
        if let preset = state.display.activePreset {
            return "\(preset.width)×\(preset.height)\(state.display.activeHiDPI ? " · HiDPI" : "")"
        }
        switch state.prefs.displayMode {
        case .off: return "Off"
        case .automatic: return "Auto · standby"
        case .always: return "Connecting…"
        }
    }
}

struct ResolutionMenuItems: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var prefs = state.prefs
        Picker("Mode", selection: Binding(
            get: { state.prefs.displayMode },
            set: { state.setDisplayMode($0) }
        )) {
            ForEach(VirtualDisplayMode.allCases) { Text($0.title).tag($0) }
        }
        Divider()
        Picker("Resolution", selection: $prefs.displayPresetID) {
            ForEach(DisplayPreset.all) { Text("\($0.label)  ·  \($0.note)").tag($0.id) }
        }
        .onChange(of: prefs.displayPresetID) { state.displaySettingsChanged() }
        Toggle("HiDPI (Retina)", isOn: $prefs.displayHiDPI)
            .onChange(of: prefs.displayHiDPI) { state.displaySettingsChanged() }
        Divider()
        Button("Display Settings…") { SystemMonitor.openDisplaySettings() }
    }
}

// MARK: - Remote access

private struct RemoteAccessCard: View {
    @Environment(AppState.self) private var state
    private let _copied = State<Bool>(initialValue: false)
    private var copied: Bool { get { _copied.wrappedValue } nonmutating set { _copied.wrappedValue = newValue } }

    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Remote Access")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        SystemMonitor.openSharingSettings()
                    } label: {
                        HStack(spacing: 2) {
                            Text("Sharing")
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
                row("Screen Sharing", on: state.screenSharingOn)
                row("Remote Login (SSH)", on: state.remoteLoginOn)

                if let host = state.hostName, state.screenSharingOn {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("vnc://\(host)", forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "link")
                            Text("vnc://\(host)")
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                    .help("Copy address")
                }
            }
        }
    }

    private func row(_ title: String, on: Bool) -> some View {
        HStack(spacing: 7) {
            StatusDot(isOn: on)
            Text(title).font(.system(size: 12))
            Spacer()
            Text(on ? "On" : "Off")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Update, notice & footer

private struct UpdateBanner: View {
    let update: UpdateChecker.Update

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
            Text("Vigil \(update.version) is available")
                .font(.system(size: 11.5, weight: .medium))
            Spacer(minLength: 0)
            Button("Download") { NSWorkspace.shared.open(update.downloadURL) }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.accentColor.opacity(0.12)))
    }
}


private struct NoticeBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

private struct Footer: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack {
            Button {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: {
                Label("Settings…", systemImage: "gearshape")
            }
            .keyboardShortcut(",", modifiers: .command)
            Spacer()
            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(.plain)
        .labelStyle(.titleAndIcon)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}
