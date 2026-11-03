import SwiftUI
import UIKit

@MainActor private final class ProbeSegmentedControl: UISegmentedControl {
    var onPress: ((Set<UIPress>, String, String) -> Void)?

    init(titles: [String]) { super.init(items: titles) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        onPress?(presses, "began", "before")
        super.pressesBegan(presses, with: event)
        onPress?(presses, "began", "after")
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        onPress?(presses, "ended", "before")
        super.pressesEnded(presses, with: event)
        onPress?(presses, "ended", "after")
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        onPress?(presses, "cancelled", "before")
        super.pressesCancelled(presses, with: event)
        onPress?(presses, "cancelled", "after")
    }
}

@MainActor private final class SegmentPressContainer: UIView {
    private let control = ProbeSegmentedControl(titles: ["First", "Second", "Third"])
    private let status = UILabel()
    private var trace: [[String: Any]] = []

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [control] }

    override init(frame: CGRect) {
        super.init(frame: frame)
        control.selectedSegmentIndex = 0
        control.accessibilityIdentifier = "segment.probe.control"
        control.onPress = { [weak self] presses, phase, moment in
            self?.record(presses, source: "control", phase: phase, moment: moment)
        }
        status.text = "Native segment press trace"
        status.isAccessibilityElement = true
        status.accessibilityLabel = "Native segment press trace"
        status.accessibilityIdentifier = "segment.probe.events"
        for child in [control, status] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            control.centerXAnchor.constraint(equalTo: centerXAnchor),
            control.topAnchor.constraint(equalTo: topAnchor),
            status.centerXAnchor.constraint(equalTo: centerXAnchor),
            status.topAnchor.constraint(equalTo: control.bottomAnchor, constant: 40),
            status.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
        updateStatus()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, let system = UIFocusSystem.focusSystem(for: self) else { return }
            system.requestFocusUpdate(to: self.control)
            system.updateFocusIfNeeded()
            self.updateStatus()
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        updateStatus()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        record(presses, source: "parent", phase: "began", moment: "received")
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        record(presses, source: "parent", phase: "ended", moment: "received")
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        record(presses, source: "parent", phase: "cancelled", moment: "received")
        super.pressesCancelled(presses, with: event)
    }

    private func focusedTitles() -> [String] {
        let titles = Set((0..<control.numberOfSegments).compactMap { control.titleForSegment(at: $0) })
        var focused: [String] = []
        func visit(_ view: UIView) {
            if view !== control, view.isFocused, let label = view.accessibilityLabel, titles.contains(label) {
                focused.append(label)
            }
            for child in view.subviews { visit(child) }
        }
        visit(control)
        return focused.sorted()
    }

    private func record(_ presses: Set<UIPress>, source: String, phase: String, moment: String) {
        for press in presses {
            let direction: String
            switch press.type {
            case .leftArrow: direction = "left"
            case .rightArrow: direction = "right"
            default: continue
            }
            trace.append(["index": trace.count, "source": source, "phase": phase,
                          "moment": moment, "direction": direction, "focusedTitles": focusedTitles()])
        }
        updateStatus()
    }

    private func updateStatus() {
        let values: [String: Any] = ["events": trace, "focusedTitles": focusedTitles(),
                                     "focusIsWholeControl": (UIFocusSystem.focusSystem(for: self)?.focusedItem as? UIView) === control]
        if let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]) {
            status.accessibilityValue = String(decoding: data, as: UTF8.self)
        }
    }
}

private struct NativeSegmentProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> SegmentPressContainer { SegmentPressContainer(frame: .zero) }
    func updateUIView(_ view: SegmentPressContainer, context: Context) {}
}

private struct NativeSegmentProbeScreen: View {
    var body: some View {
        NativeSegmentProbe().frame(width: 900, height: 220)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor private final class SegmentProbeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "NativeSegmentProbe", sessionRole: session.role)
        config.delegateClass = SegmentProbeSceneDelegate.self
        return config
    }
}

@MainActor private final class SegmentProbeSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: NativeSegmentProbeScreen())
        window.makeKeyAndVisible()
        self.window = window
    }
}

@main private struct SegmentProbeEntry {
    @MainActor static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(SegmentProbeAppDelegate.self))
    }
}
