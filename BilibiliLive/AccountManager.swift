// ## [2026-12-30]
// - Save renewed and bootstrapped cookies only for the owning account.
import Foundation
import Security
import SwiftyJSON
import Synchronization

@MainActor
final class AccountManager {
    struct Profile: Codable, Equatable, Sendable {
        let mid: Int
        var username: String
        var avatar: String
    }

    struct Account: Codable, Equatable, Sendable {
        var token: LoginToken
        var profile: Profile
        var cookies: [StoredCookie]
        var lastActiveAt: Date
    }

    static let shared = AccountManager()
    private nonisolated static let tokenStorage = Mutex<LoginToken?>(nil)
    nonisolated static var currentToken: LoginToken? { tokenStorage.withLock { $0 } }
    static let didUpdateNotification = Notification.Name("AccountManagerDidUpdate")

    private let accountsKey = "app.multiple.accounts"
    private let activeKey = "app.multiple.accounts.active"
    private let storage = UserDefaults.standard

    private var storedAccounts: [Account] = []
    private var activeMID: Int?
    private var credentialsAvailable = true
    private var committedAccounts: [Account] = []
    private var committedMID: Int?

    private init() {
        loadFromStorage()
    }

    // MARK: - Public

    var accounts: [Account] {
        storedAccounts.sorted(by: { $0.lastActiveAt > $1.lastActiveAt })
    }

    var activeAccount: Account? {
        guard let activeMID else { return nil }
        return storedAccounts.first(where: { $0.profile.mid == activeMID })
    }

    var isLoggedIn: Bool { activeAccount != nil }

    func bootstrap() {
        if activeAccount == nil, let first = storedAccounts.sorted(by: { $0.lastActiveAt > $1.lastActiveAt }).first {
            activeMID = first.profile.mid
            persistActiveMID()
        }
        applyActiveAccountCookies()
        if credentialsAvailable { committedMID = activeMID }
    }

    @MainActor
    func registerAccount(token: LoginToken, cookies: [HTTPCookie], isCurrent: @escaping @MainActor @Sendable () -> Bool = { true }, completion: @escaping @MainActor @Sendable (Result<Account, RequestError>) -> Void) {
        guard isCurrent() else { return }
        guard ensureCredentials() else {
            completion(.failure(.decodeFail(message: "无法访问安全账号存储，请稍后重试")))
            return
        }
        let storedCookies = cookies.map(StoredCookie.init)
        fetchProfile(using: token, cookies: storedCookies) { [weak self] result in
                guard let self, isCurrent() else { return }
                let profile: Profile
                switch result {
                case let .success(json) where json["mid"].intValue == token.mid:
                    profile = Profile(mid: json["mid"].intValue,
                                      username: json["uname"].stringValue,
                                      avatar: json["face"].stringValue)
                default:
                    profile = Profile(mid: token.mid,
                                      username: "UID \(token.mid)",
                                      avatar: "")
                }
                guard self.ensureCredentials() else {
                    completion(.failure(.decodeFail(message: "无法访问安全账号存储，请稍后重试")))
                    return
                }
                let newAccount = Account(token: token,
                                         profile: profile,
                                         cookies: storedCookies,
                                         lastActiveAt: Date())
                self.upsert(account: newAccount)
                self.activeMID = newAccount.profile.mid
                guard self.persistAll() else {
                    completion(.failure(.decodeFail(message: "无法安全保存账号，请稍后重试")))
                    return
                }
                self.applyActiveAccountCookies()
                self.notifyChange()
                completion(.success(newAccount))
        }
    }

    func setActiveAccount(_ account: Account) {
        setActiveAccount(mid: account.profile.mid)
    }

