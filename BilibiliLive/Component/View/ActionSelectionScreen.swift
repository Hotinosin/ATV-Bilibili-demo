import SwiftUI
import UIKit

@MainActor final class ActionSelectionState: ObservableObject {
    enum Layout { case row, grid }
    let title: String
    let layout: Layout
    let choices: [HorizontalChoice]
    @Published private(set) var message: String?
    private(set) var isActive = true

    init(title: String, options: [String], message: String? = nil, layout: Layout = .grid) {
        self.title = title
        self.layout = layout
        choices = options.enumerated().map { HorizontalChoice(id: String($0.offset), title: $0.element) }
        self.message = message
    }

    func updateMessage(_ message: String) {
        guard isActive else { return }
        self.message = message
    }

    func finish() -> Bool {
        guard isActive else { return false }
        isActive = false
        return true
    }
}

struct ActionSelectionScreen: View {
    @ObservedObject var state: ActionSelectionState
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 32) {
            Text(state.title).font(.title2)
            if let message = state.message { Text(message).foregroundStyle(.secondary) }
            if state.layout == .row {
                HStack(spacing: 32) {
                    ForEach(state.choices) { choice in
                        choiceButton(choice)
                    }
                }
                .frame(width: 600)
            } else {
                ScrollView(.vertical) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 4), spacing: 28) {
                        ForEach(state.choices) { choice in
                            choiceButton(choice)
                        }
                    }
                    .padding(24)
                }
                .frame(height: min(500, CGFloat((state.choices.count + 3) / 4) * 100 + 48))
                .scrollViewportFade()
            }
            Button(action: cancel) {
                Text("取消").font(.system(size: 32, weight: .medium)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .frame(width: state.layout == .row ? 600 : nil)
            .padding(.horizontal, state.layout == .grid ? 24 : 0)
        }
        .detailModalStyle()
        .accessibilityIdentifier("action.selection")
        .onExitCommand(perform: cancel)
    }

    private func choiceButton(_ choice: HorizontalChoice) -> some View {
        Button {
            guard let index = Int(choice.id), state.finish() else { return }
            onSelect(index)
            dismiss()
        } label: {
            Text(choice.title)
                .font(.system(size: 32, weight: .medium))
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
    }

    private func cancel() {
        guard state.finish() else { return }
        onCancel()
        dismiss()
    }
}

extension View {
    func detailModalStyle() -> some View {
        self.frame(width: 1200)
            .padding(60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.thickMaterial)
    }
}

final class ActionSelectionViewController: UIHostingController<ActionSelectionScreen> {
    init(state: ActionSelectionState, onSelect: @escaping (Int) -> Void, onCancel: @escaping () -> Void = {}) {
        super.init(rootView: ActionSelectionScreen(state: state, onSelect: onSelect, onCancel: onCancel))
        modalPresentationStyle = .overFullScreen
        view.backgroundColor = .clear
        restoresFocusAfterTransition = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Native dismissal can bypass the screen's explicit cancel action.
        if isBeingDismissed, rootView.state.finish() { rootView.onCancel() }
    }
}
