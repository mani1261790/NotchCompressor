import SwiftUI

/// A full-width settings action, with its description inside the hit target.
struct SettingsActionRow: View {
    let title: String
    let symbol: String
    var detail: String? = nil
    var destinationSymbol = "chevron.right"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(.tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.callout.weight(.medium))
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Image(systemName: destinationSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .modifier(SettingsActionRowStyle())
        .modifier(PointingHandCursor())
    }
}

private struct SettingsActionRowStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 12))
        } else {
            content.buttonStyle(.plain)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

/// Keep cursor ownership balanced when a control is disabled or removed mid-hover.
struct PointingHandCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var ownsCursor = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active where isEnabled:
                    if !ownsCursor {
                        NSCursor.pointingHand.push()
                        ownsCursor = true
                    } else {
                        NSCursor.pointingHand.set()
                    }
                default:
                    releaseCursor()
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { releaseCursor() }
            }
            .onDisappear { releaseCursor() }
    }

    private func releaseCursor() {
        guard ownsCursor else { return }
        NSCursor.pop()
        ownsCursor = false
    }
}

/// Native Liquid Glass on Tahoe, with the same rounded controls on older macOS.
struct CapsuleControlStyle: ViewModifier {
    var prominent = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(.accentColor)
            } else {
                content.buttonStyle(.glass).buttonBorderShape(.capsule)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            } else {
                content.buttonStyle(.bordered).buttonBorderShape(.capsule)
            }
        }
    }
}

extension View {
    func capsuleControl(prominent: Bool = false) -> some View {
        modifier(CapsuleControlStyle(prominent: prominent))
    }
}

struct IconControl: View {
    let title: String
    let symbol: String
    var prominent = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 36)
        }
        .modifier(CircularControlStyle(prominent: prominent))
        .help(title)
        .accessibilityLabel(title)
    }
}

struct GlassCircleSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content.background(.regularMaterial, in: Circle())
        }
    }
}

struct CircularControlStyle: ViewModifier {
    var prominent = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass).buttonBorderShape(.circle)
                .tint(prominent ? Color.accentColor : nil)
                .controlSize(.regular)
        } else {
            content.buttonStyle(.plain)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
    }
}

/// NSMenu does not adopt Button's border shape; supply the surface explicitly.
struct GlassCapsuleSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

extension View {
    func capsuleMenu() -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize().padding(.horizontal, 12).padding(.vertical, 8)
            .modifier(GlassCapsuleSurface())
    }
}

/// A single-selection menu with a Liquid Glass surface and native checkmarks.
struct GlassMenuPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let values: [Value]
    let label: (Value) -> String

    var body: some View {
        LabeledContent(title) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(values, id: \.self) { value in
                        Text(label(value)).tag(value)
                    }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 8) {
                    Text(label(selection))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
            }
            .capsuleMenu()
            .accessibilityLabel(title)
            .accessibilityValue(label(selection))
        }
    }
}
