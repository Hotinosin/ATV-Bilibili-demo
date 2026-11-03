import AVKit
import UIKit

@MainActor private final class WeakController {
    weak var value: UIViewController?
    init(_ value: UIViewController) { self.value = value }
}

@MainActor private final class LoadingStage: UIViewController {
    let player = AVPlayerViewController()
    var loading: PlayerLoadingHost?
    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(player)
        player.view.frame = view.bounds
        player.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(player.view)
        player.didMove(toParent: self)
    }
    func show(_ url: URL) {
        loadViewIfNeeded()
        loading?.remove()
        loading = PlayerLoadingHost(parent: self, overlay: player.contentOverlayView!, url: url)
    }
    func stop() {
        loading?.remove()
        loading = nil
        player.player = nil
        player.willMove(toParent: nil)
        player.view.removeFromSuperview()
        player.removeFromParent()
    }
}

@MainActor private final class LoadingProbeController: UIViewController {
    let server: LoadingImageServer
    var stage: LoadingStage?
    var retired = [WeakController]()
    var exitedStage: WeakController?
    var exitedPlayer: WeakController?
    var detached = true
    var timer: Timer?
    let diagnostics = UILabel()
    var cardTransition: PlaybackCardTransition?
    init(server: LoadingImageServer) { self.server = server; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard ProcessInfo.processInfo.arguments.contains("--transition"), cardTransition == nil else { return }
        let card = UIView(frame: CGRect(x: 100, y: 120, width: 480, height: 270))
        card.backgroundColor = .orange
        let label = UILabel(frame: card.bounds)
        label.text = "THUMBNAIL"
        label.textAlignment = .center
        card.addSubview(label)
        view.addSubview(card)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, let snapshot = card.snapshotView(afterScreenUpdates: true) else { return }
            let destination = UIViewController()
            destination.modalPresentationStyle = .overFullScreen
            destination.view.backgroundColor = .black
            let image = UIGraphicsImageRenderer(size: card.bounds.size).image { _ in
                card.drawHierarchy(in: card.bounds, afterScreenUpdates: true)
            }
            let loading = PlayerLoadingHost(parent: destination, overlay: destination.view, image: image, url: nil, isExpanded: false)
            loading.state.showsIndicator = true
            let transition = PlaybackCardTransition(snapshot: snapshot, sourceFrame: card.convert(card.bounds, to: self.view.window))
            transition.loadingHost = loading
            self.cardTransition = transition
            destination.transitioningDelegate = transition
            self.present(destination, animated: true) {
                let player = UIViewController()
                player.view.backgroundColor = .green
                loading.holdAbovePresentation()
                assert(loading.parent == nil && loading.view.superview is UIWindow)
                destination.present(player, animated: false) {
                    loading.attach(to: player)
                    assert(loading.parent === player && loading.state.image === image)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { loading.fadeOut() }
                }
            }
        }
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .blue
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 30
        for (name, action) in [
            ("red", { [weak self] in self?.show("red") }),
            ("green", { [weak self] in self?.show("green") }),
            ("releaseRed", { [weak self] in self?.server.release("red") }),
            ("releaseGreen", { [weak self] in self?.server.release("green") }),
            ("exit", { [weak self] in self?.exitStage() })
        ] {
            let button = UIButton(type: .system)
            button.setTitle(name, for: .normal)
            button.accessibilityIdentifier = "loading.probe." + name
            button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
            row.addArrangedSubview(button)
        }
        row.frame = CGRect(x: 100, y: 820, width: 1720, height: 80)
        view.addSubview(row)
        diagnostics.frame = CGRect(x: 100, y: 930, width: 1700, height: 50)
        diagnostics.text = "Loading diagnostics"
        diagnostics.accessibilityIdentifier = "loading.probe.diagnostics"
        view.addSubview(diagnostics)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.inspect() }
        }
    }
    func show(_ color: String) {
        guard let base = server.baseURL else { return }
        if stage == nil {
            let stage = LoadingStage()
            addChild(stage)
            stage.view.frame = CGRect(x: 100, y: 80, width: 1720, height: 700)
            view.addSubview(stage.view)
            stage.didMove(toParent: self)
            self.stage = stage
        }
        if let old = stage?.loading {
            retired.append(WeakController(old))
            old.remove()
            detached = detached && old.parent == nil && old.view.superview == nil
            stage?.loading = nil
        }
        var url = URLComponents(url: base.appendingPathComponent(color + ".png"), resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "request", value: UUID().uuidString)]
        stage?.show(url.url!)
    }
    func exitStage() {
        guard let stage else { return }
        if let old = stage.loading { retired.append(WeakController(old)) }
        exitedStage = WeakController(stage)
        exitedPlayer = WeakController(stage.player)
        stage.stop()
        stage.willMove(toParent: nil)
        stage.view.removeFromSuperview()
        stage.removeFromParent()
        self.stage = nil
    }
    func inspect() {
        func images(_ view: UIView) -> [UIImageView] {
            ((view as? UIImageView).map { [$0] } ?? []) + view.subviews.flatMap { images($0) }
        }
        let host = stage?.loading
        var owner: UIResponder? = stage?.player.contentOverlayView
        while let current = owner, !(current is UIViewController) { owner = current.next }
        let values: [String: Any] = [
            "ready": server.baseURL != nil, "redRequests": server.requests["red", default: 0],
            "greenRequests": server.requests["green", default: 0],
            "loaded": host.map { images($0.view).contains {
                $0.contentMode == .scaleAspectFill && $0.bounds.width > 100 &&
                    $0.bounds.height > 100 && $0.image != nil
            } } ?? false,
            "containment": host != nil && host?.parent === owner && host?.view.superview === stage?.player.contentOverlayView,
            "detached": detached, "retiredAlive": retired.filter { $0.value != nil }.count,
            "active": host != nil, "stageReleased": exitedStage != nil && exitedStage?.value == nil,
            "playerReleased": exitedPlayer != nil && exitedPlayer?.value == nil
        ]
        if let data = try? JSONSerialization.data(withJSONObject: values, options: .sortedKeys) {
            diagnostics.accessibilityValue = String(data: data, encoding: .utf8)
        }
    }
    isolated deinit { timer?.invalidate(); stage?.stop(); server.stop() }
}

@MainActor private final class LoadingAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ app: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "LoadingProbe", sessionRole: session.role)
        config.delegateClass = LoadingSceneDelegate.self
        return config
    }
}
@MainActor private final class LoadingSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        do { window.rootViewController = LoadingProbeController(server: try LoadingImageServer()) }
        catch { fatalError("Loopback server failed: \(error)") }
        window.makeKeyAndVisible()
        self.window = window
    }
}
@main private struct LoadingEntry {
    @MainActor static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(LoadingAppDelegate.self))
    }
}
