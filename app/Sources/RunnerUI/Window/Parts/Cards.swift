import RunnerKit
import SwiftUI

// The surfaces that the pages of the window are made of.

/// The round sign of a Mac. It is filled while the Mac works.
struct StateBadge: View {
    var state: MachineState
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: state.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(state.isBusy ? .sign : state.color)
            .frame(width: size, height: size)
            .background(state.color.opacity(state.isBusy ? 1 : 0.18), in: .circle)
            .contentTransition(.symbolEffect(.replace))
    }
}

/// A scrolling page of cards.
struct CardPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            // The same room as in a form, so that nothing jumps between two pages.
            VStack(alignment: .leading, spacing: 26) { content }
                .padding(20)
                .frame(maxWidth: 860).frame(maxWidth: .infinity)
        }
    }
}

extension View {
    /// In the middle of a page. The scroll view lets it fit into a small window,
    /// and keeps the window from drawing a line below the toolbar.
    func wholePage() -> some View {
        ScrollView { frame(maxWidth: .infinity) }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
    }
}

/// One rounded surface, like a section of a settings form.
struct Card<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Surface())
    }
}

/// The rows of a card, with a line between each two.
struct Rows<Content: View>: View {
    /// How far a row of a form is from the edge of its section.
    static var inset: CGFloat { 10 }

    /// Where the words of a row begin, behind its icon.
    var indent: CGFloat = 0
    /// For a list without an end. It guesses the height of what is out of sight, so the page may jump a little.
    /// Not below other cards: on the Overview, the guesses never settled at some sizes of the window, and the app hung.
    var isLong = false
    @ViewBuilder var content: Content

    var body: some View {
        Card(padding: 0) {
            Group(subviews: content) { rows in
                if isLong { LazyVStack(spacing: 0) { lined(rows) } } else { VStack(spacing: 0) { lined(rows) } }
            }
        }
    }

    private func lined(_ rows: SubviewsCollection) -> some View {
        ForEach(rows) { row in
            if row.id != rows.first?.id { RowLine(indent: indent) }
            row
        }
    }
}

/// The line between two rows, as long as in a form.
struct RowLine: View {
    var indent: CGFloat = 0

    var body: some View {
        Rectangle().fill(Color.hairline).frame(height: 1)
            .padding(.leading, Rows<EmptyView>.inset + indent).padding(.trailing, Rows<EmptyView>.inset)
    }
}

extension View {
    /// The room around what stands in a row.
    func rowRoom(_ height: CGFloat = 9) -> some View {
        padding(.horizontal, Rows<EmptyView>.inset).padding(.vertical, height)
    }
}

/// A row that opens something. It lights up while it is pointed at.
struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(label: configuration.label, isPressed: configuration.isPressed) }

    private struct Row: View {
        var label: ButtonStyleConfiguration.Label
        var isPressed: Bool
        @State private var isPointed = false

        var body: some View {
            label
                .background(.primary.opacity(isPressed ? 0.09 : isPointed ? 0.05 : 0))
                .contentShape(.rect)
                .onHover { isPointed = $0 }
        }
    }
}

/// A button for what the user cannot take back. macOS shows that only in
/// menus and in questions.
struct RiskyButton: View {
    var title: String
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, action: @escaping () -> Void) { (self.title, self.action) = (title, action) }

    var body: some View {
        Button(role: .destructive, action: action) { Text(title).foregroundStyle(Color.failed.opacity(isEnabled ? 1 : 0.5)) }
    }
}

/// At the end of a row that opens a page.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

/// What a card is painted on: the soft fill of a section in a form.
struct Surface: ViewModifier {
    static let radius: CGFloat = 12
    /// A line around it, for example while it is pointed at.
    var border: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        content
            .background(Color.card, in: shape)
            .clipShape(shape)
            .overlay { if let border { shape.strokeBorder(border, lineWidth: 1.5) } }
    }
}

/// A heading above a card, with room for a control at its end.
struct Titled<Trailing: View, Content: View>: View {
    var title: String
    /// Stands behind the title when it matters.
    var count: Int?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        (self.title, self.count, self.trailing, self.content) = (title, count, trailing(), content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                if let count { CountBadge(count: count) }
                Spacer()
                trailing
            }
            .padding(.horizontal, Rows<EmptyView>.inset)
            content
        }
    }
}

/// One number with its name.
struct StatTile: View {
    var title: String
    var value = ""
    /// Counts up from here instead of showing a value.
    var start: Date?
    var detail: String?
    var tint: Color?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                if let start {
                    JobClock(start: start, size: 22, weight: .semibold, design: .rounded)
                } else {
                    Text(value).font(.system(size: 22, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
                }
                Text(detail ?? " ").font(.caption).foregroundStyle(tint ?? .secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
