import SwiftUI

struct FeedFlowScreen: View {
    @ObservedObject var state: FeedFlowDisplayState
    let onSelect: (String) -> Void
    let contextActions: (String) -> [FeedContextAction]
    let onFocus: (String?) -> Void
    let onItemAppeared: (String) -> Void
    let onTopTabs: () -> Void
    let onMenu: () -> Void
    let onStep: (Int) -> Void
    @FocusState private var focusedIdentity: String?
    @State private var pendingFocusIdentity: String?
    @State private var listCollapsed = false
    @State private var focusCollapsedPreview = true
    private let previewFocusIdentity = "feedFlow.preview"
    @Namespace private var listFocusScope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let listTop = state.safeAreaInsets.top + SidebarMenuMetrics.topInset
            ZStack(alignment: .topLeading) {
                CachedRemoteImage(url: state.coverURL, downsampleSize: geometry.size,
                                  contentMode: .scaleAspectFill, fadesIn: true)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .background(.black)
                    .opacity(state.showsCover ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: state.showsCover)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geometry.size.width * 0.5, height: geometry.size.height)
                    .allowsHitTesting(false).accessibilityHidden(true)
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                    .frame(width: geometry.size.width, height: geometry.size.height * 0.35)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false).accessibilityHidden(true)

                list(height: max(0, geometry.size.height - listTop - state.safeAreaInsets.bottom - SidebarMenuMetrics.bottomInset))
                    .modifier(SidebarDrawerSurface())
                    .offset(x: SidebarMenuMetrics.drawerLeading(width: 490, isFocused: !listCollapsed), y: listTop)
                    .allowsHitTesting(!listCollapsed)
                    .accessibilityHidden(listCollapsed)
                if listCollapsed {
                    Button {
                        if let identity = state.selectedIdentity { onSelect(identity) }
                    } label: {
                        Color.black.opacity(0.001)
                            .frame(width: max(0, geometry.size.width - SidebarMenuMetrics.collapsedVisibleWidth),
                                   height: max(0, geometry.size.height - listTop - state.safeAreaInsets.bottom))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FeedCardButtonStyle())
                    .focusEffectDisabled()
                    .offset(x: SidebarMenuMetrics.collapsedVisibleWidth, y: listTop)
                    .accessibilityIdentifier("feedFlow.collapsed")
                    .accessibilityLabel("视频列表")
                    .onMoveCommand { direction in
                        if direction == .left { expandList() }
                        if direction == .up { onStep(-1) }
                        if direction == .down { onStep(1) }
                    }
                    .feedContextMenu { state.selectedIdentity.map(contextActions) ?? [] }
                    .focused($focusedIdentity, equals: previewFocusIdentity)
                    .onExitCommand { onTopTabs() }
                    .task {
                        // Transfer focus only after the collapsed target has entered the view tree.
                        await Task.yield()
                        if listCollapsed, focusCollapsedPreview { focusedIdentity = previewFocusIdentity }
                    }
                }

                if let item = state.items.first(where: { $0.identityKey == state.selectedIdentity }) {
                    HStack(spacing: 24) {
                        Text(item.title)
                            .font(.system(size: 28, weight: .semibold))
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.ownerName)
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: geometry.size.width * 0.25, alignment: .trailing)
                            .layoutPriority(1)
                    }
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 3)
                    .padding(.horizontal, 40)
                    .padding(.bottom, 12)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("feedFlow.footer")
                }

                if !state.showsCover {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.18))
                        Rectangle().fill(.white.opacity(0.85))
                            .frame(width: geometry.size.width * state.playbackProgress)
                    }
                    .frame(height: 3)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                if state.isLoading {
                    ProgressView()
                        .controlSize(.large).tint(.white)
                        .accessibilityLabel("正在加载")
                        .accessibilityIdentifier("feedFlow.loading")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
                if let message = state.message {
                    Text(message)
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center).lineLimit(2)
                        .padding(.horizontal, 60)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("feedFlow.message")
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .environment(\.colorScheme, .dark)
        .onReceive(NotificationCenter.default.publisher(for: EVENT_COLLECTION_TO_TOP)) { _ in onMenu() }
        .onChange(of: focusedIdentity) { _, identity in
            if identity == pendingFocusIdentity || identity == nil { pendingFocusIdentity = nil }
            onFocus(identity == previewFocusIdentity ? nil : identity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: listCollapsed)
        .task(id: state.showsCover) {
            guard !state.showsCover else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled, !state.showsCover else { return }
            focusCollapsedPreview = focusedIdentity != nil
            listCollapsed = true
        }
    }

    private func list(height: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: SidebarMenuMetrics.rowSpacing) {
                    ForEach(state.items, id: \.identityKey) { item in
                        Button { onSelect(item.identityKey) } label: {
                            FeedFlowRow(item: item, isCurrent: state.selectedIdentity == item.identityKey,
                                        focused: focusedIdentity == item.identityKey)
                        }
                        .buttonStyle(FeedCardButtonStyle())
                        .feedContextMenu { contextActions(item.identityKey) }
                        .disabled(listCollapsed)
                        .focusEffectDisabled()
                        .focused($focusedIdentity, equals: item.identityKey)
                        .onMoveCommand { direction in
                            if direction == .right {
                                focusCollapsedPreview = true
                                listCollapsed = true
                            } else if direction == .up, item.identityKey == state.items.first?.identityKey {
                                onTopTabs()
                            } else if direction == .left {
                                onMenu()
                            }
                        }
                        .prefersDefaultFocus(state.selectedIdentity == item.identityKey, in: listFocusScope)
                        .id(item.identityKey)
                        .accessibilityIdentifier("feedFlow.item.\(item.identityKey)")
                        .accessibilityLabel(item.title)
                        .accessibilityValue(item.metaText)
                        .accessibilityAddTraits(state.selectedIdentity == item.identityKey ? .isSelected : [])
                        .onAppear {
                            if pendingFocusIdentity == item.identityKey { focusedIdentity = item.identityKey }
                            onItemAppeared(item.identityKey)
                        }
                    }
                }
                // Card scale and shadow must not clip at the scroll/hosting edges.
                .padding(.horizontal, SidebarMenuMetrics.horizontalInset)
                .padding(.vertical, SidebarMenuMetrics.inset)
            }
            .scrollClipDisabled()
            .scrollViewportFade(reservesVerticalSpace: false)
            .focusScope(listFocusScope)
            .accessibilityIdentifier("feedFlow.list")
            .onAppear {
                if let identity = state.selectedIdentity { proxy.scrollTo(identity, anchor: .center) }
            }
            .onChange(of: state.scrollRequest) { _, _ in
                if let identity = state.selectedIdentity { proxy.scrollTo(identity, anchor: .center) }
            }
            .onChange(of: state.focusRequest) { _, _ in
                guard let identity = state.selectedIdentity else { return }
                listCollapsed = false
                pendingFocusIdentity = identity
                proxy.scrollTo(identity, anchor: .center)
                focusedIdentity = identity
            }
            .onChange(of: focusedIdentity) { _, identity in
                guard let identity, identity != previewFocusIdentity else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(identity, anchor: .center)
                }
            }
        }
        .frame(width: 490, height: height)
    }

    private func expandList() {
        listCollapsed = false
        focusedIdentity = state.selectedIdentity
    }
}

