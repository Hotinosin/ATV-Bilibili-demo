import SwiftUI
import UIKit

private struct ProbeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct MarqueeProbeScreen: View {
    @FocusState private var selection: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let longText = "ABCDEFGHIJKLMNOPQRSTUVWXYZ 0123456789 -- Long title continues with distinct readable words -- SECOND HALF -- END OF CONTROLLED TITLE"

    var body: some View {
        VStack(spacing: 80) {
            ZStack {
                Rectangle().fill(.black)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Long title viewport")
                    .accessibilityIdentifier("marquee.probe.longViewport")
                Button {} label: {
                    FocusedMarquee(text: longText, focused: selection == 0)
                        .frame(width: 900, height: 60)
                }
                .focused($selection, equals: 0)
                .accessibilityIdentifier("marquee.probe.long")
            }
            .frame(width: 900, height: 60)
            ZStack {
                Rectangle().fill(.black)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Short title viewport")
                    .accessibilityIdentifier("marquee.probe.shortViewport")
                Button {} label: {
                    FocusedMarquee(text: "SHORT TITLE", focused: selection == 1)
                        .frame(width: 900, height: 60)
                }
                .focused($selection, equals: 1)
                .accessibilityIdentifier("marquee.probe.short")
            }
            .frame(width: 900, height: 60)
        }
        .buttonStyle(ProbeButtonStyle())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .overlay(alignment: .bottom) {
            Text(reduceMotion ? "reduce-motion:on" : "reduce-motion:off")
                .accessibilityIdentifier("marquee.probe.reduceMotion")
        }
        .task { selection = 1 }
    }
}

@MainActor private final class MarqueeProbeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "MarqueeProbe", sessionRole: session.role)
        config.delegateClass = MarqueeProbeSceneDelegate.self
        return config
    }
}

@MainActor private final class MarqueeProbeSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: MarqueeProbeScreen())
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        self.window = window
    }
}

@main private struct MarqueeProbeEntry {
    @MainActor static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(MarqueeProbeAppDelegate.self))
    }
}
