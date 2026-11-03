import SwiftUI

@MainActor final class SegmentTabsState: ObservableObject {
    @Published var titles: [String] = []
    @Published var selected = 0
    @Published var focusRequest = 0
}

struct SegmentTabsView: View {
    @ObservedObject var state: SegmentTabsState
    var fontSize: CGFloat = 24
    let onSelect: (Int) -> Void
    let onReady: () -> Void
    let onMove: (MoveCommandDirection) -> Void
    let onFocusChanged: (Bool) -> Void
    @State private var reportedReady = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Picker("分类", selection: $state.selected) {
            ForEach(state.titles.indices, id: \.self) { index in
                Text(state.titles[index]).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .focused($isFocused)
        .font(.system(size: fontSize, weight: .bold))
        .scaleEffect(0.8)
        .frame(height: 64)
        .fixedSize(horizontal: true, vertical: false)
        .onChange(of: state.selected) { _, index in onSelect(index) }
        .onChange(of: isFocused) { _, focused in onFocusChanged(focused) }
        .task(id: state.focusRequest) {
            guard state.focusRequest > 0 else { return }
            // Reapply a request made while the sidebar still owned system focus.
            isFocused = false
            await Task.yield()
            guard !Task.isCancelled else { return }
            isFocused = true
        }
        .onMoveCommand(perform: onMove)
        .onAppear {
            guard !reportedReady else { return }
            reportedReady = true
            onReady()
        }
    }
}
