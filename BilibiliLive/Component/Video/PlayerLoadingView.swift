import Combine
import Kingfisher
import SwiftUI
import UIKit

@MainActor final class PlaybackCardTransition: NSObject, UIViewControllerTransitioningDelegate, UIViewControllerAnimatedTransitioning {
    private let snapshot: UIView
    private let sourceFrame: CGRect
    weak var loadingHost: PlayerLoadingHost?

    init(snapshot: UIView, sourceFrame: CGRect) {
        self.snapshot = snapshot
        self.sourceFrame = sourceFrame
    }

    func animationController(forPresented presented: UIViewController, presenting: UIViewController,
                             source: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? { self }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.6
    }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        guard let destination = context.viewController(forKey: .to), let destinationView = context.view(forKey: .to) else {
            context.completeTransition(false)
            return
        }
        let container = context.containerView
        destinationView.frame = context.finalFrame(for: destination)
        destinationView.alpha = 0
        container.addSubview(destinationView)
        if let loadingHost {
            destinationView.alpha = 1
            destinationView.layoutIfNeeded()
            loadingHost.animateEntrance(from: destinationView.convert(sourceFrame, from: container.window)) {
                context.completeTransition(!context.transitionWasCancelled)
            }
            return
        }
        guard !UIAccessibility.isReduceMotionEnabled else {
            UIView.animate(withDuration: 0.18, animations: { destinationView.alpha = 1 }) { _ in
                context.completeTransition(!context.transitionWasCancelled)
            }
            return
        }
        let backdrop = UIView(frame: container.bounds)
        backdrop.backgroundColor = .black
        backdrop.alpha = 0
        container.insertSubview(backdrop, belowSubview: destinationView)
        let card = UIView(frame: container.convert(sourceFrame, from: container.window))
        card.clipsToBounds = true
        card.layer.cornerRadius = lessBigSornerRadius
        card.layer.cornerCurve = .continuous
        snapshot.frame = card.bounds
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        card.addSubview(snapshot)
        let blur = UIVisualEffectView(frame: card.bounds)
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        card.addSubview(blur)
        let shade = UIView(frame: card.bounds)
        shade.backgroundColor = .black
        shade.alpha = 0
        shade.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        card.addSubview(shade)
        container.addSubview(card)
        let easing = UIView.KeyframeAnimationOptions(rawValue: UIView.AnimationOptions.curveEaseOut.rawValue)
        UIView.animateKeyframes(withDuration: 0.6, delay: 0, options: [.calculationModeCubic, easing]) {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.8) {
                card.frame = destinationView.frame
                backdrop.alpha = 1
            }
            UIView.addKeyframe(withRelativeStartTime: 0.15, relativeDuration: 0.65) {
                blur.effect = UIBlurEffect(style: .dark)
                shade.alpha = 0.65
            }
            UIView.addKeyframe(withRelativeStartTime: 0.75, relativeDuration: 0.25) {
                destinationView.alpha = 1
                card.alpha = 0
            }
        } completion: { _ in
            MainActor.assumeIsolated {
                card.removeFromSuperview()
                backdrop.removeFromSuperview()
                destinationView.alpha = 1
                context.completeTransition(!context.transitionWasCancelled)
            }
        }
    }
}

@MainActor final class PlayerLoadingState: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var url: URL?
    @Published var showsIndicator = true
    @Published var isExpanded = true

    func show(image: UIImage? = nil, url: URL?) {
        self.image = image
        self.url = url
    }

    func clear() {
        image = nil
        url = nil
    }
}