    func setActiveAccount(mid: Int, applyingCookies: Bool = true, notify: Bool = true) {
        guard ensureCredentials() else { return }
        guard storedAccounts.contains(where: { $0.profile.mid == mid }) else { return }
        activeMID = mid
        updateAccount(mid: mid) { account in
            account.lastActiveAt = Date()
        }
        guard persistAll() else { return }
        if applyingCookies {
            applyActiveAccountCookies()
        }
        if notify {
            notifyChange()
        }
    }

    func updateActiveAccount(token: LoginToken, cookies: [HTTPCookie]? = nil) {
        guard let original = activeAccount?.token else { return }
        updateAccount(token: token, replacing: original, cookies: cookies)
    }

    func updateAccount(token: LoginToken, replacing original: LoginToken, cookies: [HTTPCookie]? = nil) {
        guard ensureCredentials() else { return }
        let mid = original.mid
        guard token.mid == mid,
              storedAccounts.contains(where: { $0.profile.mid == mid && $0.token == original }) else { return }
        updateAccount(mid: mid) { account in
            account.token = token
            account.lastActiveAt = Date()
            if let cookies {
                account.cookies = StoredCookie.merging(account.cookies, updates: cookies.map(StoredCookie.init))
            }
        }
        guard persistAll() else { return }
        if activeMID == mid { applyActiveAccountCookies() }
        notifyChange()
    }

    func updateActiveProfile(username: String, avatar: String) {
        guard ensureCredentials() else { return }
        guard let mid = activeAccount?.profile.mid else { return }
        updateAccount(mid: mid) { account in
            account.profile.username = username
            account.profile.avatar = avatar
        }
        guard persistAll() else { return }
        notifyChange()
    }

    @MainActor
    func refreshActiveAccountProfile() {
        guard let account = activeAccount else { return }
        let original = account.token
        fetchProfile(using: original, cookies: account.cookies) { [weak self] result in
                guard let self, self.activeAccount?.token == original else { return }
                switch result {
                case let .success(json):
                    self.updateActiveProfile(username: json["uname"].stringValue,
                                             avatar: json["face"].stringValue)
                case .failure:
                    break
                }
        }
    }

    func syncActiveAccountCookies() {
        guard ensureCredentials() else { return }
        guard let mid = activeAccount?.profile.mid else { return }
        let cookies = CookieHandler.shared.currentStoredCookies()
        updateAccount(mid: mid) { account in
            account.cookies = cookies
        }
        persistAll()
    }

    func saveIndexCookies(_ updates: [StoredCookie], for token: LoginToken) {
        guard !updates.isEmpty, ensureCredentials(), activeAccount?.token == token else { return }
        updateAccount(mid: token.mid) { account in
            account.cookies = StoredCookie.merging(account.cookies, updates: updates)
        }
        guard persistAll() else { return }
        let jar = CookieHandler.shared
        jar.replaceCookies(with: StoredCookie.merging(jar.currentStoredCookies(), updates: updates))
    }

    @discardableResult
    func removeAccount(_ account: Account) throws -> Bool {
        guard ensureCredentials() else { throw RequestError.decodeFail(message: "无法访问安全账号存储，请稍后重试") }
        storedAccounts.removeAll(where: { $0.profile.mid == account.profile.mid })
        let removedActive = activeMID == account.profile.mid
        if removedActive {
            activeMID = storedAccounts.sorted(by: { $0.lastActiveAt > $1.lastActiveAt }).first?.profile.mid
        }
        guard persistAll() else { throw RequestError.decodeFail(message: "无法保存退出状态，请重试") }
        if removedActive {
            if activeMID == nil { CookieHandler.shared.removeCookie() }
            else { applyActiveAccountCookies() }
        }
        notifyChange()
        return !storedAccounts.isEmpty
    }

    func removeAllAccounts() throws {
        guard ensureCredentials() else { throw RequestError.decodeFail(message: "无法访问安全账号存储，请稍后重试") }
        storedAccounts.removeAll()
        activeMID = nil
        guard persistAll() else { throw RequestError.decodeFail(message: "无法保存退出状态，请重试") }
        CookieHandler.shared.removeCookie()
        notifyChange()
    }

