import SwiftUI

// Rows of a form, and what the user types into.

/// The frame of a field on a card. Without one, it looks like plain words.
struct FieldFrame: ViewModifier {
    var isFocused: Bool
    var fill = Color(nsColor: .textBackgroundColor)

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        content
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(isFocused ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator), lineWidth: isFocused ? 2 : 1) }
            .animation(.snappy(duration: 0.15), value: isFocused)
    }
}

/// A field at the end of a row.
struct InputField: View {
    static var width: CGFloat { 240 }

    var title: String
    var prompt = ""
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt)).textFieldStyle(.plain).labelsHidden().focused($isFocused)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 9).frame(width: Self.width, height: 28).modifier(FieldFrame(isFocused: isFocused))
    }
}

/// A text field that hands its text over on Return or when the user leaves
/// it, so that half a word is never saved.
struct CommitField: View {
    var title: String
    var prompt = ""
    @Binding var text: String
    var width = InputField.width
    var alignment = TextAlignment.leading
    /// Follows every letter, for a view that shows what the text would do.
    var typed: Binding<String>?
    @State private var draft: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(title, text: Binding(get: { draft ?? text }, set: { draft = $0 }), prompt: Text(prompt))
            .textFieldStyle(.plain).labelsHidden()
            .multilineTextAlignment(alignment)
            .focused($isFocused)
            .onSubmit(commit)
            .onChange(of: isFocused) { if !isFocused { commit() } }
            .onChange(of: draft ?? text, initial: true) { typed?.wrappedValue = $1 }
            .padding(.horizontal, 9).frame(width: width, height: 28).modifier(FieldFrame(isFocused: isFocused))
    }

    private func commit() {
        if let draft, draft != text { text = draft }
        draft = nil
    }
}

/// A row of a form: a title, what it means, and the control.
struct SettingRow<Control: View>: View {
    var title: String
    var detail: String?
    @ViewBuilder var control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        (self.title, self.detail, self.control) = (title, detail, control())
    }

    var body: some View {
        LabeledContent {
            control
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

/// A page on the web, with what it is for.
struct LinkRow: View {
    var icon: Icon?
    var title: String
    var detail: String
    var url: URL

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                if let icon { Image(systemName: icon.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.running).frame(width: 20) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    Text(detail).font(.subheadline).foregroundStyle(Color.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 12)
                Image(systemName: "arrow.up.right").foregroundStyle(Color.secondary)
            }
            // A row of a form has its own room.
            .padding(.horizontal, icon == nil ? 0 : Rows<EmptyView>.inset).padding(.vertical, icon == nil ? 4 : 9)
            .contentShape(.rect)
        }
        .buttonStyle(.plain).help(url.absoluteString)
        .accessibilityElement(children: .combine).accessibilityHint("Opens in your browser")
    }
}
