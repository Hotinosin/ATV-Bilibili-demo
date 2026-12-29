//
//  SettingsViewController.swift
//  BilibiliLive
//
//  Created by whw on 2022/10/19.
//

import UIKit
import SwiftUI

let bigItmeCount = 3
let largeItmeCount = 4
let normalItmeCount = 5

class SettingsViewController: UIViewController {

    final class SectionModel: Hashable, Sendable {
        let title: String
        let items: [CellModel]

        init(title: String, @ArrayBuilder<CellModel> items: () -> [CellModel]) {
            self.title = title
            self.items = items()
        }

        static func == (lhs: SectionModel, rhs: SectionModel) -> Bool {
            lhs.title == rhs.title && lhs.items == rhs.items
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(title)
            hasher.combine(items)
        }
    }

    @MainActor
    final class CellModel: Hashable {
        let title: String
        let desp: () -> String
        var isToggle = false
        let action: ((@escaping () -> Void) -> Void)?

        nonisolated func hash(into hasher: inout Hasher) {
            hasher.combine(title)
        }

        nonisolated static func == (lhs: CellModel, rhs: CellModel) -> Bool {
            lhs.title == rhs.title
        }

        init(title: String, desp: @autoclosure @escaping () -> String, action: ((@escaping () -> Void) -> Void)?) {
            self.title = title
            self.desp = desp
            self.action = action
        }
    }

