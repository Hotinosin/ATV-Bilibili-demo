import SwiftUI

@MainActor final class UpSpaceHeaderState: ObservableObject {
    @Published var name = "-"
    @Published var sign = "-"
    @Published var avatar: URL?
    @Published var followed = false
    @Published var followInFlight = false
    @Published var followError: String?
    @Published var blocked = false
    @Published var blockInFlight = false
    @Published var sortByPlayCount = false
}

struct UpSpaceHeaderView: View {
    @ObservedObject var state: UpSpaceHeaderState
    let onFollow: (Bool) -> Void
    let onBlock: (Bool) -> Void
    let onSort: (Bool) -> Void

    var body: some View {
        HStack(spacing: 20) {
            CachedRemoteImage(url: state.avatar, downsampleSize: CGSize(width: 110, height: 110), contentMode: .scaleAspectFill)
                .frame(width: 110, height: 110).clipShape(Circle())
            VStack(alignment: .leading, spacing: 20) {
                Text(state.name).font(.system(size: 30, weight: .semibold)).lineLimit(1)
                Text(state.sign).font(.system(size: 23)).lineLimit(2).foregroundStyle(Color("titleColor"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                state.sortByPlayCount.toggle()
                onSort(state.sortByPlayCount)
            } label: {
                Image(systemName: state.sortByPlayCount ? "flame.fill" : "clock")
            }
            .accessibilityLabel(state.sortByPlayCount ? "按播放量排序" : "按最新发布排序")
            .accessibilityIdentifier("upspace.sort")
            if !state.blocked {
                Button {
                    onFollow(!state.followed)
                } label: { Image(systemName: state.followed ? "heart.fill" : "heart") }
                    .disabled(state.followInFlight)
                    .accessibilityLabel(state.followed ? "取消关注" : "关注")
                    .accessibilityIdentifier("upspace.follow")
            }
            Button { onBlock(!state.blocked) } label: {
                Image(systemName: state.blocked ? "person.crop.circle.badge.minus" : "slash.circle")
            }
            .disabled(state.blockInFlight)
            .accessibilityLabel(state.blocked ? "移除黑名单" : "加入黑名单")
            .accessibilityIdentifier("upspace.block")
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 10).padding(.bottom, 20)
        .frame(minHeight: 140)
        .alert("操作失败", isPresented: Binding(get: { state.followError != nil }, set: { if !$0 { state.followError = nil } })) {
            Button("好", role: .cancel) { state.followError = nil }
        } message: { Text(state.followError ?? "") }
    }
}
