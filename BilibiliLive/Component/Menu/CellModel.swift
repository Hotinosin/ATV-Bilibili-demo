import UIKit

struct CellModel {
    var iconImage: UIImage? = nil
    let title: String
    var desp: String? = nil
    var autoSelect: Bool? = true
    var contentVC: UIViewController? = nil
    var action: (() -> Void)? = nil
}