    private var sections: [SectionModel] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        setupData()
        let host = UIHostingController(rootView: SettingsScreen(sections: sections) { [weak self] in
            guard let self, self.view.window != nil, self.presentedViewController == nil else { return }
            NotificationCenter.default.post(name: EVENT_COLLECTION_TO_SHOW_MENU, object: nil)
        })
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.view.backgroundColor = .clear
        host.view.snp.makeConstraints { $0.edges.equalToSuperview() }
        host.didMove(toParent: self)
    }

    private func setupData() {
        createSnapshot {
            SectionModel(title: "通用") {
                Toggle(title: "启用投屏", setting: Settings.enableDLNA, onChange: Settings.enableDLNA.toggle()) {
                    _ in
                    BiliBiliUpnpDMR.shared.start()
                }

                Toggle(title: "热门个性化推荐", setting: Settings.requestHotWithoutCookie, onChange: Settings.requestHotWithoutCookie.toggle())
                Toggle(title: "多 CDN 并发加速（下次播放生效）", setting: Settings.multiCDNEnabled, onChange: Settings.multiCDNEnabled.toggle())
            }

            SectionModel(title: "界面") {
                Actions(title: "视频每行显示个数", message: "重启app生效",
                        current: Settings.displayStyle.desp,
                        options: FeedDisplayStyle.allCases.filter({ !$0.hideInSetting }),
                        optionString: FeedDisplayStyle.allCases.filter({ !$0.hideInSetting }).map({ $0.desp }))
                {
                    Settings.displayStyle = $0
                }
                Toggle(title: "侧边栏菜单自动切换", setting: Settings.sideMenuAutoSelectChange, onChange: Settings.sideMenuAutoSelectChange.toggle())

                Toggle(title: "不显示详情页直接进入视频",
                       setting: Settings.direatlyEnterVideo,
                       onChange: Settings.direatlyEnterVideo.toggle())

                Actions(title: "视频详情相关推荐加载模式", message: nil,
                        current: Settings.showRelatedVideoInCurrentVC ? "页面刷新" : "新页面中打开",
                        options: [true, false],
                        optionString: ["页面刷新", "新页面中打开"]) {
                    Settings.showRelatedVideoInCurrentVC = $0
                }
            }

            SectionModel(title: "沉浸推荐") {
                Actions(title: "沉浸式视频时长上限", message: "用于筛选沉浸式推荐中的短视频",
                        current: Settings.featuredDurationLimit.title,
                        options: FeaturedDurationLimit.allCases,
                        optionString: FeaturedDurationLimit.allCases.map { $0.title })
                {
                    Settings.featuredDurationLimit = $0
                }
            }
            SectionModel(title: "弹幕") {
                Toggle(title: "用户自定义弹幕屏蔽", setting: Settings.enableDanmuFilter, onChange: Settings.enableDanmuFilter.toggle()) {
                    enable in
                    if enable {
                        Task {
                            let toast = await VideoDanmuFilter.shared.update()
                            let alert = UIAlertController(title: String(localized: "同步结果"), message: toast, preferredStyle: .alert)
                            alert.addAction(.init(title: String(localized: "确定"), style: .cancel))
                            self.present(alert, animated: true)
                        }
                    }
                }
                Toggle(title: "移除重复弹幕", setting: Settings.enableDanmuRemoveDup, onChange: Settings.enableDanmuRemoveDup.toggle())
                Actions(title: "弹幕大小", message: "默认为36", current: Settings.danmuSize.title, options: DanmuSize.allCases, optionString: DanmuSize.allCases.map({ $0.title })) {
                    Settings.danmuSize = $0
                }
                Actions(title: "弹幕显示区域", message: "设置弹幕显示区域",
                        current: Settings.danmuArea.title,
                        options: DanmuArea.allCases,
                        optionString: DanmuArea.allCases.map({ $0.title })) {
                    Settings.danmuArea = $0
                }
                Toggle(title: "智能防档弹幕", setting: Settings.danmuMask, onChange: Settings.danmuMask.toggle())
                Toggle(title: "按需本地运算智能防档弹幕(Exp)", setting: Settings.vnMask, onChange: Settings.vnMask.toggle())

                // 添加弹幕透明度设置
                Actions(title: "弹幕透明度", message: "调整弹幕的透明度",
                        current: Settings.danmuAlpha.title,
                        options: DanmuAlpha.allCases,
                        optionString: DanmuAlpha.allCases.map({ $0.title })) { value in
                    Settings.danmuAlpha = value
                }

                // 添加弹幕描边宽度设置
                Actions(title: "弹幕描边宽度", message: "调整弹幕描边的粗细",
                        current: Settings.danmuStrokeWidth.title,
                        options: DanmuStrokeWidth.allCases,
                        optionString: DanmuStrokeWidth.allCases.map({ $0.title })) { value in
                    Settings.danmuStrokeWidth = value
                }

                // 添加弹幕描边透明度设置
                Actions(title: "弹幕描边透明度", message: "调整弹幕描边的透明度",
                        current: Settings.danmuStrokeAlpha.title,
                        options: DanmuStrokeAlpha.allCases,
                        optionString: DanmuStrokeAlpha.allCases.map({ $0.title })) { value in
                    Settings.danmuStrokeAlpha = value
                }
            }

            SectionModel(title: "港澳台解锁") {
                Toggle(title: "解锁港澳台番剧限制", setting: Settings.areaLimitUnlock, onChange: Settings.areaLimitUnlock.toggle())
                TextField(title: "设置港澳台解析服务器", message: "为了安全考虑建议自建服务器，公共服务器可用性难保证，请多尝试几个。\n公共服务器请参考：http://985.so/mjq9u", current: Settings.areaLimitCustomServer, placeholder: "api.example.com") {
                    Settings.areaLimitCustomServer = $0 ?? ""
                }
            }
        }
    }
}

extension SettingsViewController {
    func Toggle(title: String, setting: @autoclosure @escaping () -> Bool,
                onChange: @autoclosure @escaping () -> Void,
                extraAction: ((Bool) -> Void)? = nil) -> CellModel {
        let model = CellModel(title: title, desp: setting() ? "开" : "关") {
            update in
            onChange()
            extraAction?(setting())
            update()
        }
        model.isToggle = true
        return model
    }