struct PlayerLoadingView: View {
    @ObservedObject var state: PlayerLoadingState

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let image = state.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    CachedRemoteImage(url: state.url, contentMode: .scaleAspectFill)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor final class PlayerLoadingHost: UIViewController {
    let state = PlayerLoadingState()
    private lazy var coverHost = UIHostingController(rootView: PlayerLoadingView(state: state))
    private let blurView = UIVisualEffectView()
    private let shadeView = UIView()
    private let indicator = UIActivityIndicatorView(style: .large)
    private var indicatorObservation: AnyCancellable?

    init(parent: UIViewController, overlay: UIView, image: UIImage? = nil, url: URL?, isExpanded: Bool = true) {
        super.init(nibName: nil, bundle: nil)
        state.isExpanded = isExpanded
        state.show(image: image, url: url)
        // AVKit owns the overlay; its view and child-controller hierarchy must agree.
        var responder: UIResponder? = overlay
        while let current = responder, !(current is UIViewController) { responder = current.next }
        let owner = (responder as? UIViewController) ?? parent
        owner.addChild(self)
        view.backgroundColor = .black
        view.isOpaque = true
        view.isUserInteractionEnabled = false
        view.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            view.topAnchor.constraint(equalTo: overlay.topAnchor),
            view.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
        ])
        didMove(toParent: owner)
        overlay.layoutIfNeeded()
        // Keep UIKit effects outside SwiftUI's managed rendering hierarchy.
        coverHost.safeAreaRegions = []
        addChild(coverHost)
        coverHost.view.frame = view.bounds
        coverHost.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coverHost.view.isUserInteractionEnabled = false
        view.addSubview(coverHost.view)
        coverHost.didMove(toParent: self)
        for layer in [blurView, shadeView] {
            layer.frame = view.bounds
            layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            layer.isUserInteractionEnabled = false
            view.addSubview(layer)
        }
        shadeView.backgroundColor = .black
        indicator.color = .white
        indicator.sizeToFit()
        indicator.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        indicator.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        view.addSubview(indicator)
        indicatorObservation = state.$showsIndicator.sink { [weak self] visible in
            MainActor.assumeIsolated {
                if visible { self?.indicator.startAnimating() } else { self?.indicator.stopAnimating() }
            }
        }
        setExpandedEffects(isExpanded)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setExpandedEffects(_ expanded: Bool) {
        blurView.effect = expanded ? UIBlurEffect(style: .dark) : nil
        shadeView.alpha = expanded ? 0.48 : 0
        indicator.alpha = expanded ? 1 : 0
    }

    func animateEntrance(from frame: CGRect, completion: @escaping () -> Void) {
        guard !UIAccessibility.isReduceMotionEnabled, !frame.isEmpty else {
            state.isExpanded = true
            setExpandedEffects(true)
            view.alpha = 0
            UIView.animate(withDuration: 0.2, animations: { self.view.alpha = 1 }) { _ in completion() }
            return
        }
        view.superview?.layoutIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { completion(); return }
        state.isExpanded = false
        setExpandedEffects(false)
        view.clipsToBounds = true
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = lessBigSornerRadius * bounds.width / frame.width
        view.transform = CGAffineTransform(translationX: frame.midX - view.center.x,
                                          y: frame.midY - view.center.y)
            .scaledBy(x: frame.width / bounds.width, y: frame.height / bounds.height)
        view.layoutIfNeeded()
        state.isExpanded = true
        let animator = UIViewPropertyAnimator(duration: 0.6, controlPoint1: CGPoint(x: 0.12, y: 0.85),
                                              controlPoint2: CGPoint(x: 0.18, y: 1)) {
            self.view.transform = .identity
            self.view.layer.cornerRadius = 0
            self.setExpandedEffects(true)
        }
        animator.addCompletion { _ in completion() }
        animator.startAnimation()
    }

    func holdAbovePresentation() {
        guard let window = view.window else { return }
        let frame = view.convert(view.bounds, to: window)
        // Keep the rendered surface visible while UIKit installs the player below it.
        willMove(toParent: nil)
        view.removeFromSuperview()
        removeFromParent()
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = frame
        // UIKit inserts its full-screen transition container after this view.
        view.layer.zPosition = 1
        window.addSubview(view)
    }

    func attach(to parent: UIViewController) {
        willMove(toParent: nil)
        view.removeFromSuperview()
        removeFromParent()
        parent.addChild(self)
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.view.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor),
            view.topAnchor.constraint(equalTo: parent.view.topAnchor),
            view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor),
        ])
        didMove(toParent: parent)
        parent.view.layoutIfNeeded()
        view.layer.zPosition = 0
    }

    func fadeOut() {
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2,
                       animations: { self.view.alpha = 0 }) { _ in self.remove() }
    }

    func remove() {
        // Cancel immediately, without waiting for SwiftUI's representable teardown.
        cancelImages(in: view)
        state.clear()
        willMove(toParent: nil)
        view.removeFromSuperview()
        removeFromParent()
    }

    private func cancelImages(in view: UIView) {
        (view as? UIImageView)?.kf.cancelDownloadTask()
        for child in view.subviews { cancelImages(in: child) }
    }
}
