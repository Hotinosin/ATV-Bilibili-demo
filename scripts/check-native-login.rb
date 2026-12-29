# ## [2026-12-30]
# - Stub the account-scoped web bootstrap in the native login fixture.
require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/LoginViewController.swift")
swift = <<~SWIFT
  #{source}
  @MainActor enum ApiRequest {
      enum State { case expire, waiting, success(String, String), fail }
      static var requests = 0
      static func requestLoginQR(_ callback: (String, String) -> Void) {
          requests += 1
          callback("fixture", "https://example.invalid/login/\\(requests)")
      }
      static func verifyLoginQR(code: String, _ callback: (State) -> Void) { callback(.waiting) }
  }
  @MainActor final class AccountManager {
      struct Account { let token: String }
      static let shared = AccountManager()
      static var currentToken: String? { nil }
      func registerAccount(token: String, cookies: String, isCurrent: () -> Bool, _ callback: (Result<Account, NSError>) -> Void) { callback(.success(Account(token: token))) }
  }
  @MainActor enum WebRequest {
      static func requestIndex(completion: () -> Void) { completion() }
  }
  @MainActor final class AppDelegate: NSObject, UIApplicationDelegate {
      static let shared = AppDelegate()
      func showTabBar() { assertionFailure("Fixture must not authenticate") }
      func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
          let config = UISceneConfiguration(name: "LoginProbe", sessionRole: session.role)
          config.delegateClass = ProbeSceneDelegate.self
          return config
      }
  }
  @MainActor final class ProbeSceneDelegate: NSObject, UIWindowSceneDelegate {
      var window: UIWindow?
      func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
          guard let scene = scene as? UIWindowScene else { return }
          let window = UIWindow(windowScene: scene)
          window.rootViewController = LoginViewController.create()
          window.overrideUserInterfaceStyle = .dark
          window.makeKeyAndVisible()
          self.window = window
      }
  }
  @main struct Entry {
      @MainActor static func main() { UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self)) }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator')
Dir.mktmpdir('atv-login-') do |dir|
  app = "#{dir}/LoginProbe.app"
  Dir.mkdir(app)
  binary = "#{app}/LoginProbe"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
    '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
    '-module-cache-path', '/tmp/atv-performance-check-cache']
  if ARGV.include?('--install')
    args += ["#{products}/SnapKit.o"]
    args += ['-o', binary, '-']
  else
    args += ['-c', '-o', "#{dir}/check.o", '-']
  end
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: actual login controller compilation' unless status.success?
  if ARGV.include?('--install')
    File.write("#{app}/Info.plist", <<~PLIST)
      <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>com.popsand.Bili.LoginProbe</string>
      <key>CFBundleExecutable</key><string>LoginProbe</string>
      <key>CFBundleName</key><string>LoginProbe</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleVersion</key><string>1</string>
      <key>CFBundleSupportedPlatforms</key><array><string>AppleTVSimulator</string></array>
      <key>UIDeviceFamily</key><array><integer>3</integer></array>
      <key>MinimumOSVersion</key><string>18.6</string>
      <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
      </dict></plist>
    PLIST
    device = ARGV.find { |arg| arg.match?(/\A[0-9A-Fa-f-]{36}\z/) } || 'booted'
    abort 'FAIL: login fixture install' unless system('xcrun', 'simctl', 'install', device, app)
  end
end
puts 'PASS: actual login controller compiles under Swift 6 with deterministic authentication fixture'
