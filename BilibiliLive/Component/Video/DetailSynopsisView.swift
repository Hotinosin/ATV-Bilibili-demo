import SwiftUI

@MainActor final class DetailSynopsisState: ObservableObject {
    @Published var text = ""
    @Published var title = ""
    @Published var playCount = ""
    @Published var danmakuCount = ""
    @Published var uploadDate = ""
    @Published var bvid = ""
    @Published var ownerName = ""
    @Published var avatar: URL?
    @Published var followed = false
    @Published var followers = ""
    @Published var duration = ""
}

struct DetailAuthorView: View {
    @ObservedObject var state: DetailSynopsisState
    let onAuthor: () -> Void
    let onFollow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CachedRemoteImage(url: state.avatar, downsampleSize: CGSize(width: 80, height: 80), contentMode: .scaleAspectFill)
                .frame(width: 44, height: 44).clipShape(Circle())
            Button(action: onAuthor) {
                Text(state.ownerName).lineLimit(1).padding(.horizontal, 18)
            }
            .accessibilityIdentifier("detail.author")
            Button(action: onFollow) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: state.followed ? "person.fill.checkmark" : "person.badge.plus")
                        .frame(width: 24, height: 24)
                    Text(state.followed ? "已关注" : "关注")
                        .frame(height: 24)
                }
                .fixedSize()
                .padding(.horizontal, 12)
            }
            .accessibilityLabel(state.followed ? "取消关注" : "关注")
            .accessibilityIdentifier("detail.follow")
            Text(state.followers).lineLimit(1)
            Image(systemName: "clock.fill")
                .foregroundStyle(Color(uiColor: UIColor(named: "label2") ?? .lightGray))
            Text(state.duration).lineLimit(1)
        }
        .font(.system(size: 20))
        .foregroundStyle(Color(uiColor: UIColor(named: "label1") ?? .white))
        .buttonStyle(DetailAuthorButtonStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DetailAuthorButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(height: 38)
            .foregroundStyle(focused ? .black : .white)
            .background(focused ? Color.white : Color.white.opacity(0.12), in: Capsule())
            .scaleEffect(focused ? 1.06 : 1)
            .shadow(color: .black.opacity(focused ? 0.2 : 0), radius: 8, y: 4)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}

struct DetailStatisticsView: View {
    @ObservedObject var state: DetailSynopsisState

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "repeat.circle").font(.system(size: 30))
                .frame(width: 34, height: 34)
                .foregroundStyle(Color(uiColor: UIColor(named: "label1") ?? .white))
            Text(state.playCount)
            Image(systemName: "newspaper.circle").font(.system(size: 30))
                .frame(width: 34, height: 34)
                .foregroundStyle(Color(uiColor: UIColor(named: "label1") ?? .white))
            Text(state.danmakuCount)
            Text(state.uploadDate).accessibilityIdentifier("detail.uploadDate")
            Circle().frame(width: 8, height: 8)
            Text(state.bvid).accessibilityIdentifier("detail.bvid")
        }
        .font(.system(size: 20))
        .foregroundStyle(Color(uiColor: UIColor(named: "label2") ?? .lightGray))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DetailTitleView: View {
    @ObservedObject var state: DetailSynopsisState

    var body: some View {
        Text(state.title)
            .font(.system(size: 36, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DetailSynopsisView: View {
    @ObservedObject var state: DetailSynopsisState
    let onSelect: (String) -> Void

    var body: some View {
        Button { onSelect(state.text) } label: { Text(state.text) }
            .buttonStyle(DetailSynopsisStyle())
            .accessibilityIdentifier("detail.synopsis")
            .disabled(state.text.isEmpty)
    }
}

private struct DetailSynopsisStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: normailSornerRadius)
                    .fill(.white.opacity(focused ? 0.18 : 0))
                    .padding(.horizontal, -20)
            }
    }
}