    func Actions<T>(title: String,
                    message: String?,
                    current: @autoclosure @escaping () -> String,
                    options: [T],
                    optionString: [String],
                    onSelect: ((T) -> Void)? = nil) -> CellModel {
        return CellModel(title: title, desp: current()) { [weak self] update in
            guard let self else { return }
            let close: () -> Void = { [weak self] in
                self?.dismiss(animated: true, completion: update)
            }
            let screen = SettingsSelectionScreen(title: title, message: message,
                                                 state: SettingsSelectionState(options: optionString, current: current()),
                                                 onSelect: { index in
                guard options.indices.contains(index) else { return }
                onSelect?(options[index])
                close()
            }, onCancel: { close() })
            self.present(UIHostingController(rootView: screen), animated: true)
        }
    }

    func TextField(title: String,
                   message: String?,
                   current: @autoclosure @escaping () -> String,
                   placeholder: String?,
                   isSecureTextEntry: Bool = false,
                   onSubmit: ((String?) -> Void)? = nil) -> CellModel {
        return CellModel(title: title, desp: current()) { [weak self] update in
            guard let self else { return }
            let close: () -> Void = { [weak self] in
                self?.dismiss(animated: true, completion: update)
            }
            let screen = SettingsInputScreen(title: title, message: message, current: current(),
                                             placeholder: placeholder, isSecure: isSecureTextEntry,
                                             onSubmit: { value in
                onSubmit?(value)
                close()
            }, onCancel: { close() })
            self.present(UIHostingController(rootView: screen), animated: true)
        }
    }
}

extension SettingsViewController {
    private func createSnapshot(@ArrayBuilder<SectionModel> builder: () -> [SectionModel]) {
        sections = builder()
    }
}

private struct SettingsSelectionState {
    let options: [String]
    let selectedIndex: Int?

    init(options: [String], current: String) {
        self.options = options
        selectedIndex = options.firstIndex(of: current)
    }
}

private struct SettingsInputDraft {
    var text: String
    init(current: String) { text = current }
}

private struct SettingsSelectionScreen: View {
    let title: String
    let message: String?
    let state: SettingsSelectionState
    let onSelect: (Int) -> Void
    let onCancel: () -> Void
    @FocusState private var focusedIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(LocalizedStringKey(title)).font(.title2)
            if let message, !message.isEmpty { Text(LocalizedStringKey(message)).foregroundStyle(.secondary) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 16) {
                        ForEach(state.options.indices, id: \.self) { index in
                            Button { onSelect(index) } label: {
                                HStack {
                                    Text(LocalizedStringKey(state.options[index]))
                                    Spacer()
                                    if state.selectedIndex == index { Image(systemName: "checkmark") }
                                }
                            }
                            .buttonStyle(SettingsRowButtonStyle())
                            .accessibilityIdentifier("settings.option.\(index)")
                            .accessibilityLabel(state.options[index])
                            .focused($focusedIndex, equals: index)
                            .id(index)
                        }
                    }.padding(24)
                }
                .onAppear {
                    let index = state.selectedIndex ?? state.options.indices.first
                    if let index { proxy.scrollTo(index, anchor: .center) }
                    focusedIndex = index
                }
                .scrollViewportFade()
            }
            Button("取消", action: onCancel).buttonStyle(SettingsRowButtonStyle())
                .accessibilityIdentifier("settings.cancel")
        }
        .padding(60)
        .frame(maxWidth: 1100, maxHeight: .infinity)
        .accessibilityIdentifier("settings.selection")
        .onExitCommand(perform: onCancel)
    }
}

private struct SettingsInputScreen: View {
    let title: String
    let message: String?
    let placeholder: String?
    let isSecure: Bool
    let onSubmit: (String) -> Void
    let onCancel: () -> Void
    @State private var draft: SettingsInputDraft

