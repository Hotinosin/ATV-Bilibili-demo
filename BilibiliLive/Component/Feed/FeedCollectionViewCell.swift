import UIKit

extension FeedDisplayStyle {
    var fractionalWidth: CGFloat {
        switch self {
        case .big:
            return 1.0 / CGFloat(bigItmeCount)
        case .large:
            return 1.0 / CGFloat(largeItmeCount)
        case .normal:
            return 1.0 / CGFloat(normalItmeCount)
        case .sideBar:
            return 1.0 / CGFloat(largeItmeCount)
        }
    }

    var fractionalHeight: CGFloat {
        switch self {
        case .large, .big:
            return fractionalWidth / 1.5
        case .normal:
            return fractionalWidth / 1.5
        case .sideBar:
            return fractionalWidth / 1.15
        }
    }

    var hSpacing: CGFloat {
        switch self {
        case .big:
            return 30
        case .large, .normal, .sideBar:
            return 20
        }
    }

    var vSpacing: CGFloat { 12 }

    var heightEstimated: CGFloat {
        switch self {
        case .big:
            return 516
        case .large:
            return 516
        case .normal, .sideBar:
            return 380
        }
    }

    var titleFont: UIFont {
        switch self {
        case .large, .big:
            return UIFont.systemFont(ofSize: 26, weight: .semibold)
        case .normal:
            return UIFont.systemFont(ofSize: 26, weight: .semibold)
        case .sideBar:
            return UIFont.systemFont(ofSize: 24, weight: .semibold)
        }
    }

    var upFont: UIFont {
        switch self {
        case .large, .big:
            return UIFont.systemFont(ofSize: 20)
        case .normal:
            return UIFont.systemFont(ofSize: 20)
        case .sideBar:
            return UIFont.systemFont(ofSize: 18, weight: .semibold)
        }
    }

    var sortFont: UIFont {
        switch self {
        case .large, .big:
            return UIFont.systemFont(ofSize: 56, weight: .bold)
        case .normal:
            return UIFont.systemFont(ofSize: 46, weight: .bold)
        case .sideBar:
            return UIFont.systemFont(ofSize: 46, weight: .bold)
        }
    }
}
