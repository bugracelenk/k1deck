import SwiftUI

enum PanelStyle {
    static let width: CGFloat = 400
    static let cornerRadius: CGFloat = 20
    static let cardRadius: CGFloat = 14
    static let spacing: CGFloat = 10
}

extension View {
    /// A slightly lighter rounded surface with a thin border, on the panel's glass.
    func card() -> some View {
        let shape = RoundedRectangle(cornerRadius: PanelStyle.cardRadius, style: .continuous)
        return padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(.primary.opacity(0.06)))
            .overlay(shape.strokeBorder(.primary.opacity(0.1)))
    }
}

/// A button that is only its accent-colored text or symbol.
struct AccentButtonStyle: PrimitiveButtonStyle {
    /// Taken back above and below in the layout, so that a row is hardly taller than its text. Outside the
    /// button, which keeps its full height for clicks.
    private static let overhang: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(Label())
            .padding(.vertical, -Self.overhang)
    }

    private struct Label: ButtonStyle {
        /// The least width and height that takes a click. Some symbols are only a few points high.
        private static let hitSide: CGFloat = 24

        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .padding(.horizontal, 2)
                .frame(minWidth: Self.hitSide, minHeight: Self.hitSide)
                .contentShape(.rect)
        }
    }
}

/// A question with its two answers, in place of an alert.
struct ConfirmationRow: View {
    let question: String
    let answer: String
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack {
            Text(question).font(.callout.weight(.semibold))
            Spacer()
            Button("Cancel", action: cancel)
                .buttonStyle(AccentButtonStyle())
            Button(answer, role: .destructive, action: confirm)
        }
    }
}