    func handleAuthenticationFailure(for token: LoginToken) {
        guard let account = storedAccounts.first(where: { $0.token == token }) else { return }
        _ = try? removeAccount(account)
    }

    // MARK: - Private helpers

    @MainActor
    private func fetchProfile(using token: LoginToken, cookies: [StoredCookie], completion: @escaping @MainActor @Sendable (Result<JSON, RequestError>) -> Void) {
        WebRequest.requestLoginInfo(accessKey: token.accessToken, cookies: cookies, complete: completion)
    }

    private func applyActiveAccountCookies() {
        guard let cookies = activeAccount?.cookies else { return }
        CookieHandler.shared.replaceCookies(with: cookies)
    }

    private func loadFromStorage() {
        credentialsAvailable = true
        do {
            if let data = try AccountCredentialStorage.read() {
                storedAccounts = try JSONDecoder().decode([Account].self, from: data)
                storage.set(try JSONEncoder().encode(storedAccounts.map(\.profile)), forKey: accountsKey)
            } else if let data = storage.data(forKey: accountsKey),
                      let legacy = try? JSONDecoder().decode([Account].self, from: data) {
                storedAccounts = legacy
                // Keep the legacy copy until the secure write has succeeded.
                try AccountCredentialStorage.write(data)
                storage.set(try JSONEncoder().encode(legacy.map(\.profile)), forKey: accountsKey)
            }
        } catch {
            credentialsAvailable = false
            NSLog("Account credentials unavailable (%@); preserving stored data", String(describing: error as NSError))
        }
        if storage.object(forKey: activeKey) != nil {
            let mid = storage.integer(forKey: activeKey)
            activeMID = storedAccounts.contains(where: { $0.profile.mid == mid }) ? mid : nil
        }
        Self.tokenStorage.withLock { $0 = activeAccount?.token }
        committedAccounts = storedAccounts
        committedMID = activeMID
    }

    private func ensureCredentials() -> Bool {
        if !credentialsAvailable { loadFromStorage() }
        return credentialsAvailable
    }

    @discardableResult
    private func persistAll() -> Bool {
        guard persistAccounts() else {
            storedAccounts = committedAccounts
            activeMID = committedMID
            Self.tokenStorage.withLock { $0 = activeAccount?.token }
            return false
        }
        persistActiveMID()
        committedAccounts = storedAccounts
        committedMID = activeMID
        return true
    }

    private func persistAccounts() -> Bool {
        guard credentialsAvailable else { return false }
        do {
            try AccountCredentialStorage.write(JSONEncoder().encode(storedAccounts))
            storage.set(try JSONEncoder().encode(storedAccounts.map(\.profile)), forKey: accountsKey)
            return true
        } catch {
            NSLog("Unable to persist account credentials; preserving stored data")
            return false
        }
    }

    private func persistActiveMID() {
        Self.tokenStorage.withLock { $0 = activeAccount?.token }
        guard credentialsAvailable else { return }
        if let activeMID {
            storage.set(activeMID, forKey: activeKey)
        } else {
            storage.removeObject(forKey: activeKey)
        }
    }

    private func upsert(account: Account) {
        if let index = storedAccounts.firstIndex(where: { $0.profile.mid == account.profile.mid }) {
            storedAccounts[index] = account
        } else {
            storedAccounts.append(account)
        }
    }

    private func updateAccount(mid: Int, update: (inout Account) -> Void) {
        guard let index = storedAccounts.firstIndex(where: { $0.profile.mid == mid }) else { return }
        update(&storedAccounts[index])
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: AccountManager.didUpdateNotification, object: self)
    }
}

private enum AccountCredentialStorage {
    static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "BilibiliLive.accounts",
        kSecAttrAccount as String: "credentials",
    ] }

    static func read() throws -> Data? {
        var query = query
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return data
    }

    static func write(_ data: Data) throws {
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
