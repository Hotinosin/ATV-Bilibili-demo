import SwiftUI

struct DetailInformationCard: View {
    @Namespace private var initialFocusScope
    @ObservedObject var synopsis: DetailSynopsisState
    @ObservedObject var actions: DetailActionsState
    let onAuthor: () -> Void
    let onFollow: () -> Void
    let onSynopsis: (String) -> Void
    let onAction: (DetailActionsView.Action) -> Void
    let onFocus: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            DetailTitleView(state: synopsis)
            DetailAuthorView(state: synopsis, onAuthor: onAuthor, onFollow: onFollow)
                .frame(height: 44)
            if !synopsis.text.isEmpty {
                DetailSynopsisView(state: synopsis, onSelect: onSynopsis)
                    .frame(height: 60)
            }
            DetailStatisticsView(state: synopsis).frame(height: 34)
            DetailActionsView(state: actions, onSelect: onAction, onFocus: onFocus,
                              focusScope: initialFocusScope)
        }
        .frame(width: actions.contentWidth, alignment: .leading)
        .padding(.horizontal, 33)
        .padding(.vertical, 22)
        .background {
            if #available(tvOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.1)),
                                        in: RoundedRectangle(cornerRadius: 54))
            } else {
                RoundedRectangle(cornerRadius: 54).fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.informationCard")
        .focusScope(initialFocusScope)
    }
}
