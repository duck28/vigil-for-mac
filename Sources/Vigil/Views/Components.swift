import SwiftUI

// MARK: - Window

/// Keeps the menu bar window as tall as its content. Apps linked against the macOS 14 SDK,
/// like Vigil's builds, otherwise keep the old window height when the content changes on
/// macOS 27, which leaves see-through margins above and below the panel.
struct WindowHeightFitter: NSViewRepresentable {
    let height: CGFloat

    final class FitterView: NSView {
        var height: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            fit()
        }

        func fit() {
            // Resizing during a SwiftUI layout pass isn't allowed, so wait for it to end.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, height > 0 else { return }
                var frame = window.frame
                guard abs(frame.height - height) > 0.5 else { return }
                frame.origin.y = frame.maxY - height // stay attached to the menu bar
                frame.size.height = height
                window.setFrame(frame, display: true)
            }
        }
    }

    func makeNSView(context: Context) -> FitterView { FitterView() }

    func updateNSView(_ view: FitterView, context: Context) {
        view.height = height.rounded(.up) // windows only take whole points
        view.fit()
    }
}

// MARK: - Surfaces

/// A soft, mode-adaptive card in the style of Control Center modules.
struct Card<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
    }
}

/// Circular glyph that fills with the accent color when on.
struct GlyphBadge: View {
    let systemName: String
    let isOn: Bool
    var size: CGFloat = 28
    var tint: Color = .accentColor

    var body: some View {
        ZStack {
            Circle().fill(isOn ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.1)))
            Image(systemName: systemName)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.75))
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .animation(.snappy(duration: 0.25), value: isOn)
    }
}

/// Control Center–style toggle tile.
struct ToggleTile: View {
    let title: String
    let subtitle: String
    let systemName: String
    let isOn: Bool
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Card(padding: 10) {
                HStack(spacing: 8) {
                    ZStack {
                        GlyphBadge(systemName: systemName, isOn: isOn)
                        if isBusy { ProgressView().controlSize(.small).tint(.white) }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(isBusy)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Small rounded "chip" used for duration choices.
struct Chip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(Color.accentColor.gradient)
                                         : AnyShapeStyle(Color.primary.opacity(0.07)))
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Small status dot with label.
struct StatusDot: View {
    let isOn: Bool
    var color: Color = .green
    var body: some View {
        Circle()
            .fill(isOn ? color : Color.secondary.opacity(0.5))
            .frame(width: 7, height: 7)
            .shadow(color: isOn ? color.opacity(0.6) : .clear, radius: 3)
    }
}

/// Brand mark used in the header and About pane.
struct AppMark: View {
    var size: CGFloat = 26
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.34, blue: 0.95),
                                          Color(red: 0.07, green: 0.10, blue: 0.32)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                Image(systemName: "cup.and.heat.waves.fill")
                    .font(.system(size: size * 0.5, weight: .medium))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
    }
}

/// Thin capsule progress bar that draws identically in every context.
struct CapsuleProgress: View {
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Color.accentColor.gradient)
                    .frame(width: max(4, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 4)
        .animation(.linear(duration: 1), value: value)
    }
}

// MARK: - Formatting

enum Format {
    static func clock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.up)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func duration(minutes: Int) -> String {
        switch minutes {
        case 0: return "Indefinitely"
        case ..<60: return "\(minutes) min"
        case let m where m % 60 == 0: return m == 60 ? "1 hour" : "\(m / 60) hours"
        default: return "\(minutes / 60) h \(minutes % 60) min"
        }
    }

    static func short(minutes: Int) -> String {
        switch minutes {
        case 0: return "∞"
        case ..<60: return "\(minutes)m"
        default: return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h\(minutes % 60)"
        }
    }
}
