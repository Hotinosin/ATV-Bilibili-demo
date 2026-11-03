import SwiftUI

@MainActor
final class SeasonSelectionState: ObservableObject {
    @Published var choices: [HorizontalChoice] = []
    @Published var selected: String?

    func update(_ seasons: [BangumiInfo.Season], selected: Int) {
        func number(_ season: BangumiInfo.Season) -> Int {
            let title = season.season_title ?? ""
            guard let range = title.range(of: #"(?:第\s*\d+\s*季|Season\s+\d+)"#, options: [.regularExpression, .caseInsensitive]) else { return 0 }
            return Int(title[range].filter(\.isNumber)) ?? 0
        }
        choices = seasons.sorted {
            let left = number($0), right = number($1)
            return left == right ? $0.season_id > $1.season_id : left > right
        }.map { HorizontalChoice(id: String($0.season_id), title: $0.season_title ?? "季 \($0.season_id)") }
        self.selected = String(selected)
    }
}

struct SeasonSelectionView: View {
    @ObservedObject var state: SeasonSelectionState
    let onSelect: (Int) -> Void

    var body: some View {
        HorizontalChoiceRow(title: "季", choices: state.choices, selected: state.selected,
                            isSeason: true, onSelect: { if let id = Int($0) { onSelect(id) } })
    }
}

struct HorizontalChoice: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
}

struct HorizontalChoiceRow: View {
    let title: String
    let choices: [HorizontalChoice]
    let selected: String?
    var isSeason = false
    let onSelect: (String) -> Void
    var onReset: (() -> Void)?

    var body: some View {
        HStack(spacing: isSeason ? 24 : 16) {
            Text(title)
                .font(.system(size: isSeason ? 34 : 28, weight: .semibold))
                .frame(width: 76, alignment: .leading)
            ScrollView(.horizontal) {
                HStack(spacing: isSeason ? 18 : 16) {
                    ForEach(choices) { choice in
                        HorizontalChoiceButton(title: choice.title, selected: choice.id == selected,
                                               isSeason: isSeason) { onSelect(choice.id) }
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
            if let onReset {
                HorizontalChoiceButton(title: "全部重置", selected: false, isSeason: false, action: onReset)
            }
        }
        .foregroundStyle(.white)
        .frame(height: isSeason ? 68 : 44)
    }
}

private struct HorizontalChoiceButton: View {
    let title: String
    let selected: Bool
    let isSeason: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: isSeason ? 26 : 24, weight: .medium))
        }
        .buttonStyle(HorizontalChoiceButtonStyle(selected: selected, isSeason: isSeason))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct HorizontalChoiceButtonStyle: ButtonStyle {
    let selected: Bool
    let isSeason: Bool
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, isSeason ? 18 : 12)
            .frame(height: isSeason ? 58 : 44)
            .background(focused ? Color.white : Color.white.opacity(selected ? 0.25 : (isSeason ? 0.08 : 0)), in: Capsule())
            .foregroundStyle(focused ? Color.black : Color.white.opacity(selected || isSeason ? 1 : 0.75))
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}
