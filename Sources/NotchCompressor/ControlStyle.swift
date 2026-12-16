import SwiftUI

struct ButtonFramesKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

struct PointingHandCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        cursor(content).background {
            if isEnabled {
                GeometryReader { proxy in
                    Color.clear.preference(key: ButtonFramesKey.self, value: [proxy.frame(in: .global)])
                }
            }
        }
    }

    @ViewBuilder private func cursor(_ content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(isEnabled ? .link : nil)
        } else {
            content.background {
                if isEnabled { HandCursorRegion() }
            }
        }
    }
}

private struct HandCursorRegion: NSViewRepresentable {
    final class Region: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(visibleRect, cursor: .pointingHand)
        }
    }
    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ nsView: Region, context: Context) {}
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

/// Keep the visible capsule and the native popup's hit area identical.
struct CapsulePicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let values: [Value]
    let label: (Value) -> String
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol) }
            Text(label(selection))
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .fixedSize().padding(.horizontal, 12).padding(.vertical, 8)
        .modifier(GlassCapsuleSurface())
        .accessibilityHidden(true)
        .overlay {
            NativePopup(title: title, labels: values.map(label), index: values.firstIndex(of: selection)) { index in
                guard values.indices.contains(index) else { return }
                selection = values[index]
            }
        }
    }
}

private struct NativePopup: NSViewRepresentable {
    let title: String
    let labels: [String]
    let index: Int?
    let select: (Int) -> Void

    final class Coordinator: NSObject {
        var select: ((Int) -> Void)?
        @objc func changed(_ sender: NSPopUpButton) { select?(sender.indexOfSelectedItem) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isTransparent = true
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.select = select
        button.setAccessibilityLabel(title)
        button.isEnabled = context.environment.isEnabled
        if button.itemTitles != labels {
            button.removeAllItems()
            button.addItems(withTitles: labels)
        }
        if button.indexOfSelectedItem != (index ?? -1) { button.selectItem(at: index ?? -1) }
    }
}

struct GlassMenuPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let values: [Value]
    let label: (Value) -> String

    var body: some View {
        LabeledContent(title) {
            CapsulePicker(title: title, selection: $selection, values: values, label: label)
        }
    }
}
