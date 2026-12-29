//
//  LoginViewController.swift
//  BilibiliLive
//
//  Created by Etan Chen on 2021/3/28.
//  ## [2026-12-30]
//  - Bootstrap the web session after QR login without duplicate registrations.
//

import Foundation
import SnapKit
import UIKit
import SwiftUI

class LoginViewController: UIViewController {
    private let ciContext = CIContext()

    private let loginState = LoginScreenState()

    var currentLevel: Int = 0, finalLevel: Int = 200
    var timer: Timer?
    var oauthKey: String = ""
    private var validationGeneration = 0

    isolated deinit { timer?.invalidate() }

    static func create() -> LoginViewController {
        LoginViewController()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        initValidation()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        validationGeneration += 1
        loginState.image = nil
        stopValidationTimer()
    }

    func generateQRCode(from string: String) -> UIImage? {
        guard
            let data = string.data(using: .ascii),
            let filter = CIFilter(name: "CIQRCodeGenerator")
        else {
            return nil
        }

        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")

        guard let outputImage = filter.outputImage else { return nil }
        let extent = outputImage.extent.integral
        guard !extent.isEmpty else { return nil }

        let targetSize: CGFloat = 540
        let scale = max(1, floor(targetSize / max(extent.width, extent.height)))
        let width = Int(extent.width * scale)
        let height = Int(extent.height * scale)

        guard
            let cgImage = ciContext.createCGImage(outputImage, from: extent),
            let bitmapContext = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        else {
            return nil
        }

        bitmapContext.interpolationQuality = .none
        bitmapContext.scaleBy(x: scale, y: scale)
        bitmapContext.draw(cgImage, in: extent)

        guard let scaledImage = bitmapContext.makeImage() else { return nil }
        return UIImage(cgImage: scaledImage)
    }

    func initValidation() {
        stopValidationTimer()
        validationGeneration += 1
        let generation = validationGeneration
        ApiRequest.requestLoginQR { [weak self] code, url in
            guard let self, self.validationGeneration == generation else { return }
            let image = self.generateQRCode(from: url)
            self.loginState.image = image
            self.oauthKey = code
            self.startValidationTimer()
        }
    }

    func startValidationTimer() {
        timer?.invalidate()
        currentLevel = 0
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentLevel += 1
                if self.currentLevel > self.finalLevel {
                    self.stopValidationTimer()
                    return
                }
                self.loopValidation()
            }
        }
    }

    func stopValidationTimer() {
        timer?.invalidate()
        timer = nil
    }

    func didValidationSuccess() {
        loginState.image = nil
        AppDelegate.shared.showTabBar()
        stopValidationTimer()
    }

    func loopValidation() {
        let generation = validationGeneration
        ApiRequest.verifyLoginQR(code: oauthKey) {
            [weak self] state in
            guard let self, self.validationGeneration == generation, self.timer != nil else { return }
            switch state {
            case .expire:
                self.initValidation()
            case .waiting:
                break
            case let .success(token, cookies):
                self.stopValidationTimer()
                AccountManager.shared.registerAccount(token: token, cookies: cookies, isCurrent: { [weak self] in
                    self?.validationGeneration == generation
                }) { [weak self] result in
                    guard let self, self.validationGeneration == generation else { return }
                    switch result {
                    case let .success(account):
                        WebRequest.requestIndex { [weak self] in
                            guard let self, self.validationGeneration == generation,
                                  AccountManager.currentToken == account.token else { return }
                            self.didValidationSuccess()
                        }
                    case let .failure(error):
                        self.stopValidationTimer()
                        self.showLoginFailure(error)
                    }
                }
            case .fail:
                break
            }
        }
    }

    private func showLoginFailure(_ error: Error) {
        let alert = UIAlertController(title: "登录失败", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "重试", style: .default) { [weak self] _ in self?.initValidation() })
        present(alert, animated: true)
    }

    private func setupUI() {
        view.backgroundColor = .black
        let host = UIHostingController(rootView: LoginScreen(state: loginState) { [weak self] in self?.initValidation() })
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.snp.makeConstraints { $0.edges.equalToSuperview() }
        host.didMove(toParent: self)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        loginState.insets = view.safeAreaInsets
    }
}

@MainActor
final class LoginScreenState: ObservableObject {
    @Published var image: UIImage?
    @Published var insets = UIEdgeInsets.zero
}

struct LoginScreen: View {
    @ObservedObject var state: LoginScreenState
    let regenerate: () -> Void

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VStack(spacing: 50) {
                    Group {
                        if let image = state.image {
                            Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: 540, height: 540)
                    .accessibilityLabel("登录二维码")
                    Button("重新生成二维码", action: regenerate)
                        .padding(.horizontal, 40)
                        .padding(.vertical, 20)
                }
                .frame(width: geometry.size.width / 2, height: geometry.size.height - state.insets.top)
                .padding(.top, state.insets.top)
                VStack(alignment: .leading, spacing: 50) {
                    Text("账号登录").font(.title)
                    Text("1 请打开BiliBili官方手机客户端扫码登录\n\n2. 如果登录失败尝试点击重新生成二维码")
                        .font(.headline)
                    Spacer()
                }
                .padding(.leading, 102)
                .padding(.trailing, state.insets.right + 100)
                .padding(.top, state.insets.top + 120)
                .frame(width: geometry.size.width / 2, alignment: .topLeading)
            }
            .overlay(alignment: .center) {
                Rectangle().fill(Color(white: 1 / 3)).frame(width: 2)
                    .padding(.top, state.insets.top).padding(.bottom, state.insets.bottom)
                    .allowsHitTesting(false)
            }
        }
        .background(.black)
    }
}
