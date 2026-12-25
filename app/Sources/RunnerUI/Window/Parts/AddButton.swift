import SwiftUI

/// The button under a list that adds one more. A form pulls the plus and the words apart.
struct AddButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, systemImage: "plus", action: action).labelIconToTitleSpacing(4)
    }
}
