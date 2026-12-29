import SwiftUI

struct FeedContextAction {
    let title: String
    var role: ButtonRole? = nil
    let perform: () -> Void
}

extension View {
    func feedContextMenu(actions: () -> [FeedContextAction]) -> some View {
        contextMenu {
            let items = actions()
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Button(item.title, role: item.role, action: item.perform)
            }
        }
    }
}
