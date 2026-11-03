import SwiftUI

@MainActor final class MainSidebarState: ObservableObject {
    struct Item {
        let title: String
        let icon: UIImage?
    }

    @Published var items: [Item] = []
    @Published var selectedIndex = 0
    @Published var userName = ""
    @Published var avatarURL: URL?
    @Published var isExpanded = false
    @Published var showsReturnIndicator = false
    @Published var focusRequest = 0

    var selectedTitle: String {
        items.indices.contains(selectedIndex) ? items[selectedIndex].title : "主页"
    }
}

struct MainSidebarView: View {
    @ObservedObject var state: MainSidebarState
    let onSelect: (Int) -> Void
    let onFocus: (Int?) -> Void
    let onAccount: () -> Void
    let onContent: () -> Void
    @FocusState private var focused: Int?

    var body: some View {
        GeometryReader { geometry in
            Group {
                if state.isExpanded {
                    ScrollView {
                        VStack(spacing: 20) {
                            accountButton
                            VStack(spacing: SidebarMenuMetrics.rowSpacing) {
                                ForEach(state.items.indices, id: \.self) { index in
                                    menuButton(at: index)
                                }
                            }
                        }
                        .padding(.vertical, SidebarMenuMetrics.inset)
                        .padding(.horizontal, SidebarMenuMetrics.horizontalInset)
                    }
                    .scrollClipDisabled()
                    .scrollViewportFade(reservesVerticalSpace: false)
                    .accessibilityIdentifier("sidebar.panel")
                    .frame(width: 320, height: min(1020, max(0, geometry.size.height - 40)))
                    .sidebarSurface(cornerRadius: 40)
                    .onAppear { focused = state.selectedIndex }
                    .onMoveCommand { direction in
                        if direction == .right { onContent() }
                    }
                    .onExitCommand(perform: onContent)
                } else {
                    HStack(spacing: 12) {
                        if state.showsReturnIndicator {
                            Image(systemName: "chevron.compact.left")
                                .accessibilityHidden(true)
                        }
                        if state.items.indices.contains(state.selectedIndex),
                           let icon = state.items[state.selectedIndex].icon {
                            Image(uiImage: icon)
                                .renderingMode(.template)
                                .resizable().scaledToFit()
                                .frame(width: 28, height: 28)
                                .accessibilityHidden(true)
                        }
                        Text(state.selectedTitle)
                            .font(.system(size: 22, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color("titleColor"))
                    .padding(.horizontal, 20)
                    .frame(width: 200, height: 64)
                    .sidebarSurface(cornerRadius: 30)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("sidebar.collapsedTitle")
                }
            }
            .padding(20)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: state.focusRequest) { _, _ in
            focused = state.selectedIndex
        }
        .onChange(of: state.isExpanded) { _, expanded in
            if !expanded { focused = nil }
        }
        .onChange(of: focused) { _, index in onFocus(index) }
    }

    private var accountButton: some View {
        Button(action: onAccount) {
            HStack(spacing: 12) {
                avatar(size: 60)
                Text(state.userName.isEmpty ? "账号" : state.userName)
                    .font(.system(size: 26, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .frame(height: 64)
            .sidebarHighlight(focused: focused == -1, selected: false)
        }
        .buttonStyle(SidebarButtonStyle())
        .focusEffectDisabled()
        .focused($focused, equals: -1)
        .accessibilityLabel("账号，退出登录")
        .accessibilityValue(state.userName)
        .accessibilityIdentifier("sidebar.account")
    }

    private func avatar(size: CGFloat) -> some View {
        Group {
            if let url = state.avatarURL {
                CachedRemoteImage(url: url, downsampleSize: CGSize(width: 120, height: 120), contentMode: .scaleAspectFill)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func menuButton(at index: Int) -> some View {
        let item = state.items[index]
        return Button { onSelect(index) } label: {
            HStack(spacing: 12) {
                if let icon = item.icon {
                    Image(uiImage: icon)
                        .renderingMode(.template)
                        .resizable().scaledToFit()
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                }
                Text(item.title)
                    .font(.system(size: SidebarMenuMetrics.fontSize, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .frame(height: SidebarMenuMetrics.rowHeight)
            .sidebarHighlight(focused: focused == index, selected: state.selectedIndex == index)
        }
        .buttonStyle(SidebarButtonStyle())
        .focusEffectDisabled()
        .focused($focused, equals: index)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("sidebar.menu.\(index)")
        .accessibilityAddTraits(state.selectedIndex == index ? .isSelected : [])
    }
}

private struct SidebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private extension View {
    @ViewBuilder
    func sidebarSurface(cornerRadius: CGFloat) -> some View {
        if #available(tvOS 26.0, *) {
            glassEffect(.regular.tint(Color("mainBgColor").opacity(0.9)), in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }

    func sidebarHighlight(focused: Bool, selected: Bool) -> some View {
        foregroundStyle(focused ? Color.black : Color("titleColor"))
            .background(
                focused ? Color.white : (selected ? Color("menuCellColor").opacity(0.7) : .clear),
                in: Capsule()
            )
            .scaleEffect(focused ? SidebarMenuMetrics.focusScale : 1)
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}
