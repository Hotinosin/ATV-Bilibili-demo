import SwiftUI

@MainActor final class DetailHeadingState: ObservableObject {
    @Published var title: String

    init(_ title: String) { self.title = title }
}

struct DetailSectionHeading: View {
    @ObservedObject var state: DetailHeadingState
    let identifier: String

    var body: some View {
        Text(state.title)
            .font(.system(size: 34, weight: .medium))
            .foregroundStyle(Color(uiColor: UIColor(named: "label3") ?? .white))
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityIdentifier("detail.heading." + identifier)
            .accessibilityAddTraits(.isHeader)
    }
}
