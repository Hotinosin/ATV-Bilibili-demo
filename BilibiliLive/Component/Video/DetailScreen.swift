import SwiftUI

@MainActor final class DetailLayoutState: ObservableObject {
    @Published var collapsed = false
    @Published var allowsScrolling = false
    @Published var showsEpisodes = false
    @Published var showsRelated = true
    @Published var scrollReset = 0

    func reset() {
        collapsed = false
        allowsScrolling = false
        showsEpisodes = false
        scrollReset += 1
    }
}

struct DetailScreen: View {
    @ObservedObject var layout: DetailLayoutState
    @ObservedObject var background: DetailBackgroundState
    @ObservedObject var cover: DetailCoverState
    @ObservedObject var synopsis: DetailSynopsisState
    @ObservedObject var actions: DetailActionsState
    @ObservedObject var seasons: SeasonSelectionState
    @ObservedObject var episodes: DetailRelatedState
    @ObservedObject var collection: DetailRelatedState
    @ObservedObject var related: DetailRelatedState
    @ObservedObject var comments: DetailCommentsState
    @ObservedObject var collectionHeading: DetailHeadingState
    let onAuthor: () -> Void
    let onFollow: () -> Void
    let onSynopsis: (String) -> Void
    let onAction: (DetailActionsView.Action) -> Void
    let onSeason: (Int) -> Void
    let onEpisode: (Int) -> Void
    let onRelated: (PlayInfo) -> Void
    let onComment: (Replys.Reply) -> Void
    let onReady: () -> Void
    private let episodeHeading = DetailHeadingState("视频选集")
    private let relatedHeading = DetailHeadingState("推荐视频")
    private var commentsHeading: DetailHeadingState {
        DetailHeadingState(comments.replies.isEmpty ? "暂无评论" : "热门评论")
    }

    var body: some View {
        ZStack {
            DetailBackgroundView(state: background)
            if background.isLoading, !synopsis.title.isEmpty {
                Text(synopsis.title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2).padding(.horizontal, 88)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.bottom, 100)
                    .allowsHitTesting(false)
            }
            if !background.isLoading {
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        hero.id("cover")
                        if seasons.choices.count > 1 {
                            SeasonSelectionView(state: seasons, onSelect: onSeason)
                                .frame(height: 68).padding(.leading, 88).padding(.vertical, 12)
                        }
                        if layout.showsEpisodes {
                            VStack(alignment: .leading, spacing: 22) {
                                heading(episodeHeading, "episodes").padding(.top, 20)
                                DetailEpisodeView(state: episodes, onFocus: { reveal("episodes.row", using: proxy) }, onSelect: onEpisode,
                                                  onUp: { if seasons.choices.count <= 1 { returnToActions() } })
                                    .frame(height: episodes.episodeRanges.isEmpty ? 324 : 444)
                                    .id("episodes.row")
                            }.padding(.bottom, 20)
                        }
                        if !collection.entries.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                heading(collectionHeading, "collection").padding(.top, 10)
                                DetailRelatedVideos(state: collection, identifier: "collection",
                                                    onFocus: { reveal("collection.row", using: proxy) }, onSelect: onRelated,
                                                    onUp: {
                                                        if layout.showsEpisodes { episodes.requestFocus() }
                                                        else if seasons.choices.count <= 1 { returnToActions() }
                                                    }).frame(height: 340)
                                    .id("collection.row")
                            }
                        }
                        if layout.showsRelated && !related.entries.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                heading(relatedHeading, "related").padding(.top, 10)
                                DetailRelatedVideos(state: related, identifier: "related",
                                                    onFocus: { reveal("related.row", using: proxy) }, onSelect: onRelated,
                                                    onUp: {
                                                        if !collection.entries.isEmpty { collection.requestFocus() }
                                                        else if layout.showsEpisodes { episodes.requestFocus() }
                                                        else if seasons.choices.count <= 1 { returnToActions() }
                                                    }).frame(height: 340)
                                    .id("related.row")
                            }.padding(.bottom, 20)
                        }
                        VStack(alignment: .leading, spacing: 22) {
                            heading(commentsHeading, "comments")
                            DetailCommentsView(state: comments, onSelect: onComment)
                                .frame(height: comments.viewportHeight)
                        }.padding(.bottom, 22)
                    }
                }
                .defaultScrollAnchor(.top)
                .accessibilityIdentifier("detail.scroll")
                .onAppear(perform: onReady)
                .onChange(of: layout.scrollReset) { _, _ in proxy.scrollTo("cover", anchor: .top) }
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            DetailCoverView(state: cover).frame(height: 1020)
                .clipped()
            DetailInformationCard(synopsis: synopsis, actions: actions,
                                  onAuthor: onAuthor, onFollow: onFollow, onSynopsis: onSynopsis,
                                  onAction: onAction, onFocus: expand)
                .padding(.leading, 47).padding(.bottom, 8)
        }
        .frame(height: 1020)
    }

    private func heading(_ state: DetailHeadingState, _ identifier: String) -> some View {
        DetailSectionHeading(state: state, identifier: identifier)
            .frame(height: 50).padding(.horizontal, 88)
    }

    private func collapse() {
        guard !layout.collapsed else { return }
        withAnimation(.spring(duration: 0.8)) { layout.collapsed = true }
    }

    private func returnToActions() {
        actions.focusRequest += 1
    }

    private func reveal(_ row: String, using proxy: ScrollViewProxy) {
        collapse()
        // Apply after the nested scroll view's automatic focus reveal.
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.5)) {
                proxy.scrollTo(row, anchor: .center)
            }
        }
    }

    private func expand() {
        guard layout.collapsed else { return }
        withAnimation(.spring(duration: 0.8)) {
            layout.collapsed = false
        }
    }
}