private struct FeedFlowRow: View {
    let item: FeedFlowItem
    let isCurrent: Bool
    let focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var usesLightBackground: Bool {
        focused
    }

    private var countText: String {
        if !item.viewCountText.isEmpty && !item.viewCountText.contains(":") {
            return item.viewCountText.replacingOccurrences(of: "观看", with: "")
        }
        if !item.danmakuCountText.isEmpty && !item.danmakuCountText.contains(":") {
            return item.danmakuCountText.replacingOccurrences(of: "观看", with: "")
        }
        return ""
    }

    var body: some View {
        HStack(spacing: 18) {
            CachedRemoteImage(url: item.coverURL, downsampleSize: CGSize(width: 288, height: 176),
                              contentMode: .scaleAspectFill)
                .frame(width: 144, height: 88)
                .overlay(alignment: .bottom) {
                    if !countText.isEmpty || !item.durationText.isEmpty {
                        HStack(spacing: 4) {
                            if !countText.isEmpty {
                                Image(systemName: "play.rectangle")
                                Text(countText).lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if !item.durationText.isEmpty { Text(item.durationText).lineLimit(1) }
                        }
                        .font(.system(size: 14)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 5)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)],
                                                   startPoint: .top, endPoint: .bottom))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: moreLittleSornerRadius))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.system(size: 24, weight: .semibold)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                Text(item.listMetaText).font(.system(size: 18, weight: .medium)).lineLimit(1)
                    .opacity(usesLightBackground ? 0.75 : 0.78)
            }
            .padding(.vertical, 4).padding(.trailing, 4)
        }
        .padding(10)
        .frame(width: 442, height: 108)
        .modifier(SidebarDrawerRowStyle(focused: focused, cornerRadius: 18))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focused)
    }

}
