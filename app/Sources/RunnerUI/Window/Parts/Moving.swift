import SwiftUI

extension View {
    /// Lets the user drag a row to the place of another one. The context menu
    /// does the same without dragging.
    func movable<Item: Identifiable>(_ item: Item, in items: Binding<[Item]>) -> some View {
        func key(_ item: Item) -> String { String(describing: item.id) }
        func move(_ moved: String, to target: Int?) {
            guard let from = items.wrappedValue.firstIndex(where: { key($0) == moved }), let target, from != target,
                  items.wrappedValue.indices.contains(target) else { return }
            withAnimation(.snappy) { items.wrappedValue.insert(items.wrappedValue.remove(at: from), at: target) }
        }
        let place = items.wrappedValue.firstIndex { key($0) == key(item) }
        return contentShape(.rect)
            .draggable(key(item))
            .dropDestination(for: String.self) { dropped, _ in
                dropped.first.map { move($0, to: place) }
                return true
            }
            .contextMenu {
                Button("Move Up", systemImage: "arrow.up") { move(key(item), to: place.map { $0 - 1 }) }.disabled(place == 0)
                Button("Move Down", systemImage: "arrow.down") { move(key(item), to: place.map { $0 + 1 }) }
                    .disabled(place == items.wrappedValue.indices.last)
            }
    }
}
