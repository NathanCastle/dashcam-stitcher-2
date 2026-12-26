import SwiftUI

/// Every keyboard shortcut with a button, in one place so menus and hints always agree.
struct Shortcut: Hashable {
    let key: KeyEquivalent
    var modifiers: EventModifiers = .command

    static let addFootage = Self(key: "o")
    static let startOver = Self(key: "n", modifiers: [.command, .shift])
    static let export = Self(key: "e")

    static let split = Self(key: "b")
    static let merge = Self(key: "j")
    static let duplicate = Self(key: "d")
    static let hide = Self(key: "h", modifiers: [.command, .shift])
    static let mute = Self(key: "m", modifiers: [.command, .shift])
    static let muteLine = Self(key: "m", modifiers: [.command, .control])
    static let applyToRest = Self(key: "r", modifiers: [.command, .shift])
    static let delete = Self(key: .delete, modifiers: [])

    static let addText = Self(key: "t", modifiers: [.command, .control])
    static let addBlur = Self(key: "b", modifiers: [.command, .control])
    static let addBlock = Self(key: "k", modifiers: [.command, .control])
    static let enhance = Self(key: "e", modifiers: [.command, .shift])
    static let superEnhance = Self(key: "e", modifiers: [.command, .option])
    static let straighten = Self(key: "l", modifiers: [.command, .shift])
    static let blurStamp = Self(key: "b", modifiers: [.command, .shift])
    static let cropStamp = Self(key: "k", modifiers: [.command, .shift])

    static let zoomIn = Self(key: "+")
    static let zoomOut = Self(key: "-")
    static let zoomToFit = Self(key: "0")

    /// ⌘1 and up, for the first nine.
    static func layout(_ index: Int) -> Self? { numbered(index + 1, .command) }
    /// ⌥⌘0 for none, then ⌥⌘1 and up.
    static func mini(_ index: Int) -> Self? { numbered(index, [.command, .option]) }
    static func sound(_ index: Int) -> Self? { numbered(index + 1, [.command, .control]) }

    private static func numbered(_ number: Int, _ modifiers: EventModifiers) -> Self? {
        (0...9).contains(number) ? Self(key: KeyEquivalent(Character("\(number)")), modifiers: modifiers) : nil
    }

    var keyboardShortcut: KeyboardShortcut { KeyboardShortcut(key, modifiers: modifiers) }

    /// One for each key, in the order macOS shows them.
    var keys: [String] {
        let held: [(EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let name = switch key {
        case .delete: "⌫"
        case "-": "−"
        default: String(key.character).uppercased()
        }
        return held.filter { modifiers.contains($0.0) }.map(\.1) + [name]
    }

    var symbols: String { keys.joined() }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.symbols == rhs.symbols }
    func hash(into hasher: inout Hasher) { hasher.combine(symbols) }
}

extension View {
    func keyboardShortcut(_ shortcut: Shortcut?) -> some View { keyboardShortcut(shortcut?.keyboardShortcut) }

    /// Shows what a control does, and its keys, while the pointer rests on it. Needs `showsShortcutHints` around it.
    func shortcutHint(_ title: String, _ detail: String?, _ shortcuts: Shortcut?...) -> some View {
        modifier(ShortcutHintSource(hint: ShortcutHint(title: title, detail: detail, shortcuts: shortcuts.compactMap(\.self))))
    }

    /// Gives hints from the controls inside this view a place to appear, just above it.
    func showsShortcutHints() -> some View {
        overlayPreferenceValue(ShortcutHintKey.self) { shown in
            GeometryReader { geometry in
                ZStack {
                    if let shown {
                        HintPlacement(target: geometry[shown.anchor]) { ShortcutHintBubble(hint: shown.hint) }
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: shown?.hint)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct ShortcutHint: Hashable {
    let title: String
    let detail: String?
    let shortcuts: [Shortcut]
}

private struct ShortcutHintKey: PreferenceKey {
    struct Shown {
        let hint: ShortcutHint
        let anchor: Anchor<CGRect>
    }

    static let defaultValue: Shown? = nil
    static func reduce(value: inout Shown?, nextValue: () -> Shown?) { value = value ?? nextValue() }
}

private struct ShortcutHintSource: ViewModifier {
    let hint: ShortcutHint
    @State private var isHovering = false
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .onHover { isHovering = $0 }
            .task(id: isHovering) {
                // A pointer that's only passing through shouldn't set anything off.
                if isHovering { try? await Task.sleep(for: .milliseconds(350)) }
                if !Task.isCancelled { isShown = isHovering }
            }
            .anchorPreference(key: ShortcutHintKey.self, value: .bounds) { isShown ? .init(hint: hint, anchor: $0) : nil }
            .accessibilityHint(hint.detail ?? "")
    }
}

/// Centres a hint above its control, but keeps it inside the window.
private struct HintPlacement: Layout {
    let target: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let x = min(max(target.midX - size.width / 2, 8), max(bounds.width - size.width - 8, 8))
            view.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY + target.minY - size.height - 8), proposal: .init(size))
        }
    }
}

private struct ShortcutHintBubble: View {
    let hint: ShortcutHint

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Text(hint.title).font(.callout.weight(.medium))
                ForEach(hint.shortcuts, id: \.self) { shortcut in
                    HStack(spacing: 3) {
                        ForEach(Array(shortcut.keys.enumerated()), id: \.offset) { KeyCap(name: $0.element) }
                    }
                }
            }
            if let detail = hint.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}

private struct KeyCap: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.system(.caption, design: .rounded, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(minWidth: 18, minHeight: 18)
            .background(.quaternary, in: .rect(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary) }
    }
}
