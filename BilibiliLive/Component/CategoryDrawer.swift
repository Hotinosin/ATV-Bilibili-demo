import SwiftUI

enum SidebarMenuMetrics {
    static let rowHeight: CGFloat = 56
    static let fontSize: CGFloat = 26
    static let focusScale: CGFloat = 1.02
    static let rowSpacing: CGFloat = 10
    static let inset: CGFloat = 24
    static let horizontalInset: CGFloat = 24
    static let expandedLeading: CGFloat = 40
    static let collapsedVisibleWidth: CGFloat = 32
    static let topInset: CGFloat = 60
    static let bottomInset: CGFloat = 20
    static func drawerLeading(width: CGFloat, isFocused: Bool) -> CGFloat {
        isFocused ? expandedLeading : collapsedVisibleWidth - width
    }
}

struct SidebarDrawerSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 30)
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.24), radius: 6, x: 2, y: 2)
            }
            .environment(\.colorScheme, .dark)
    }
}

struct SidebarDrawerRowStyle: ViewModifier {
    let focused: Bool
    var cornerRadius: CGFloat? = nil

    func body(content: Content) -> some View {
        content
            .foregroundStyle(focused ? Color.black : Color.white)
            .background {
                if let cornerRadius {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(focused ? Color.white : Color.white.opacity(0.12))
                } else {
                    Capsule().fill(focused ? Color.white : Color.white.opacity(0.12))
                }
            }
            .scaleEffect(focused ? SidebarMenuMetrics.focusScale : 1)
    }
}

@MainActor final class CategoryDrawerState: ObservableObject {
    @Published var titles: [String] = []
    @Published var selected = 0
    @Published var focusRequest = 0
}

struct CategoryDrawer: View {
    @ObservedObject var state: CategoryDrawerState
    let onSelect: (Int) -> Void
    let onFocus: (Int?) -> Void
    let onReady: () -> Void
    let onContent: () -> Void
    var onBack: (() -> Void)? = nil
    @FocusState private var focused: Int?
    @State private var reportedReady = false

    var body: some View {
        ScrollView {
            VStack(spacing: SidebarMenuMetrics.rowSpacing) {
                ForEach(state.titles.indices, id: \.self) { index in
                    Button { onSelect(index) } label: {
                        Text(state.titles[index])
                            .font(.system(size: SidebarMenuMetrics.fontSize))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18).frame(height: SidebarMenuMetrics.rowHeight)
                            .modifier(SidebarDrawerRowStyle(focused: focused == index))
                    }
                    .buttonStyle(CategoryButtonStyle())
                    .focusEffectDisabled()
                    .focused($focused, equals: index)
                    .accessibilityIdentifier("category.option.\(index)")
                    .accessibilityAddTraits(state.selected == index ? .isSelected : [])
                }
            }
            .padding(.vertical, SidebarMenuMetrics.inset)
            .padding(.horizontal, SidebarMenuMetrics.horizontalInset)
        }
        .scrollViewportFade(reservesVerticalSpace: false)
        .modifier(SidebarDrawerSurface())
        .onAppear {
            guard !reportedReady else { return }
            reportedReady = true
            onReady()
        }
        .onChange(of: focused) { _, value in onFocus(value) }
        .onChange(of: state.focusRequest) { _, _ in focused = state.selected }
        .onMoveCommand { direction in
            if direction == .right { onContent() }
            if direction == .left {
                NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
            }
        }
        .onExitCommand {
            if let onBack { onBack() }
            else { NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil) }
        }
    }
}

private struct CategoryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
