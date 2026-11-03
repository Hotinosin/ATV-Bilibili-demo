require 'pathname'
require 'rexml/document'

root = Pathname.new(__dir__).parent
removed = %w[
  BilibiliLive/Module/Personal/AccountSwitcherViewController.swift
  BilibiliLive/Module/Personal/TabBarCustomizationViewController.swift
  BilibiliLive/BLTabBarViewController.swift
  BilibiliLive/Module/Personal/PersonalViewController.swift
  BilibiliLive/Module/Tabbar/TabBarPageFactory.swift
  BilibiliLive/Module/Tabbar/TabBarPage.swift
  BilibiliLive/Module/Tabbar/Settings+TabBar.swift
  BilibiliLive/Module/Tabbar/Notification+TabBar.swift
]
symbols = %w[
  AccountSwitcherViewController TabBarCustomizationViewController
  AccountSwitcherCell AccountSwitcherAddCell TabBarTileCell TabBarSectionHeaderView
  BLTabBarViewController PersonalViewController EmptyViewController TabBarPageVCFactory
  TabBarPage TabBarPageSection TabBarPagePlacement tabBarPagePlacements
  tabBarPages personalPages bootstrapTabBarPlacementModelIfNeeded setPlacements
  currentPlacements defaultPlacements tabBarPagesDidChange selectedIndexKey clearSelected
]
pattern = /\b(?:#{Regexp.union(symbols).source})\b/
failures = []

removed.each do |relative|
  path = root.join(relative)
  failures << "Legacy UI file still exists: #{path}" if path.exist?
end

# Include resources and project metadata to catch storyboard/string-based entry points.
%w[BilibiliLive BilibiliLive.xcodeproj scripts].each do |directory|
  root.join(directory).glob('**/*').each do |path|
    next unless path.file? && %w[.swift .storyboard .xib .plist .pbxproj .xcconfig .xcscheme .rb .sh].include?(path.extname)
    next if path.expand_path == Pathname.new(__FILE__).expand_path

    path.each_line.with_index(1) do |line, number|
      failures << "#{path.relative_path_from(root)}:#{number}: legacy UI reference" if line.match?(pattern)
    end
  end
end

requirements = {
  'BilibiliLive/AppDelegate.swift' => ['AccountManager.shared.bootstrap()', 'return MenusViewController.create()', 'return LoginViewController.create()', 'replaceRootViewController(with: MenusViewController.create()'],
  'BilibiliLive/SceneDelegate.swift' => ['AppDelegate.shared.makeInitialViewController()'],
  'BilibiliLive/Component/Menu/MenusViewController.swift' => ['var cellModels = [CellModel]()', 'UIHostingController(rootView: MainSidebarView(', 'BLTabBarContentVCProtocol'],
  'BilibiliLive/Component/Menu/CellModel.swift' => [<<~SWIFT.chomp],
    struct CellModel {
        var iconImage: UIImage? = nil
        let title: String
        var desp: String? = nil
        var autoSelect: Bool? = true
        var contentVC: UIViewController? = nil
        var action: (() -> Void)? = nil
    }
  SWIFT
  'BilibiliLive/Component/BLTabBarContentVCProtocol.swift' => [<<~SWIFT.chomp],
    @MainActor
    protocol BLTabBarContentVCProtocol {
        func reloadData()
    }
  SWIFT
  'BilibiliLive/LoginViewController.swift' => ['AccountManager.shared.registerAccount(token: token, cookies: cookies, isCurrent:', 'AppDelegate.shared.showTabBar()'],
  'BilibiliLive/Request/ApiRequest.swift' => ['AccountManager.currentToken'],
  'BilibiliLive/Request/CookieManager.swift' => ['AccountManager.shared.syncActiveAccountCookies()'],
  'BilibiliLive/AccountManager.swift' => [
    'final class AccountManager', 'struct Account: Codable',
    '"app.multiple.accounts"', '"app.multiple.accounts.active"',
    'private let storage = UserDefaults.standard', 'loadFromStorage()',
    'func registerAccount(', 'func setActiveAccount(',
    'JSONDecoder().decode([Account].self, from: data)',
    'AccountCredentialStorage.write(JSONEncoder().encode(storedAccounts))',
    'storage.set(activeMID, forKey: activeKey)',
    'CookieHandler.shared.replaceCookies(with: cookies)'
  ]
}

requirements.each do |relative, snippets|
  path = root.join(relative)
  unless path.file?
    failures << "Missing account/login source: #{relative}"
    next
  end
  source = path.read
  snippets.each do |snippet|
    failures << "#{relative}: missing #{snippet}" unless source.include?(snippet)
  end
end

declarations = {
  /^struct CellModel\s*\{/ => 'BilibiliLive/Component/Menu/CellModel.swift',
  /^protocol BLTabBarContentVCProtocol\s*\{/ => 'BilibiliLive/Component/BLTabBarContentVCProtocol.swift'
}
declarations.each do |declaration, expected|
  matches = root.join('BilibiliLive').glob('**/*.swift').flat_map do |path|
    path.read.scan(declaration).map { path.relative_path_from(root).to_s }
  end
  failures << "Shared declaration must exist only in #{expected}: #{matches.inspect}" unless matches == [expected]
end

document = REXML::Document.new(root.join('BilibiliLive/Base.lproj/Main.storyboard').read)
if REXML::XPath.first(document, '//scene[@sceneID="9YZ-Di-4Eg"]')
  failures << 'Legacy personal storyboard scene still exists'
end
{ '11u-Mq-xF4' => ['LoginViewController', 'Login'], 'kFi-IX-yr2' => ['MenusViewController', 'MenusViewController'] }.each do |id, (name, identifier)|
  scene = REXML::XPath.first(document, "//scene[@sceneID='#{id}']/objects/viewController[@customClass='#{name}'][@storyboardIdentifier='#{identifier}']")
  failures << "Missing active storyboard scene: #{name}" unless scene
end

abort failures.join("\n") unless failures.empty?
puts 'PASS: legacy navigation/UI removed; shared types, active roots/scenes and account login/storage contracts retained (static only)'