    init(title: String, message: String?, current: String, placeholder: String?, isSecure: Bool,
         onSubmit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.placeholder = placeholder
        self.isSecure = isSecure
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _draft = State(initialValue: SettingsInputDraft(current: current))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(LocalizedStringKey(title)).font(.title2)
            if let message, !message.isEmpty { Text(LocalizedStringKey(message)).foregroundStyle(.secondary) }
            Group {
                if isSecure { SecureField(placeholder ?? "", text: $draft.text) }
                else { SwiftUI.TextField(placeholder ?? "", text: $draft.text) }
            }
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("settings.input")
            .onSubmit { onSubmit(draft.text) }
            Button("确定") { onSubmit(draft.text) }.buttonStyle(SettingsRowButtonStyle())
                .accessibilityIdentifier("settings.confirm")
            Button("取消", action: onCancel).buttonStyle(SettingsRowButtonStyle())
                .accessibilityIdentifier("settings.cancel")
        }
        .padding(60)
        .frame(maxWidth: 1100, maxHeight: .infinity)
        .onExitCommand(perform: onCancel)
    }
}

private struct SettingsScreen: View {
    let sections: [SettingsViewController.SectionModel]
    let onMenu: () -> Void

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 24) {
                Text("设置")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(height: 64)
                HStack(spacing: 20) {
                    Image("App Icon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: min(560, geometry.size.width * 0.4), height: 336)
                        .clipShape(RoundedRectangle(cornerRadius: 48))
                        .frame(width: geometry.size.width * 0.5, height: max(0, geometry.size.height - 118))
                        .offset(y: -(30 + 64 + 24) / 2)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(sections, id: \.title) { section in
                                Text(LocalizedStringKey(section.title))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 20)
                                ForEach(section.items, id: \.title) { item in
                                    SettingsRow(model: item)
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 24)
                    }
                    .scrollViewportFade()
                }
                .padding(.trailing, 70)
            }
            .padding(.top, 30)
        }
        .onMoveCommand { direction in
            if direction == .left { onMenu() }
        }
        .onExitCommand(perform: onMenu)
        .onReceive(NotificationCenter.default.publisher(for: EVENT_COLLECTION_TO_TOP)) { _ in
            onMenu()
        }
    }
}

private struct SettingsRow: View {
    let model: SettingsViewController.CellModel
    @State private var revision = 0
    @FocusState private var focused: Bool

    var body: some View {
        let _ = revision
        Group {
            if model.isToggle {
                Toggle(LocalizedStringKey(model.title), isOn: Binding(
                    get: { model.desp() == "开" },
                    set: { value in
                        guard value != (model.desp() == "开") else { return }
                        activate()
                    }
                ))
                .toggleStyle(SettingsCapsuleToggleStyle())
            } else {
                Button(action: activate) {
                    HStack {
                        Text(LocalizedStringKey(model.title))
                            .padding(.leading, 16)
                        Spacer(minLength: 10)
                        Text(LocalizedStringKey(model.desp()))
                            .font(.body)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(SettingsRowButtonStyle())
            }
        }
        .font(.subheadline)
        .focused($focused)
        .onAppear { revision &+= 1 }
    }

    private func activate() {
        if !model.isToggle { focused = false }
        model.action? {
            revision &+= 1
            focused = true
        }
    }
}

private struct SettingsRowButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .frame(height: 80)
            .background(focused ? Color.white : (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08)), in: Capsule())
            .foregroundStyle(focused ? Color.black : Color.primary)
            .environment(\.colorScheme, focused ? .light : colorScheme)
            .scaleEffect(focused ? 1.02 : 1)
            .animation(.easeOut(duration: 0.18), value: focused)
    }
}

// Native tvOS switch styling uses whole-row state text, so only the visual
// presentation is customized; Toggle retains its binding/accessibility role.
private struct SettingsCapsuleToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                    .padding(.leading, 16)
                Spacer(minLength: 10)
                Capsule()
                    .fill(configuration.isOn ? Color.green : Color.gray.opacity(0.6))
                    .frame(width: 76, height: 40)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 30, height: 30).padding(.horizontal, 5)
                    }
            }
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityValue(configuration.isOn ? "开" : "关")
    }
}

extension FeedDisplayStyle {
    var desp: String {
        switch self {
        case .big:
            return String(localized: "\(bigItmeCount)个")
        case .large:
            return String(localized: "\(largeItmeCount)个")
        case .normal:
            return String(localized: "\(normalItmeCount)个")
        case .sideBar:
            return "-"
        }
    }
}
