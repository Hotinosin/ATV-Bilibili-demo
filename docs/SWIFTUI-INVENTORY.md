# SwiftUI 持续迁移清单

设置页中英文本地化（2026-10-07）：当前语言目录 75 项补齐英文翻译，
清除不相关的药品说明注释，保留动态占位符及仍使用的登录、旧推荐文字。
设置标题、开关、选项与说明接入本地化，移除相关推荐模式的误放画质提示。
`check-localizations.rb` 检查目录、占位符和设置文案覆盖通过；
`/tmp/atv-settings-localization-final-build.log` 构建成功；
`/tmp/atv-settings-localization-ui.log` 中英文两项原生测试通过、0 失败。
范围仅为语言目录及设置页，其余菜单、详情、播放等尚未全量本地化。
语言跟随系统偏好；本次没有添加应用内语言切换或更新真机。

详情视频行居中（2026-10-07）：共用行显露锚点由 bottom 改为 center，
适用于选集、合集和推荐视频。原生测试连续右移四次，推荐卡片 y 均为
400.28pt，没有进入评论焦点，并验证上移返回信息卡按钮。
`/tmp/atv-detail-center-build.log` 构建成功；`/tmp/atv-detail-center-ui.log`
1 项测试、0 失败，46.490 秒。源码契约与 diff 检查通过。
本次未覆盖季选择、选集范围按钮或真机；未重新打包 IPA。

详情向上焦点返回（2026-10-07）：原生复现推荐卡片向右移动后，连续上移无法
进入信息卡按钮。横向列表补齐上一行的显式焦点请求，最上方列表返回上次
聚焦的操作按钮，列表更新清除旧焦点索引。`/tmp/atv-detail-up-chain-ui.log`
新增返回路径断言后 1 项原生测试、0 失败，40.481 秒；同时覆盖下移保留上下文。
按钮与推荐状态脚本通过。未验收季选择及选集范围按钮的向上边界。

详情页嵌套滚动复验（2026-10-07）：新增 `testDetailFirstDownKeepsContext`，
当前外层没有 scrollPosition 绑定，但从合集下移至推荐视频仍复现卡片 y=14.28pt
贴顶。列表焦点回调改为在嵌套自动显露之后，将对应行 scrollTo 到视口 bottom，
保留封面布局高度与初始播放焦点。修复后合集与推荐卡片 y=770.28pt，右移仍保留
上方上下文。`/tmp/atv-detail-row-reveal-build.log` 构建成功；
`/tmp/atv-detail-row-reveal-ui.log` 两项原生测试、0 失败，70.821 秒，
覆盖首次下移、合集到推荐下移、推荐横向切换和初始播放焦点。
本次未覆盖选集范围按钮、季选择、评论底部与真机；未重新打包 IPA。

中断任务补验（2026-10-07）：详情信息卡建立默认焦点范围，播放按钮使用显式
Namespace 的 prefersDefaultFocus；顶部原生 segmented Picker 使用 small 控件规格，
保留与折叠侧栏一致的 64pt 容器高度。构建日志
`/tmp/atv-initial-play-small-tabs-20261007-build.log` 为 BUILD SUCCEEDED；
`/tmp/atv-initial-play-small-tabs-20261007-ui.log` 两项原生测试通过、0 失败：
进入长标题详情时播放按钮实际聚焦且可点击，侧栏 64pt 布局与顶部焦点导航正常。
这两项不覆盖近期评论底部可见性与连续滚动问题；此前相关专项失败仍需另行复验。
旧 Release IPA 尚未包含这些 10 月 7 日界面修改。

最终统一验收终态（2026-10-06）：
`/tmp/atv-rewind-final-unified-ui.log` 退出 0，50 项、0 失败，5850.803 秒，
`TEST SUCCEEDED`。结果包为
`/tmp/atv-native-ui-build/Logs/Test/Test-Acceptance-2026.10.06_10-09-15-+0800.xcresult`。
覆盖主应用 43 项、评论 2 项、跑马灯 3 项和 Loading 生命周期 2 项；
历史续播、分页、季切换、焦点返回、普通弹幕与直播长测、反复播放退出均通过。
当前状态以本段为准；下方按时间记录的“待验收”和失败描述保留为历史证据。
Release 无签名包 `build/ipa/BilibiliAtv.ipa` 校验值为
`6f2701d5cfd7257909ed21e9c642eba1f67d77c084f456fe00444e811c9c0059`，
与本轮生产代码一致。未更新真机，真实扫码、手机投屏和 tvOS18.6 运行验收仍为外部范围。

回退前置检查专项终态（2026-10-06）：
`/tmp/atv-rewind-precondition-batch-ui.log` 退出 0，3 项、0 失败，3047.639 秒。
ExtendedPlaybackLifecycle 1274.045 秒，OrdinaryDanmuWithoutMask 918.867 秒
（38:48 → 53:52），PlaybackSoak 854.727 秒均通过。真实回退第 121 次余量
1034 → 1043、第 141 次 1202 → 1210，证明原 120 次上限不足；新版按时长
增长的预算达到余量后完成原观察与退出断言，无生产代码修改。
最终完整 50 项复验已启动：`/tmp/atv-rewind-final-unified-ui.log`。
当前 Release IPA 与生产版本一致，仍待完整终态；先前失败结果保留。

第二次完整复验终态（2026-10-06）：
`/tmp/atv-history-precondition-final-unified-ui.log` 退出 1，50 项、3 失败，
4346.778 秒。HistoryResume 已通过；失败为 ExtendedPlaybackLifecycle 的
回退焦点准备竞态，以及 OrdinaryDanmuWithoutMask、PlaybackSoak 的固定
120 次回退预算未达到 1320 秒要求。其余 47 项通过，包括全部受控 UI 测试。
测试 helper 已将焦点准备移至实际回退分支，操作预算按观察时长增长，补充
阶段读数和失败时完整层级；每次回退增加时间、观察时长及播放进度断言均保留。
生产代码未改。三项新版专项已启动：
`/tmp/atv-rewind-precondition-batch-ui.log`，尚未终态；最终统一验收仍未完成。

回退前置检查竞态（2026-10-06）：
当前 `/tmp/atv-history-precondition-final-unified-ui.log` 中 HistoryResume
141.325 秒通过，但 ExtendedPlaybackLifecycle 第 5 轮在回退前置检查失败。
日志先后读剩余时间跨越阈值，未打印 REWIND ENTRY FOCUS 即直接按 Left；
失败层级显示焦点仍在信息 Tab，不在时间轴。测试 helper 已将首次时间轴准备
移到实际需要回退的循环分支，保留每次回退必须增加剩余时间的断言；生产代码
未变。当前套件继续运行旧二进制，结果不受源码修改影响，修正后的专项尚待验证。

当前 Release 待验收产物（2026-10-06）：
`fastlane build_unsign_ipa` 在 `/tmp/atv-final-focus-release-ipa.log` 退出 0。
`build/ipa/BilibiliAtv.ipa` 已替换旧候选，ZIP 完整性检查通过；解包验证为
AppleTVOS、arm64、MinimumOSVersion 18.6、SDK 27.0，codesign 明确无签名。
SHA-256：`6f2701d5cfd7257909ed21e9c642eba1f67d77c084f456fe00444e811c9c0059`。
包含最新生产焦点修复，未安装任何真机。完整 UI 复验尚未终态，因此产物
仍为待验收状态，不代表目标完成或最低版本实际运行验收。

历史续播专项复验（2026-10-06）：
`/tmp/atv-history-duration-recheck-ui.log` 退出 0，HistoryResume 130.850 秒通过，
实际退出前 42:28 → 历史重开后 42:46；保留原续播上下限断言，生产代码未改。
已启动含该前置检查的完整套件
`/tmp/atv-history-precondition-final-unified-ui.log`，终态未出，不能将先前
49/50 的完整失败改写为通过。

完整套件终态（2026-10-06）：
`/tmp/atv-final-handoff-unified-ui.log` 退出 1，50 项、1 失败，5876.800 秒；
49 项通过，唯一失败为 HistoryResume 在 65 秒观察后读取时间时已回到详情页。
包括两类直播、普通弹幕、普通视频长停留、10 轮与两组 3 轮生命周期、切季及
受控 Loading 在内的其余项目通过，不替代这一项失败。历史测试此前缺少剩余
时长前置检查；现补开播后 180 秒余量及完整失败层级，保留原 65 秒观察与
续播时间上下限断言，专项 `/tmp/atv-history-duration-recheck-ui.log` 正在运行。
这尚不能证明是样本片尾问题或宣称已修复，最终完整复验与 IPA 仍未完成。

最终脚本复验（2026-10-06）：
`/tmp/atv-final-refresh-script-checks.log` 退出 0，66 项全部通过，包含最新
单卡片焦点交接回归。首次沙盒运行因 Swift 编译缓存写入权限失败；授权后
完整重跑通过，不属于应用代码失败。完整 UI 套件仍在运行，尚未给出最终
全绿结论；不能以脚本检查替代原生焦点、播放生命周期及外部设备验收。

焦点／倍速时长批次全部通过（2026-10-06）：
`/tmp/atv-focus-duration-batch-ui.log` 退出 0，4 项、0 失败，1452.187 秒。
CinemaFilterFocusAndScrolling 24.950 秒，LivePlaybackExit 50.763 秒，
LivePlaybackSoak 666.840 秒，OrdinaryDanmuWithoutMask 709.634 秒；
弹幕起止 25:27 → 40:32，保留实际进度、防挡关闭与退出断言。
已启动当前生产修复和测试版本的完整 50 项验收：
`/tmp/atv-final-handoff-unified-ui.log`，专用模拟器不变，终态仍待结果。
此专项通过不将此前完整失败改为通过，最终 Release 包尚未重新生成。

单卡片焦点修复与专项复验（2026-10-06）：
`/tmp/atv-live-target-diagnostic-ui.log` 复现真实单卡片布局：卡片在左侧，
顶部居中 Tab 向下无候选；不是标题占位判断。SegmentViewController 增加
非空共享 Feed 的显式交接，`check-navigation-focus.rb` 先红后绿；
`/tmp/atv-single-card-focus-build.log` 构建通过，
`/tmp/atv-live-single-card-focus-ui.log` 同一标题真实直播进入／退出通过
（51.057 秒）。随后收窄为仅 SDK 无向下内容候选时兜底，保留影视筛选路径；
回归覆盖空列表／单卡片／正常候选，最终 Debug 构建通过。
新四项批次 `/tmp/atv-focus-duration-batch-ui.log` 验证影视筛选、直播两项
及 2 倍速时长余量的普通弹幕；仍待终态。此前 IPA 候选不含此生产修复，
最终必须重新打包，不能交付旧候选作为已验收最终包。

最终控制栏完整批次终态（2026-10-06）：
`/tmp/atv-final-controls-unified-ui.log` 50 项中 47 项通过，直播入口两项
各产生两条失败，普通弹幕一项失败，共 5 条断言，5381.968 秒，runner 退出 1。
结果 `/tmp/atv-native-ui-build/Logs/Test/Test-Acceptance-2026.10.06_04-21-39-+0800.xcresult`。
其余历史、分页、普通视频停留、反复播放、设置／季选择与受控视觉测试通过，
不能据此称最终全绿。当前开始短直播目标诊断：
`/tmp/atv-live-target-diagnostic-ui.log`，使用新增 AX 树与截图诊断，待结果。

最终完整复验普通弹幕片尾证据（2026-10-06）：
本轮 OrdinaryDanmuWithoutMask 在 780.588 秒失败，结束 AX 树明确为
detail.scroll／detail.action.play，没有 AVKit 播放器；不能解释为仅隐藏时间控件。
此前专项 600 秒内进度 15:37 → 30:42 也显示非 1 倍速，原 700 秒剩余
前置条件不足以保证 2 倍速下完成 600 秒观察。测试现按最高 2 倍速为
普通弹幕／视频停留预留 1320 秒，评论两阶段预留乘以 4 加 120 秒；
进度及返回断言不降低，生产播放速度与用户偏好不改。修正仍需实际复验，
不改写当前完整批次失败。

最终完整复验直播焦点未闭环（2026-10-06）：
`/tmp/atv-final-controls-unified-ui.log` 的 LivePlaybackExit／LivePlaybackSoak
分别在 105.907／105.116 秒失败，目标 `feed.item.1` 标题为“请user查看最新动态”，
连续 Down 后焦点仍停在“正在直播”。源码无该占位文本，接口返回房间标题，
不能仅凭标题称其为占位项；尚需界面树区分隐藏列表、失效目标与真实焦点故障。
已补充目标选取前 AX 树及失败截图，仅影响下一批测试；当前批次继续运行。
未进入本轮直播播放，不用以前的直播通过替代本轮失败。

普通弹幕专项终态及最终完整复验（2026-10-06）：
`/tmp/atv-danmu-visible-time-recheck-ui.log` 退出 0，普通弹幕专项通过。
强制显示控制栏后时间为 15:37 → 30:42，实际推进断言及普通弹幕开启、
防挡关闭、观察与退出流程执行。仅修正测试导航／可见读数，生产代码未改。
该通过关闭专项，不改写此前完整套件失败。已启动最终测试版本的完整批次，
日志 `/tmp/atv-final-controls-unified-ui.log`，仍待终态再做交付审计。

普通弹幕时间读数未闭环（2026-10-06）：
`/tmp/atv-danmu-controls-recheck-ui.log` 菜单导航通过，但 600 秒观察后
进度差仅 8 秒，专项退出 65。日志显示结束读取前未发遥控器指令：
旧 AXElapsedTime 仍存在导致显示步骤被跳过，尚不能区分陈旧 AX 值与停播。
测试已取消存在即跳过，强制唤出原生控制栏后等待并打印起止时间及 AX 树；
仍保留至少 550 秒进度断言，生产代码不变。新专项日志
`/tmp/atv-danmu-visible-time-recheck-ui.log`，当前未验收通过。

普通弹幕专项诊断与修正候选（2026-10-06）：
`/tmp/atv-danmu-menu-diagnostic-ui.log` 运行 785.649 秒后退出 65；
菜单进入／弹幕开启成功，但观察结束直接读取不存在的 AXElapsedTime 失败。
保留该失败，不能将 600 秒停留视为实际进度通过。测试现先按实际焦点层级
进入原生控制栏，观察后通过 Up／Down 显示并等待时间字段；生产代码不变，
实际推进至少 550 秒、普通弹幕开启、防挡关闭与退出恢复断言保持不变。
`/tmp/atv-danmu-controls-recheck-ui.log` 已编译并运行；无需时间回退的样本
在菜单入口显示“播放设置”实际聚焦，随后 Show Danmu 聚焦且开启，
起始时间约 00:13、剩余 1:00:35，正在完整观察，终态仍待结果。

新版统一验收终态（2026-10-06）：
`/tmp/atv-final-confirmed-unified-ui.log` 完整运行 50 项，49 项通过，
OrdinaryDanmuWithoutMask 一项产生两条断言失败；共 5343.299 秒，
runner 退出 1。历史续播、10 轮生命周期、普通视频／直播长时间播放、
反复播放返回、两处切季、评论富文本、marquee 与 Loading 受控测试均通过。
结果为 `/tmp/atv-native-ui-build/Logs/Test/Test-Acceptance-2026.10.06_02-12-25-+0800.xcresult`。
已启动包含菜单入口 AX 树／失败截图诊断的单项复验，日志
`/tmp/atv-danmu-menu-diagnostic-ui.log`；不将完整套件改称全绿。

新版统一验收未闭环项（2026-10-06）：
`/tmp/atv-final-confirmed-unified-ui.log` 的 LivePlaybackSoak 已通过
（667.200 秒），但 OrdinaryDanmuWithoutMask 在 146.011 秒失败，
原因是测试没有聚焦到“播放设置”，尚未执行本轮弹幕 600 秒观察。
日志 50–57 秒显示几何焦点助手在全屏 Other 与 AVLegibleSettings 之间
反复 Down／Up，不能据此认定弹幕或播放器生产故障；需检查原生控制栏
的实际焦点路径。保留原断言与失败日志，完整批次继续，不标记全绿。

新版统一验收中间证据（2026-10-06）：
`/tmp/atv-final-confirmed-unified-ui.log` 已完成前 17 项，均通过。
其中 CommentMemoryNavigation 448.820 秒，ExtendedPlaybackLifecycle
1099.757 秒且完整执行 10 轮；FeedGridPaginationAndFocus 19.466 秒，
HistoryFirstColumnLeftBoundary 20.192 秒。进程仍在继续，不计为完整套件通过。
候选 `build/ipa/BilibiliAtv.ipa` 的 `unzip -t` 退出 0，压缩数据无错误；
该完整性检查不替代剩余 UI 验收或最终发布核验。

最终切季视觉复核与新版统一套件（2026-10-06）：
从最终季切换 xcresult 导出并查看 `E84CA37D-6500-4B65-B3AC-DD4A9969FD76.png`，
实际磨砂封面背景、中央 spinner、原生信息 Tab 和横向季／选集可见；
SeasonNavigation 后续真实播放及切季断言通过。图片位于
`/tmp/atv-final-season-attachments/`，不是 mock 效果图。
已启动含已验证剩余时长前置检查／回退专项的新版完整验收，日志
`/tmp/atv-final-confirmed-unified-ui.log`。生产代码与已构建 Release 候选不变，
本轮只更新测试契约；仍等待完整终态，不将历史日志改为全绿。

回退分支真实覆盖（2026-10-06）：
最初 `/tmp/atv-rewind-probe-ui.log` 失败，Left 落在简介 Tab，未增加剩余时间。
测试路径改为回退前两次 Up 后，`/tmp/atv-rewind-resume-ui.log` 退出 0，
PlaybackObservationRewind 通过（74.464 秒）。剩余时间从 2645 秒增加为
2667 秒，并保留随后 15 秒观察内实际进度至少推进 10 秒的断言，确认没有
停在暂停。仅改测试焦点路径，未改生产行为；`git diff --check` 通过。

两项失败专项复验终态（2026-10-06）：
`/tmp/atv-observation-precondition-recheck-ui.log` 退出 0，两项、0 失败，
总计 1554.226 秒：评论停留 450.528 秒、扩展 10 轮 1103.698 秒。
循环保留 45 秒实际推进和源卡片身份／标题／焦点返回断言，没有跳过轮次。
完整旧套件仍保留 2 失败历史；新版专项关闭这两个场景，不改写原日志。
强制回退短专项已启动，日志 `/tmp/atv-rewind-probe-ui.log`，尚待结果。

评论停留专项复验通过（2026-10-06）：
`/tmp/atv-observation-precondition-recheck-ui.log` 中 CommentMemoryNavigation
通过（450.528 秒），新版剩余时长前置检查后完整执行播放、评论、详情、
返回阶段，保留焦点与进入断言。扩展 10 周期复验仍运行；本轮样本足够长，
不能以此声称遥控器回退分支已经实际覆盖，也不直接证明没有内存泄漏。

完整套件终态（2026-10-06）：
`/tmp/atv-final-unified-20261006-ui.log` 49 项、2 失败、0 跳过，
5444.161 秒；失败仅 CommentMemoryNavigation 与 ExtendedPlaybackLifecycle。
评论受控 2 项、marquee 3 项、Loading 2 项均通过；主应用 42 项中 40 项通过。
不得称完整套件全绿。测试进程已终止，随后开始新版剩余时长前置检查下的
两项专项复验，日志 `/tmp/atv-observation-precondition-recheck-ui.log`，
其结果仍待终态；Release 候选包尚未提升为最终验收包。

停留测试前置检查候选（2026-10-06）：
NativeUI 已增加读取 AXRemainingTime 的共享检查，时长不足时仅通过遥控器
Left 回退，每次必须实际增加剩余秒数才继续；循环至少剩余 120 秒、
600 秒停留至少剩余 700 秒、评论两阶段观察保留额外 120 秒余量。
历史续播专项未改变。`/tmp/atv-observation-precondition-build.log` 的
build-for-testing 退出 0；实际回退路径尚未执行，不计为修复通过。
`git diff --check` 当前通过；本机 simctl 仅列出 tvOS 27.0 运行时，
tvOS18.6 仍只有部署／编译兼容证据，不能声称最低版本实际运行通过。

停留样本片尾证据（2026-10-06）：
最终套件日志中同一样本详情时长为 `1小时49秒`（3649 秒）；评论面板
观察前 AVKit 为 `1:00:08`、剩余 `-00:40`，第二次 15 秒 Down／Up 后
已接近片尾。扩展循环第三轮起点 3648 秒，只剩约 1 秒，45 秒推进断言
不适用于该起点；下一轮从 14 秒开始与片尾后重新播放一致。
两项测试未保证足够剩余时长，是当前证据可确认的验收前置条件缺口。
需经真实遥控器将样本定位到足够早的位置，并验证该位置再重跑；不删除
焦点／进度断言，不将此证据直接扩大为生产不存在暂停／焦点缺陷的结论。

最终入口源码审计（2026-10-06）：
独立只读复核 SceneDelegate／AppDelegate 初始工厂、Menus.setupData、登录／
退出与 DLNA 播放入口，没有发现新增遗漏的实际可达 UIKit 自绘页面。
FocusToMenuView 为无展示内容的 1pt 焦点通知边界；旧菜单 IBOutlet 的父树
已移除，旧登录 Storyboard 不由当前直接创建的登录工厂实例化。旧自绘 cell／
button 引用仅在定义、旧组件内部或自身 XIB，属于清理候选而非活动迁移遗漏。
该审计未构建、未操作模拟器，不替代完整 UI 验收。

最终套件扩展循环未闭环（2026-10-06）：
日志 `/tmp/atv-final-unified-20261006-ui.log` 的扩展循环第三轮，起点
3648 秒、观察 45 秒后推进差值 0，进度断言失败；同轮源历史卡片身份／
焦点返回仍通过。不能把返回通过解释为播放通过。已仅补充失败焦点树／
截图诊断，未降低进度断言，后续需区别暂停、缓冲和取值原因。
本次仍运行诊断修改之前的已构建套件，不把未执行的新诊断计为运行证据。

最终套件首个未闭环项（2026-10-06）：
`/tmp/atv-final-unified-20261006-ui.log` 的 CommentMemoryNavigation
在 158.66 秒执行第二次 Down／Up 后未找到聚焦评论，162.778 秒终止该项。
现有日志只保存了观察前焦点树，不能据此认定生产缺陷或测试动画时序问题。
未降低断言、未修改正在测试的生产代码，整套继续运行；该项需补充失败时
焦点树并复验，最终统一验收仍未通过。

长周期批次终态及最终统一验收启动（2026-10-06）：
`/tmp/atv-stable-playback-soak-batch-ui.log` 退出 0，4 项测试、0 失败，
总计 2098.101 秒。HistoryFirstColumnLeftBoundary 22.392 秒、
LivePlaybackSoak 668.561 秒、OrdinaryDanmuWithoutMask 712.023 秒、
PlaybackSoak 695.125 秒；普通视频包含源卡片稳定身份／标题及退出焦点恢复。
已启动当前产物的完整 `scripts/run-native-ui.rb`，仅使用专用模拟器
`19B2319A-041B-42CB-BC02-188568214EF6`，日志
`/tmp/atv-final-unified-20261006-ui.log`。最终套件尚无终态，不标记目标完成。

普通弹幕长周期实际验收（2026-10-05）：
`/tmp/atv-stable-playback-soak-batch-ui.log` 中 OrdinaryDanmuWithoutMask
通过（712.023 秒）。实际 AX 实心弹幕图标确认开启，智能防挡设置关闭；
连续观察 600 秒并断言实际播放进度至少推进 550 秒，完成退出和设置恢复。
未以按钮存在代替开启状态，不把本次存活／进度验证解释为无泄漏证明。
同批普通视频源身份返回验收及最终统一套件仍在等待完成。

直播长周期实际验收（2026-10-05）：
`/tmp/atv-stable-playback-soak-batch-ui.log` 中 LivePlaybackSoak 通过
（668.561 秒），AVKit 实际时钟由 1412 分推进至 1422 分；退出后源卡片
identifier／title 与焦点断言通过，随后停留仍在前台。测试使用独立模拟器，
未更新真机。这证明本次真实直播播放／退出路径，不证明内存无泄漏；
同批普通弹幕、普通视频测试及最终统一套件仍未完成。

Release 候选包核验（2026-10-05）：
`fastlane build_unsign_ipa` 退出 0，日志 `/tmp/atv-current-release-ipa.log`。
产物 `build/ipa/BilibiliAtv.ipa` 的 Payload 已检查：AppleTVOS、arm64、
MinimumOSVersion 18.6、appletvos27.0／Xcode 27；codesign 明确未签名。
SHA256：`945e074a10bb8c3be99a48b7611ed81ac34d13f448b41f84177bb5bc0fa81aea`。
这是候选包，不表示统一 UI 或真机验收完成。
当前长周期批次中 HistoryFirstColumnLeftBoundary 已实际通过（22.392 秒），
日志 `/tmp/atv-stable-playback-soak-batch-ui.log`；其余播放测试仍运行中。

当前批次统一脚本回归（2026-10-05）：
`/tmp/atv-history-final-script-checks.log` 明确终态 ALL CHECKS PASSED: 66，
进程退出 0。包含实际历史身份方法、切季竞争、增量去重、请求取消和并发上限，
以及保留原断言的方向／导航检查。脚本中仅静态或 host doubles 的条目仍遵循
各自输出限制，不扩展为原生焦点、实际 HTTP、真机或 tvOS18.6 运行时证明。
独立模拟器长周期观察仍未结束，统一 UI 验收不能因脚本全绿而计完成。

历史修复首次实际验收（2026-10-05）：
`/tmp/atv-history-stable-return-ui.log` 的 HistoryResume 通过（123.648 秒），
三周期 RepeatedPlaybackLifecycle 以源内容 identifier／title 严格断言通过。
套件仍失败：左边界测试使用旧 feed.item.2 找不到稳定历史 ID；已改按
移动前屏幕位置和稳定 identifier 确定第一／第二项，复验另行进行。
不能将此套件记为统一通过。新版普通弹幕测试确认填充图标为实际开启，
复用播放设置原生入口并只恢复自身更改，十分钟观察尚待实际结果。

历史稳定内容身份修复批次（2026-10-05）：
三周期旧诊断虽通过任意焦点检查，首轮从第 18 项播放返回却落到其他视频，
不能计源卡片恢复。当前拆分 UI Key 与完整数据值，History 按有效 epid 或
aid/cid 标识；不修改业务 Hashable，元数据仍使用最新完整对象绘制。
History 请求增加代次检查，仅详情返回刷新完成且页面可见后恢复一次，
目标消失明确回退首卡。`check-history-focus-identity.rb`、新版方向／导航
回归通过；`/tmp/atv-history-identity-build.log` 应用构建成功。
`/tmp/atv-history-stable-return-ui.log` 实际续播、左边界及严格源内容恢复
验收进行中，尚未计通过；当前测试用历史稳定 AX ID，不只比较排名。

播放收尾复核（2026-10-05）：
`/tmp/atv-playback-lifecycle-recheck-ui.log` 五项均失败，不能沿用旧播放观察
结果作为退出验收。独立审查确认 Soak 循环返回卡片可见后仍继续 Menu，
最终焦点在历史记录 Tab；新版分离退出到来源页面与十秒恢复焦点断言，
不主动 focus 卡片掩盖生产缺陷。Extended 首轮返回已有持续无焦点迹象，
新增当轮断言和完整 AX 失败记录，三周期诊断进行中。
直播查询修正为公开 `isHittable` 属性检查（不使用无效 XCTest 查询键）后，
`/tmp/atv-live-entry-public-property-ui.log` 短周期真实播放与退出通过，
耗时 54.082 秒；不替代 600 秒直播观察。
历史刷新可能因 progress/view_at 等可变字段改变完整对象焦点身份；
仍待独立修复与验证，不能仅改相等性而忽略元数据显示更新。

最新针对性模拟器验收（2026-10-05）：
当前切季修复构建的 `testSeasonNavigation` 通过（107.450 秒）。
`/tmp/atv-loading-focus-recheck-ui.log` 三项测试全部通过：相关视频向右焦点
28.172 秒；待加载退出后的夹具 AVKit／stage／Loading 弱引用释放 28.055 秒；
替换封面、旧红图隔离及重复 host 释放 29.937 秒。加载诊断限定实际
scaleAspectFill 大尺寸图片视图，截图仍要求绿色覆盖超过半数、无红色污染。
该释放证据属于真实生产 LoadingHost 的独立 AVKit 夹具，不替代完整播放器
生命周期或证明取消后旧 HTTP 已送达。长周期播放／普通弹幕／直播复验另行执行。

切季请求竞争修复（2026-10-05）：
`check-season-sequence-race.rb` 提取实际 `loadEpisodeSequenceIfNeeded` 方法，
用可控、不配合取消的请求边界复现旧 A 迟到覆盖新 B 序列，以及取消后仍发起
备用请求两项失败。生产方法新增加载代次参数，在入口及两处请求 await 后
检查取消与当前代次；同一回归修复后全部通过。host doubles 不覆盖真实 HTTP、
完整 performLoad 或 AVKit。当前应用构建 `/tmp/atv-season-race-build.log`
成功；独立模拟器季选择、Loading 容器及发现焦点复验仍在进行。
发现焦点复验显示焦点已向右移动，但辅助功能列表随焦点重排，索引 1 指向
左侧卡片；测试改用移动前横向位置及稳定 identifier，改版尚待实际复验。
上一轮完整套件 `/tmp/atv-current-unified-native-ui.log` 已结束且失败，
主应用 42 项中 35 通过、5 失败、2 跳过，不能记为统一验收通过。

600 秒播放观察结果（2026-10-05）：
后续审查发现旧退出循环只判断网页推荐、无浏览返回断言；因此本次通过
只计播放计时推进，不计退出返回通过。新版已捕获实际源卡片 identifier／label，
逐次 Menu 条件等待，必须恢复该卡片焦点才能进入退出后观察，尚待复验。
当前完整套件 testPlaybackSoak 通过，耗时 684.275 秒，日志
`/tmp/atv-current-unified-native-ui.log`。实际播放计时推进和前台检查通过；
仍不证明无泄漏，其他生命周期失败和直播缺样本不能由此覆盖。
PID67614 约第 8 分钟 RSS 522032 KiB、第 10 分钟 522480 KiB，
仅两点相近采样，不扩展为长期或真机性能结论。

完整套件阶段统计（2026-10-05，未结束）：
当前日志已完成 26 项通过、3 项失败、2 项无关注直播样本跳过；600 秒播放
观察仍在执行。失败为发现面板即时焦点断言、长周期第二轮入口、普通弹幕
设置后跳转入口；新版测试已补强并构建通过，仍待运行，不能覆盖旧失败结果。
播放观察 PID67614 运行约 8 分钟时 RSS 522032 KiB（约 510 MB）、CPU 27.3%。
这不是之前 PID63431 的退出样本，不跨实例比较为回收或增长结论。

新版验收工程编译（2026-10-05）：
`/tmp/atv-native-updated-tests-build.log` TEST BUILD SUCCEEDED，独立目录
`/tmp/atv-native-next-build`；包含 Loading fixture 测试注册、发现面板条件等待、
循环历史入口、普通弹幕重启入口及直播搜索备用路径。当前旧完整套件仍在
执行 600 秒播放停留，新版尚未运行，不将编译结果计为实际焦点／播放通过。

长周期／直播测试入口补强（2026-10-05，待复验）：
ExtendedPlaybackLifecycle 第一轮返回历史页后仍按根 Tab 入口一次 Left，
失败快照包含目标长视频及历史 Tab，未建立侧栏边界前置条件。辅助函数现优先
聚焦当前历史页目标，并记录每轮返回实际焦点；侧栏缺失 guard 终止避免连带错误。
直播检查现分别等待卡片存在和取得焦点，不再把焦点失败当无房间 Skip，
所有提前退出均 terminate。缺少实际直播样本仍属于未验收，不当通过。

完整套件新发现（2026-10-05，尚未复验）：
`/tmp/atv-current-unified-native-ui.log` 的 testDiscoveryPanelFocus 在 Right 后
立即读取第二张卡片焦点失败。已保留目标断言并改为最多 5 秒条件等待，失败
输出实际焦点树；未修改生产实现，不能在复验前认定只是动画时序。
套件继续执行生命周期循环，不因单项失败重启。Loading fixture 视觉采样
扩大为覆盖层内部 1480×500pt，绿色比例需超过 50%，不再使用局部 100 像素。
旧请求取消后尝试释放响应只证明未污染，不证明客户端收到迟到响应。

Loading 受控宿主验收接入（2026-10-05，待实际运行）：
新增 `scripts/Fixtures/LoadingProbe.swift`、`scripts/NativeUI/LoadingProbeAcceptance.swift`
和 `scripts/check-native-loading.rb`，已注册 Acceptance 工程与统一 fixture 安装。
拼装真实生产 LoadingHost／View／State、CachedRemoteImage、AVKit 和 Kingfisher，
loopback 图片每轮唯一 URL；测试替换、取消迟到图片、containment、弱引用释放
和退出后重建，包含非空像素断言。`/tmp/atv-loading-fixture-compile.log` 退出 0，
fixture 链接和两项测试源码类型检查通过；尚未安装／运行，不能计实际验收。
该 fixture 不覆盖 VideoPlayer 请求代次／插件安装／旧 playerDidStart 回调竞争。

实际入口边界复核（2026-10-05）：
活动列表／卡片已由 SwiftUI 承担；UIKit 控制器保留导航、containment 和 AVKit
入口，不因存在控制器就判断展示未迁移。应用系统 alert 明确保留 SDK 原生
确认与错误呈现：MenusViewController 账号退出（preferredAction 为取消）、
ToViewViewController 长按删除确认、VideoPlayerViewController 沉浸播放失败
重试／下一条／关闭，以及列表／详情／播放失败和设置同步结果通知。
这些原生标准弹窗不是自绘页面，不新增等价自定义宿主；取消与返回仍属于验收。
系统搜索输入、简介 UITextView 选择、评论 UILabel 附件、UIImageView 图片缓存
桥接、弹幕／遮罩绘制和 AVKit 线路菜单保持必要原生边界。
源码路径审计没有发现新的活动 UIKit 自绘列表；不替代运行时验收。

当前统一回归（2026-10-05，进行中）：
评论／播放停留测试 PID63431，return 阶段邻近采样 RSS 702720 KiB
（约 686 MB）、CPU 26.2%；这是单点模拟器样本，不证明泄漏或性能改善，
完整退出趋势仍需比较。
`/tmp/atv-current-unified-checks.log` 全部 `scripts/check-*.rb` 退出 0，
包括新增 Feed 方向源和 UP 请求检查。各脚本的 host／compile-only 限制保留。
最新干净 Debug 产物完整 NativeUI 入口已启动，日志
`/tmp/atv-current-unified-native-ui.log`；尚不宣称完整套件通过。
快速切集实际请求竞争、Loading 可见期间退出的专项仍待补充，最终 IPA 未更新。

UP 排序／分页实际通过（2026-10-05）：
`/tmp/atv-upspace-sort-return-ui.log` 退出 0；通过正常方向键到达右侧 header，
关注／黑名单仅聚焦不点击；最新和播放量两种模式均 20→39 条分页，详情返回
保持 feed.item.16 身份及焦点；最后恢复最新排序，关系按钮标签保持不变。
测试原先的左列 Up 和 Menu 返回顶部假设均已替换为真实遥控器可达路径。
该结果证明显示模式切换、分页及返回，不单独证明网络请求参数／竞争时序；
请求参数与取消迟到提交另由 `scripts/check-upspace-request.rb` 提取生产方法
的 host 检查支持。生产代码未因测试导航路径做额外修改。

UP 空间补充验收（2026-10-05，仍进行中）：
`/tmp/atv-upspace-focus-diagnostic-ui.log` 的实际 AX 坐标显示 header 操作
位于右侧（x=1505–1830），第一张卡片在左侧；测试纵向优先的路径无法到达。
`/tmp/atv-upspace-aligned-focus-ui.log` 已证明从首行右列 Up 可以聚焦关注，
Right 可以聚焦黑名单，未执行任何关系 POST；20→39 条分页和详情返回
feed.item.16 身份／焦点通过。随后测试错误使用 Menu 退出 UP 页面，排序
未验收通过。已改为方向键返回首行，生产代码未因这一测试路径问题修改。
热门列表 `/tmp/atv-hot-upspace-supplemental-ui.log` 对应测试通过，40→80 条。

Debug 菜单回返验收（2026-10-05）：
诊断快照 `/tmp/atv-debug-menu-diagnostic-ui.log` 明确显示第一次 Debug
操作后 AVKit 已聚焦“播放设置”；测试多余 Down 移入另一层面板，几何导航
无法返回。去除该多余按键，不改生产；开启展示／非交互／尺寸／关闭移除
断言保留。`/tmp/atv-debug-menu-return-ui.log` 退出 0，完整 Debug 开关通过。
`scripts/check-feed-direction.rb` 新增提取生产 rank/index/方向闭包执行，
Swift 6 host 验证 2–5 列、非整行 split、新旧分区左右上下、header/banner，
源 rank2 在全局焦点已为 rank1 时仍不退出。该检查不证明 SDK 快速／长按。

卡片事件源边界验收（2026-10-05）：
移除无效原生出界候选，将方向处理绑定到各卡片的不可变 item/rank，
按分区内 localIndex 判断首列，顶部仅首个网格第一行且无 header/banner 返回。
`/tmp/atv-feed-source-boundary-build.log` 构建成功；
`/tmp/atv-feed-source-boundary-ui.log` 退出 0、五项全部通过：分类 23.846 秒、
收藏 18.298 秒、网页首列 10.588 秒、网格分页／顶部 19.414 秒、历史首列
19.713 秒。`/tmp/atv-feed-source-runtime.log` 确认内部 Left 由 rank=2
处理、下一次首列 Left 由 rank=1 处理，不读取同次按键更新的全局焦点。
临时日志已移除，Debug 第二次设置焦点与最终干净产物统一回归仍待处理。

原生桥接公开上下文证据（2026-10-05）：
`/tmp/atv-feed-native-movement-ui.log` 退出 65：仅分类通过；首列退出、
收藏和顶部返回失败。`/tmp/atv-feed-context-runtime.log` 显示内部卡片移动
previousView／nextView 为同一公开容器，实际 focus items 不同；首列再 Left
根本没有 shouldUpdateFocus 上下文。因此仅依赖原生跨宿主候选的设计不可用，
尚未修复。诊断只读，无私有类型判断。下一步审查将方向处理绑定到事件源
卡片，而不是读取按键中变化的全局 FocusState，避免添加时间阈值或重复缓存。

原生出界候选组合结果（2026-10-05）：
`/tmp/atv-feed-native-boundary-ui.log` 退出 65：分类抽屉通过，但网格首列
退出、历史首列退出及收藏返回未通过；Debug 已进入播放且叠层初次展示，
第二次“播放设置”焦点失败，仍不计 Debug 完整通过。
仅改原生 context 不足以完成跨宿主移动。进一步移除网格全方向
onMoveCommand（不保留空的 Left 分支），交还原生焦点系统，仍保留原生
出界分流至分类／根菜单。新 build `/tmp/atv-feed-native-movement-build.log`
成功，五项边界／分页组合日志 `/tmp/atv-feed-native-movement-ui.log` 运行中。

网格左移顺序依赖修复（2026-10-05）：
`/tmp/atv-debug-feed-runtime.log` PID56151 实测 oldRank=2→newRank=1
发生在同次 onMove Left 之前，随后错误 onLeftEdge 展开侧栏；根因已证实。
移除 SwiftUI 当前 rank 的 Left 判边界，改 FeedCollectionViewController 的
公开 shouldUpdateFocus，仅 previous 在 Feed 内且 next 在外部的 Left 分流到
原分类回调或根侧栏；保留 Banner 回调、顶部导航和焦点内部自然移动。
临时 ATV_FEED_DIAG 已移除，`/tmp/atv-feed-native-boundary-build.log` 构建成功。
五项组合验收 `/tmp/atv-feed-native-boundary-ui.log` 正在运行，分类抽屉已通过；
Debug 已进入播放器，正在另一个 AVKit 设置焦点路径，不把部分推进记作全通过。

网格首列最小诊断（2026-10-05）：
统一套件因公共长视频入口重复受阻而主动终止，保留日志、退出 130，不计通过。
新增实际遥控器首列回归：网页推荐 `/tmp/atv-feed-left-diagnostic-ui.log`
及历史 `/tmp/atv-history-left-diagnostic-ui.log` 均退出 0；第二张向左到第一张、
再向左展开侧栏通过。`/tmp/atv-feed-left-runtime.log` 表明网页路径 onMove
读取 rank=2 后才变 rank=1，未触发边界；第二次 Left rank=1 才调用 onLeftEdge。
因此“移动后状态误判”为未证实候选，未猜测修改生产行为。
当前以 `/tmp/atv-debug-feed-diagnostic-ui.log` 复跑确切失败入口，产物含
临时只读 ATV_FEED_DIAG，仍须移除日志后统一验收。

统一回归新增失败（2026-10-05）：
`/tmp/atv-clean-unified-native-ui.log` 的 testDebugOverlayToggle 失败
（113.391 秒），原因是历史列表未能聚焦指定长视频，并未到达 Debug 展示。
日志显示顶部向下先到 feed.item.2，向左跳到侧栏而非目标 feed.item.1；
正在审查网格与侧栏焦点边界，不把播放器未进入视为叠层通过或叠层故障。
其余整套测试仍运行中，保持失败记录，最终同产物验收尚未达成。

补充请求契约证据（2026-10-05）：
新增 `scripts/check-upspace-request.rb` 提取并执行真实 request 方法与状态默认值，
Swift 6 host fixture 验证首页清游标、pubdate／click、分页 lastAid 更新、
blocked 不请求视频、取消后的迟到响应不提交游标。服务边界为 stub；不代表
真实网络、排序 reload 或重叠请求已经通过。完整 NativeUI 仍运行中，
其中 testCommentMemoryNavigation 已通过（450.768 秒），不是全套完成。

直播／UP 空间边界审查（2026-10-05）：
实际直播入口 LiveViewController → LivePlayerViewController → LivePlayerViewModel。
Debug 已为 SwiftUI；弹幕／遮罩保留绘制边界，画面线路由 LineCandidatesPlugin
原生 UIMenu/UIAction 提供，标题／简介由 BVideoInfoPlugin 写 AVKit metadata。
未发现该实际路径遗漏的普通自绘 UIKit 覆盖页；这仅是源码边界审查，仍须
验收直播 Debug 展示／移除、线路取消、元数据可达及退出卡片身份。
UP 空间排序仅修改本地状态和读取接口，可无账号写入补测；关注／屏蔽
点击立即 POST 修改真实关系，不存在可安全取消的确认页，未擅自执行。
真实关系变更验收需授权隔离账号并确认恢复；按钮焦点不能替代此证据。

干净产物统一验收启动（2026-10-05）：
生产 ATV_TAB_DIAG 已全部移除，导航 cache 行为不变；
`/tmp/atv-clean-final-build.log` Debug 模拟器构建成功。
完整 runner 使用同产物和独立设备 19B2319A-041B-42CB-BC02-188568214EF6，
含登录、marquee、真实评论夹具，日志 `/tmp/atv-clean-unified-native-ui.log`；
当前仍在运行，尚不计整套通过。全脚本首轮有六项受模块缓存／宏进程
沙盒权限限制失败，单独授权复验日志 `/tmp/atv-clean-permission-checks.log`，
复验已退出 0、六项全部通过，结合首轮 `/tmp/atv-clean-final-checks.log`
其余通过项完成脚本门禁；未删除或跳过失败项。完整 UI 仍未结束。

Tab 选择失败根因与复验（2026-10-05）：
`/tmp/atv-tab-selection-runtime.log` 记录原生 Right 后绑定值和原生选中值
均正确变为 1，测试 helper 在焦点动画尚未稳定时又发 Left，导致选回 0。
未修改选择业务，也未放宽断言；helper 每次按键后条件等待目标实际焦点
最多 1 秒再决定下一方向。`/tmp/atv-tab-focus-arrival-ui.log` 退出 0，两项
通过：历史／稍后再看 24.651 秒、移动推荐 14.966 秒；移动推荐分页 15→34，
详情返回身份／焦点、选中状态及稍后再看返回顶部后 Left 切历史全部通过。
本次产物含只读诊断日志，正在移除后进行同产物统一复验，尚非最终完成。

最新导航验收结果（2026-10-05）：
`/tmp/atv-final-tab-hover-cache-ui.log` 已结束，退出 65；四项中侧边栏与
已订阅二级 Tab 通过，移动端推荐和历史／稍后再看失败，合计五个断言失败。
失败涉及选中状态及返回顶部焦点，不能把分页有数据或打开详情视为正确
Tab 已选中。继续查明 SDK Picker 与焦点回调交互，最终统一回归和最新 IPA
仍未完成。统一验收入口现补充评论 fixture 安装，从待测 App 同级构建目录
读取真实 Kingfisher 产物；Ruby 语法检查通过，整套运行待导航修复后进行。

生产评论受控视觉验收（2026-10-05）：
`/tmp/atv-production-comment-fixture-ui.log` 退出 0，长文／首尾表情到达
及复用／迟到响应隔离两项通过（5.119／12.735 秒）。fixture 编入真实
CommentCard、CommentRichText、生产附件方法、模型及真正 Kingfisher，
loopback 动态端口图片响应受控，无渲染 stub、无固定投屏端口。
局部像素确认首尾表情与最后文本行显示；同 UILabel 复用到短文后旧红色
表情未污染绿色新表情，切回长文恢复布局。保留 compact 单行／80pt 与
附件预留尺寸稳定断言。构建产物 `/tmp/atv-tab-hover-cache-build.log` 成功，
Tab 实际焦点缓存修复的四项导航验收在 `/tmp/atv-final-tab-hover-cache-ui.log`
已结束，结果见上方最新导航记录，尚不计通过。

原生按键探针结果（2026-10-05）：
`/tmp/atv-native-segment-press-ui.log` 退出 65，否定两个候选假设。
Second→First 的 Left 在 UISegmentedControl.pressesBegan 调用前已经把
公开焦点移到 First；首段边界与内部移动均向父 responder 转发 began／ended，
故 parent-only 和 before-super 均不能区分边界。探针没有修复产品，也不能
作为通过项。后续保留 SDK Picker，比较上次真实悬浮焦点与本次真实焦点，
进入／退出需同步；未采用 selected 替代 hover。
UIFocusSystem 新增调用已改用公开非废弃 focusSystem(for:)。

内部左移事件证据与后续验收（2026-10-05）：
`/tmp/atv-tab-context-diagnostic-ui.log` 仍复现稍后再看向左误出；独立
simulator unified log `/tmp/atv-tab-context-runtime.log` 没有控制器 Left
context，因此不能仅去除 previous/next 不同对象条件后宣称有效。
继续准备原生 UISegmentedControl pressesBegan／Ended 独立探针，记录
按键前后公开子视图焦点及 responder 转发，不使用私有 KVC、selected 替代
hover 或自定义按钮替换 SDK 外观。生产临时 context 日志待最终修复时移除。
评论长文／表情准备真实生产渲染、真实 Kingfisher 及受控 loopback 图片
fixture，尚未编译或实际验收，不计作已完成。

真实 Reduce Motion 验收（2026-10-05）：
`/tmp/atv-final-reduced-motion-ui.log` 退出 0，testFocusedMarqueeReducedMotionIsStationary
通过（30.659 秒）。仅在独立模拟器原生系统设置开启减弱动态效果，核对
生产组件真实环境 on 并用局部像素验证静止，最后恢复原值关闭；日志明确
`REDUCE MOTION RESTORE CHECK: expected=关闭, actual=关闭`，视频预览值亦未变。
未使用只读 EnvironmentValues 注入或私有 defaults。
Tab 内部左移 context 诊断在 `/tmp/atv-tab-context-diagnostic-ui.log` 运行，
不将此视觉通过扩大为导航问题已完成。

公开焦点候选实际结果（2026-10-05）：
`/tmp/atv-final-tab-public-focus-ui.log` 侧栏布局／焦点及订阅子 Tab 两项通过，
但稍后再看向左回历史仍失败：SDK 内部移动至首段后又执行侧栏退出。
组合退出 65，不算修复完成。正在核对真实焦点更新上下文，不能简单移除
测试或用 click 替代遥控器 Left。
`/tmp/atv-final-reduced-motion-ui.log` 真实系统开关／生产组件静止／恢复原值
验收正在执行，尚未计通过。

公开子视图焦点修复候选（2026-10-05）：实际诊断
`/tmp/atv-tab-focus-state-runtime.log` 确认首段 UIView.isFocused 为 true，
其他段 false，虽然 UIFocusSystem.focusedItem 为整个控件。现递归读取
公开 isFocused 与首段标题，不用私有类型、selected 或高亮几何；移除
临时日志。专用生产方法 fixture 通过，
`/tmp/atv-final-tab-public-focus-build.log` 构建成功；已安装独立模拟器，
`/tmp/atv-final-tab-public-focus-ui.log` 三项真实遥控器测试运行中，尚待结果。
系统设置只读路径亦通过：无障碍→动态效果→减弱动态效果，原值关闭，
实际开启／恢复的受控验收准备中，不能由只读导航判作 Reduce Motion 通过。

顶部焦点运行诊断（2026-10-05）：第二版几何判断仍未通过。
`/tmp/atv-final-tab-hover-ui.log` 顶部左边界无法打开侧栏；诊断构建及
`/tmp/atv-tab-focus-settings-diagnostic-ui.log` 复现。独立模拟器 unified log
确认 `UIFocusSystem.focusedItem` 为整个 UISegmentedControl，非内部 segment，
因此之前子 segment fixture 不能证明实际边界判断成立。公开 SDK 没有
focusedSegmentIndex；不能用 selectedSegmentIndex 冒充 hover，也不采用
私有 KVC。现继续验证真正原生控件的 responder 未处理事件边界，未宣称修复。
系统设置只读探索通过，确认独立模拟器 com.apple.TVSettings 可用；未切设置。

marquee 实际运动复验（2026-10-05）：
`/tmp/atv-final-marquee-crop-ui.log` 退出 0，局部真实文字像素比较验证长文
移动、失焦复位及持续静止、短文获焦静止。修正 UIImage 点与 CGImage 像素
换算及固定 900×60pt 视口，未降低空白／运动阈值。实际 Reduce Motion
关闭；开启条件的测试尚未运行，不能由类型检查或此项代替。
第二版 Tab 修复使用公开当前焦点及实际首段标签几何，并抑制同轮 SDK
内部左移的重复回调；源码 fixture 通过，构建与实际遥控器验收待完成。

顶部／视觉组合实际失败（2026-10-05）：
`/tmp/atv-final-tab-marquee-ui.log` 退出 65，不能将源码 fixture 通过当作原生
导航通过。移除 SwiftUI Left 回调后最左边界不展开侧栏，历史／侧栏／订阅
入口均失败，仍需同时处理 SDK 内部左移与边界退出。
marquee 局部裁剪空白及尺寸变化断言失败；已导出附件并查看完整录像帧，
长短文字实际可见，需核对 UIImage 点尺寸和 CGImage 像素尺寸坐标换算。
未移除空白拒绝断言。此前 IPA 对应此失败版本，不能作为最终验收交付版本；
生产焦点修复完成后需重新构建并验证包哈希。

评论停留运行证据（2026-10-05）：
`/tmp/atv-final-comment-memory-ui.log` testCommentMemoryNavigation 退出 0，
约 441 秒，播放／评论／评论详情／返回／历史页退出闲置均完成。
隔离 PID 23043 的 `/tmp/atv-final-comment-memory-resources.csv` 采样结束，
播放约 605→534 MB，评论约 509→514 MB，详情约 477→277 MB，
返回阶段约 313→268 MB，历史页最后约 303 MB。此为短期阶段趋势，
不证明附件无泄漏；构建同机并发，CPU 不作为性能基准。
修复版已安装独立模拟器，顶部左移／订阅子 Tab／marquee 局部图像验收
在 `/tmp/atv-final-tab-marquee-ui.log` 运行，尚不计通过。

Release 包证据（2026-10-05）：`fastlane build_unsign_ipa` 成功，
`build/ipa/BilibiliAtv.ipa` 压缩完整性通过；实际 Payload Info.plist 为
com.popsand.Bili、1.0(1)、AppleTVOS、MinimumOSVersion 18.6，主程序为
arm64，codesign 确认未签名。SHA-256：
`b3a9833fbe3ac415bde9d218c79dc4f2b6be5dba5543548a3040aa854a93fbce`。
构建日志 `/tmp/atv-final-release-ipa.log`；包已生成不代表剩余 UI 验收完成。
`/tmp/atv-final-tab-boundary-checks.log` 全检查退出 0，尚待原生 Tab 左移复验。

顶部 Tab 左移修正（2026-10-05）：移除 SegmentTabsView 无条件 Left 转发，
由 SDK Picker 处理内部导航，SegmentViewController 的公开焦点上下文仅在
实际下一焦点越出顶部控件时退出侧栏；不使用 selected 判断悬浮焦点。
`check-navigation-focus.rb` 生产方法 fixture 与源码检查通过，
`/tmp/atv-final-tab-boundary-build.log` 模拟器构建成功，实际左移复验尚待进行。
此前安装版本的评论三阶段停留测试正在独立模拟器运行，日志为
`/tmp/atv-final-comment-memory-ui.log`，PID 23043 的隔离采样写入
`/tmp/atv-final-comment-memory-resources.csv`；进行中不能计作通过。

调用方最终回归（2026-10-05）：
`/tmp/atv-final-feed-callers-ui.log` 移动端推荐实际从 15 条加载至 26 条，
打开详情及返回原卡片通过；热门／每周必看入口与详情返回通过。
稍后再看已有真实列表，进入详情及恢复原卡片未报错，但最后切回历史记录
失败：方向导航在稍后再看 Tab 与侧栏间循环。该组合退出 65，不算全部通过；
需区分原生分段控件焦点路由和测试导航方法，并复验历史子 Tab 切换。

最新三轮生命周期证据（2026-10-05）：
`/tmp/atv-final-lifecycle-local-ui.log` testRepeatedPlaybackLifecycle 通过，
363 秒、0 失败；三次真实续播起点 206／300／394 秒，均播放推进、返回浏览页、
闲置并正常终止。隔离 RSS 采样第一轮播放约 668 MB、退出约 461 MB；第二轮
播放约 566 MB、退出约 446 MB；第三轮约 558 MB、退出约 448 MB。
本次退出基线未见累计上升，不证明长播无泄漏；CPU 仅为同机采样趋势。
`/tmp/atv-final-owner-regression-checks.log` 全检查通过，
`/tmp/atv-final-network-package-tests.log` 网络包 2 项通过（macOS host）。
实际切季附件 60CA8F2B-15A1-413D-8516-FF76D4DB1B9F.png 已查看，确认
磨砂封面背景、中央 spinner 与原生信息面板可见；不只是静态源码契约。

资源回归中间证据（2026-10-05）：隔离测试第一轮达到 idle1，
`/tmp/atv-final-lifecycle-isolated-resources.csv` RSS 从播放约 668 MB 降至
退出后约 461 MB，CPU 后续采样约 1%。这是第一轮趋势，不证明无泄漏或
三轮无累计增长；测试与 180 秒采样仍在运行。其他长播／评论观察也已移除
固定端口 seek 调用，避免可能控制原模拟器；使用实际续播时间与剩余长度。

生命周期测试隔离修正（2026-10-05）：
`/tmp/atv-final-playback-lifecycle-ui.log` 评论播放导航通过，重复播放在固定投屏
端口 seek 后“必须回到 15 秒内”的断言失败，测试主动终止 App。采样仅一个
674.61 MB RSS 点，无法推导增长／稳定／泄漏。固定 9958 端口不能证明对应
独立模拟器，不再用于此项验收；三轮生命周期改为从真实历史续播时间验证
45 秒播放推进至少 40 秒、退出与闲置前台状态，保留原历史数据和恢复行为。
新运行日志 `/tmp/atv-final-lifecycle-local-ui.log`，尚待结果，不视为生产修复。

统一生命周期回归启动（2026-10-05）：最新 Loading owner 修复产物的
`/tmp/atv-final-playback-lifecycle-ui.log` 播放评论导航已通过，三次普通视频播放／
退出测试仍执行中；资源采样仅针对独立模拟器 PID 19375，结果写入
`/tmp/atv-final-lifecycle-resources.csv`。前一评论导航进程在测试正常终止后才
尝试采样，采样明确失败且不算性能证据。RSS／CPU 趋势不替代分配栈或泄漏证明。

切季／收藏最终复验（2026-10-05）：
`/tmp/atv-season-owner-favorites-ui.log` 最终退出 0，三项通过、0 失败。
修正 Loading containment 后实际从第三季切第一季并播放、重开选集验证第一季
选中及再次选集播放通过；两处收藏取消测试亦通过。仍需统一性能／生命周期、
全调用方回归及最终 Release IPA，不据此宣布整体目标完成。

收藏取消专项（2026-10-05）：`/tmp/atv-season-owner-favorites-ui.log` 已确认
testDetailSynopsisNavigation 与 testPlayerActionCardFocus 通过，覆盖未收藏
视频的选择器打开／取消／返回焦点；播放页连续取消两次，未执行写入。
该组合的切季项目仍在运行，不能将这两项通过扩大为整个组合通过。

切季崩溃根因（2026-10-05）：最新组合测试评论与关注两项通过，切季失败。
DiagnosticReports/BilibiliLive-2026-10-05-031346.ips 的主线程异常指向
PlayerLoadingHost.init 的 overlay.addSubview，UIKit 控制器／视图层级不一致；
Loading 的父控制器原为外层 VideoPlayerViewController，视图却在 AVKit overlay。
现通过公开 responder 链解析覆盖层控制器并使用匹配 containment，构建／复验
待完成。切季会替换 AVKit 插件面板，测试需重新打开新面板验证选中季，不要求
旧面板跨替换持续存在。该崩溃不能归为单纯测试失配或称切季验收通过。

评论／长标题／加载交接整合批次（2026-10-05）：
`/tmp/atv-comment-marquee-handoff-build.log` 构建成功，
`/tmp/atv-comment-marquee-handoff-checks.log` 全部检查通过。
新版已安装独立模拟器，评论详情、关注 UP 与切季播放的组合验收在
`/tmp/atv-comment-marquee-handoff-native-ui.log` 执行中，未预先标记通过。
详情及播放收藏选择取消测试另已补充，条件为未收藏，不执行真实收藏写入。

评论外围实施更新（2026-10-05）：头像、作者、时间、统计、玻璃背景及布局已
改为 SwiftUI，CommentRichText 仅保留 UILabel／附件正文渲染；全文采用实际
富文本 sizeThatFits，不再按原始 message 猜高度。内容替换／拆除显式取消
Kingfisher NSTextAttachment 下载，避免只清空文本后请求仍保留旧 label。
专用复用与编译检查通过，实际评论视觉／长文／表情验收待整合构建后执行。
最后边界审查发现 FocusedMarquee 普通文字仍桥接 UIKit，现独立迁移中；不能
将普通长标题滚动直接归入必要原生边界，仍需保留聚焦后的完整阅读行为。

速度提示实际验收（2026-10-05）：
`/tmp/atv-speed-notification-relaunch-ui.log` 通过 1 项、0 失败；设置 1.5X 后
重新启动、进入普通播放，确认提示文案、非焦点及 4 秒后移除，最终恢复原速度。
首次测试在设置退出动画期间导航失败（atv-speed-notification-native-ui.log），
不代表速度提示失败；重验明确等待设置值并通过持久化路径进入播放。

设置真实输入验收（2026-10-05）：
`/tmp/atv-settings-input-edit-cancel-ui.log` 通过 1 项、0 失败：进入系统键盘、
编辑包含 cancel-check.invalid 的草稿，退出键盘后聚焦取消按钮并取消；
原服务器条目值不变、焦点恢复。此前仅按返回键的测试失败仍保留在
`/tmp/atv-settings-input-edit-ui.log`，不把该失败记录视为通过。

整合运行验收更新（2026-10-05）：
`/tmp/atv-loading-background-native-ui.log` 两项通过，0 失败：Debug 实际启用／
禁用及非交互统计展示；网格分页、焦点和返回顶部 Tab。此后新增切集 Loading
交接状态检查，避免下一集插件安装前旧播放器的开始回调移除新封面；该新增
检查尚待下一批构建和快速切集验收。评论外围迁移正由独立子智能体实施。

当前整合批次（2026-10-05）：播放器 Loading、速度提示和共享 Feed 背景
已通过 `/tmp/atv-loading-speed-background-build.log` Debug 构建；完整回归
`/tmp/atv-loading-speed-background-checks.log` 通过。独立模拟器已安装此批次，
Debug 开关与网格分页／焦点验收正在运行，尚不视为运行验收完成。
上一安装版本的 `/tmp/atv-history-debug-native-controls-ui.log` 历史续播通过，
实际时间为 03:11 → 03:23；同批 Debug 测试失败来自系统菜单名称附带图标描述，
已按实际菜单 Cell 名称修正测试查询，等待复验。原模拟器与真机未更新。

顶部 Tab 展示批次（2026-10-05）：SegmentTabsView 使用 SDK 原生 segmented
Picker，不自绘外观；SegmentTabsState 管理选中状态。主 Tab 保留 64pt／24pt
bold，订阅子分类保留 50pt 宿主、20pt bold 和 y112。内容控制器 containment
及焦点引导仍需容器审查；不能视为整个分段容器迁移完成。
`/tmp/atv-segment-picker-build.log` 构建成功；`/tmp/atv-segment-picker-ui.log`
影视筛选与推荐分页／回顶 Tab 两项通过，0 失败。
订阅二级 Tab 专项（2026-10-05）：
`/tmp/atv-subscribed-tabs-ui-diagnostic.log` 与
`/tmp/atv-subscribed-tabs-ui-settled.log` 均复现向下进入“全部”后，向右仍
停留“全部”的断言失败；增加 0.6 秒动画等待不能消除。焦点引擎日志证实
系统以整个 UISegmentedControl 为焦点目标，内部候选项在确认前不通过
子按钮 hasFocus 暴露。改为验证右移并确认后的实际选中状态、二级位置、
“全部”取消选中及返回主 Tab 后，`/tmp/atv-subscribed-tabs-confirmed-ui.log`
通过 1 项，0 失败。没有修改生产焦点行为，临时日志已移除。
未更新真机或生成 IPA。

更新：2026-10-05。仅实现且验证的项目标记完成；待迁移不是“不可迁移”。

导航批次仍在进行：主侧边栏及账号展示已改为 MainSidebarView，保留 UIKit
导航、登录状态和退出确认。旧个人页、旧 Tab 导航及无入口的账号切换／Tab
定制实现已删除；共享 CellModel 和刷新协议保留为独立源码。
`/tmp/atv-sidebar-navigation-final-checks.log` 的 48 项回归通过，相关 Debug
构建成功。加强焦点验收后发现收藏异步加载与影视初始二级焦点问题，不能据此
宣称导航批次完成。影视显示完成后的显式焦点修复经
`/tmp/atv-appearance-focus-ui.log` 验证，初始主 Tab、详情及播放切季专项
1 项通过，0 失败；收藏修复仍待验收。未更新真机，也未生成本批 IPA。
`check-feed-flow-contract.rb` 新增 31 项沉浸推荐静态契约基线并通过，
不代表沉浸页面已迁移或实际播放／取消竞态已通过验收。

沉浸推荐实施批次（2026-10-05，未验收完成）：FeedFlowScreen 与
FeedFlowDisplayState 已接管列表、封面、渐变、元数据与加载展示，旧集合
列表／cell 已移除；原生预览播放器及请求、缓存、预加载协调仍留在控制器。
契约检查扩展为 46 项并通过；`/tmp/atv-immersive-integration-build.log`
构建成功。新增实际验收仍发现分类右移与沉浸 Tab 下移无法进入列表，
`/tmp/atv-programmatic-focus-ui.log` 两项失败；静态／构建通过不证明焦点可用。
请求取消传播已复用 RequestCancellation，新增生产 Swift 6 fixture 通过；
旧 JSON fixture 参数同步后亦通过。暂未完成最终统一回归或生成 IPA。

焦点交接补验：`/tmp/atv-container-focus-destination-final-build.log` 构建成功；
`/tmp/atv-container-focus-destination-ui.log` 收藏完整流程通过（异步分类加载、
右移进入视频、详情打开／返回、左移回分类）。沉浸推荐通过初始主 Tab 不抢焦点、
下移与连续浏览超过 12 条、原生播放信息面板进入；退出面板后回列表断言仍失败。
正在按实际 AVKit 返回层级复验，不能标记沉浸批次完成。

沉浸返回专项复验：`/tmp/atv-immersive-player-return-ui.log` 1 项通过，0 失败。
原生 AVKit 信息面板需要逐层退出；测试限制最多四次返回，实际确认进入播放、
回到列表及原内容身份的焦点恢复，而非固定假定两层。
`/tmp/atv-navigation-immersive-final-checks.log` 当前完整脚本批次全部通过；
组合原生验收仍在运行。最低版本运行验收、全调用方回归、性能及最终 IPA 仍未完成。

导航／沉浸组合验收完成：`/tmp/atv-navigation-immersive-final-ui.log`
6 项通过，0 失败，覆盖排行榜分类、收藏异步分类／详情返回、沉浸分页／播放
返回身份、影视初始主 Tab 与两处切季、主侧栏边界／返回及订阅二级 Tab。
这是当前批次证据，不替代历史恢复、全调用方和最低系统运行验收。

剩余覆盖层审查：BVideoInfoPlugin 的元数据／章节属于 AVKit API 原生边界；
同文件 VideoOnlineCountPlugin 的 UILabel 展示不属于该边界，可迁移为
非交互 SwiftUI 文本宿主。轮询任务、30 秒间隔、清理与弱持有必须保持，
下一批需同步 check-native-chapters.rb 的生产生命周期 fixture 和播放覆盖层验收。

在线人数展示实施：OnlineCountView／OnlineCountState 已替换 UILabel；
保留 20pt 字号、左／下 20pt 边距及 30 秒轮询，宿主不接收交互并在清理时
移除 containment。`/tmp/atv-online-overlay-build.log` 构建成功；生产章节和
在线人数生命周期 fixture 在独立模拟器执行通过，验证单次启动、取消与释放。
首次实际覆盖层／播放测试在历史样本缺失后的搜索入口失败，尚未验证覆盖层画面；
已修正测试的菜单返回路径，正在复验，不能标记该批次验收完成。

在线人数最终验收（2026-10-05）：`/tmp/atv-sidebar-reopen-build.log`
构建成功；修正侧栏重新展开时等待 SwiftUI 布局后再申请根焦点。
`/tmp/atv-online-overlay-populated-ui.log` 两项通过，0 失败，覆盖真实人数
文案、20pt 左下边距、非焦点显示及实际播放／评论进入返回。截图已导出到
`/tmp/atv-online-overlay-passed-attachments` 并人工核对；人数为“3 人同时在看”。
此前空文案失败由测试在响应返回前断言造成，现明确等待人数文案后再检查。
生产轮询／清理 fixture 已在独立模拟器通过；不代表长期内存曲线或真机验收。

`/tmp/atv-online-overlay-final-checks.log` 全部 51 项脚本回归通过，退出码 0。
后续 `/tmp/atv-history-settings-current-ui.log` 设置导航通过，但历史续播未通过：
进入历史后焦点停在左侧引导轨，尚未进入时间恢复断言。正在修复侧栏到分段页的
显式焦点交接；此失败不能证明历史进度正确或错误。共享网格新增非 Banner 顶部
至少 120pt、底部至少 60pt 的内容留白，首行与顶部 Tab 距离增加原生断言，
尚待新产物验收。设置选择／输入 SwiftUI 批次正在实施，未生成最终 IPA。

设置／网格实施证据：`/tmp/atv-settings-grid-build.log` Debug 构建成功，仅有
AppIntents 元数据跳过提示；`/tmp/atv-settings-grid-final-checks.log` 全部 52 项
脚本回归通过。设置选择与输入页采用 UIHostingController，当前项默认焦点、
确认／取消回到原条目；服务器值改为动态读取，取消草稿不写回。生产展示编译与
状态 fixture 不替代系统键盘运行验收。`/tmp/atv-settings-grid-current-ui.log`
推荐边界／分页／详情返回／回顶 Tab 已通过（24 到 96 条）；其余测试仍在运行。

该组合验收最终退出码 65：历史仍停在引导轨，后续两项设置入口亦失败，
不能标记设置运行验收通过。顶部 Picker 焦点改为由 request 标识驱动的可取消
SwiftUI task，先解除旧焦点再重新申请，避免侧栏拥有焦点时已设 true 后无法
重应用；`check-swiftui-selection.rb` 编译通过，新产物尚待构建／复验。
下一批同时实施 Debug 非交互展示和详情／播放选择页；完整目标保持未完成。

选择／Debug 批次证据：`/tmp/atv-selection-debug-focus-build.log` 构建成功，
`/tmp/atv-selection-debug-focus-checks.log` 54 项脚本全部通过；
`/tmp/atv-selection-debug-focus-ui.log` 简介／投币选择取消及返回焦点通过，
其他四项未通过。历史测试首次抽到短视频，65 秒后已结束，无法读取播放时间；
现改用已有长视频样本。设置与 Debug 测试在侧栏入口失败，不能视为展示验收。
`/tmp/atv-selection-bilinetwork-tests.log` 本地网络包 2 项测试通过，0 失败。
启动焦点专项确认网页 Tab 已持有焦点，但左移未打开侧栏。移除左侧自回流
UIFocusGuide 后 `/tmp/atv-tab-left-guide-ui.log` 仍失败；现新增 Picker 的边缘
左移回调，`/tmp/atv-tab-move-command-build.log` 构建成功，正在专项复验。

`/tmp/atv-tab-move-command-ui.log` 确认左移侧栏／账号布局通过，但右返焦点
落在首张视频而非 Tab，专项仍退出 65。现以公开 UIFocusSystem 请求 SDK
UISegmentedControl 本体；保留原生 Picker 外观及找不到控制器时的宿主回退，
新产物仍需复验。该阶段不将入口失败标记为展示或历史恢复已通过。

焦点／设置专项复验：`/tmp/atv-native-picker-focus-build.log` 构建成功；
`/tmp/atv-native-picker-focus-ui.log` 三项通过，0 失败，验证真实原生 Picker
初始焦点、左移侧栏、账号边界、右返顶部 Tab、设置当前选项焦点及取消回原条目、
服务器输入取消不写回及返回焦点。保留前述失败作为定位证据，当前专项已修复。
长视频历史续播、Debug 实际开关和二级 Tab 正在后续批次复验。

`/tmp/atv-history-debug-tabs-ui.log` 二级 Tab 通过；历史备用搜索卡片并非 Feed
卡片，测试取不到标题。改用通用按钮后 `/tmp/atv-history-debug-fixtures-ui.log`
又发现搜索 AX label 包含统计与作者，不能直接与历史标题比较；现使用已有长视频
样本的准确标题。Debug 两次均在 AVKit 控制栏焦点路径失败，尚未确认实际叠层。
两项正以修正后的测试路径重验，不据此修改已验证的播放进度业务逻辑。
共享 Feed 背景已改为 SwiftUI regularMaterial 和缓存图片桥接，继续 640x360
下采样；速度提示与播放器 Loading 新批次实施中，尚未统一构建和运行验收。

| 区域／入口 | 当前责任与状态 | 下一步／原生边界 |
| --- | --- | --- |
| 登录展示 | 已迁移 SwiftUI，二维码请求仍由控制器管理 | 保留认证 API，不重写登录协议 |
| 设置主体、开关 | 已迁移 SwiftUI；选择取消、键盘实际编辑取消与返回焦点验收通过 | 保留系统键盘和无写入取消契约 |
| 影视筛选、两处季选择 | 已迁移 SwiftUI | 继续验证焦点与选中状态 |
| Banner | 已使用 SwiftUI；当前实际调用方未启用 | 图片缓存与视频入口保持共享，不新增入口 |
| 播放互动卡片 | 完整 SwiftUI 列表与可观察状态已迁移，编译／渲染检查及遥控器焦点／返回验收通过 | UIViewController 仅保留 AVKit info 面板入口 |
| 播放评论列表 | SwiftUI 负责滚动／按钮及卡片外围，正文仅 UILabel 附件桥接；播放评论导航及三阶段停留、受控长文表情到达与复用隔离通过 | 短期 RSS 采样不证明无泄漏 |
| 评论详情 | SwiftUI 布局／分页已迁移，状态检查与进入／返回验收通过 | 保留表情富文本卡片渲染桥接，已移除嵌套集合布局 |
| 简介全文阅读／评论完整正文 | 简介阅读 SwiftUI 布局与进入、滚动、返回焦点验收通过；评论全文直接在 ReplyDetailScreen 的 FullReplyRow 展示，详情进入／返回和受控长文表情渲染已有专项证据，无独立评论阅读入口 | UITextView 仅用于简介可选择阅读；评论保留 UILabel 附件桥接，完整套件仍复验详情路径 |
| 播放相关视频／博主视频 | 完整 SwiftUI 列表已迁移，横向焦点与返回验收通过 | UIViewController 仅保留 AVKit info 面板入口 |
| 共享 Feed 列表 | 已改为 SwiftUI LazyVGrid 与 FeedGridState；状态／分页检查、推荐／影视／关注入口模拟器验收通过，完整调用方回归仍在进行 | 推荐、热门、排行榜、收藏、历史等共用分页／焦点契约 |
| Feed 卡片、排名／元数据／角标 | SwiftUI FeedCardView 已接入共享网格；图片桥接尺寸修复，封面／头像不再越过布局边界 | 图片缓存／下采样与 UIImageView 原生焦点视差桥接；角标外观继续验收 |
| 推荐三个子页 | 移动／网页推荐已接入共享 SwiftUI Feed；沉浸展示、初始 Tab 焦点、连续浏览及实际播放返回身份验收通过 | 保留接口差异、500 条旧记录、分页与原生预览生命周期 |
| 关注 UP | SwiftUI 用户网格及 FocusedMarquee 已迁移；分页／重试／去重／取消检查与进入／焦点／UP 空间返回验收通过 | 生产 marquee 受控运动／失焦／短文／真实 Reduce Motion 视觉通过，真实调用方需最终统一复验 |
| 关注动态／UP 空间 | 共享列表与头部已改为 SwiftUI；两种排序分页及详情返回专项通过，关注／屏蔽按钮可聚焦且未点击 | 真实账号关系写入未验收，不为测试修改账号状态；请求协议不改变 |
| 影视网格／订阅／选集 | 已接入共享 SwiftUI Feed；筛选、订阅二级 Tab 和两处切季验收通过，完整调用方回归仍待补齐 | 保留筛选请求组合、季／集切换及焦点 |
| 收藏、历史、稍后再看 | 列表已接入共享 SwiftUI Feed；收藏导航、历史实际续播及稍后再看列表／详情返回／顶部左移已有通过证据；历史稳定 UI 身份修复后三周期严格源身份返回通过 | 保留数据；最新身份修复后的统一套件仍须复验 |
| 热门、每周必看、排行榜 | 已接入共享 SwiftUI Feed；热门／每周必看入口、卡片边界、详情跳转及返回专项通过，排行榜分类侧栏验收通过；热门追加分页在 current-unified 日志通过（39.220 秒） | 最新统一回归仍待执行；不能把共享实现视为全部调用方验收 |
| 搜索结果／历史 | SwiftUI 分组／卡片／焦点已迁移；搜索取消／过期隔离／重试检查、最终构建与原生进入返回验收通过 | UISearchController 保留系统输入与建议词 API，搜索历史行为不变 |
| 详情封面／简介／操作 | 根滚动／分组已迁移 DetailScreen，信息卡片为 SwiftUI VStack／玻璃背景；长标题、初始焦点、评论和合集返回验收通过 | 原图要求、初始焦点无自动滚动、返回与播放生命周期 |
| 详情相关推荐、合集、热门评论 | 列表、分组标题及外层 DetailScreen 滚动容器均已迁移 SwiftUI；焦点／跳转／滚动／返回验收通过 | 保留富文本／表情渲染桥接，分组与初始封面视口不能改变 |
| 详情／播放选集、范围选择 | 两处选集与详情范围选择已迁移共享 SwiftUI 横向列表，当前集定位、范围原始索引、焦点／直接播放验收通过 | 保留原始播放序列索引、大列表与回看状态，历史恢复仍需最终统一回归 |
| 侧边栏／账号／顶部 Tab | 展示已迁移 MainSidebarView 与原生 SwiftUI segmented Picker；current-unified 日志中侧栏、订阅子 Tab、移动推荐／稍后再看选择状态及返回顶部焦点均通过 | 固定 64pt、账号退出默认取消；保留 SDK 外观；后续历史身份修改后的统一套件仍须复验 |
| 分类侧栏、分段容器 | 展示已迁移 SwiftUI；排行榜、收藏完整流程及沉浸播放退出验收通过；UIKit 负责内容 containment | 保留分类自动切换设置、返回身份和原生顶部 Tab 外观；容器边界仍需审查 |
| 直播列表、覆盖 UI | 列表已接入共享 SwiftUI Feed；实际插件路径审查完成，Debug 已 SwiftUI，线路／metadata 属 AVKit API、弹幕／遮罩属绘制边界；最终统一日志中实际直播退出及 10 分钟播放通过（52.291／667.792 秒） | 保留原生线路与绘制边界；该通过不代替真机、内存趋势或完整套件终态 |
| 播放在线人数 | 已迁移非交互 SwiftUI 文本，真实人数、左下边距及播放导航验收通过 | 保留 30 秒轮询、取消和宿主释放契约 |
| 播放器封面 Loading | 已迁移 SwiftUI，整合构建和状态／清理检查通过；切集交接新增检查通过，快速切集视觉验收待补 | 保留原图身份交接、preview 排除和开播／退出清理 |
| 播放速度提示 | 已迁移 SwiftUI，整合构建、任务取消及非默认速度实际提示／移除验收通过 | AVKit 速度菜单保留原生，提示保持 2 秒等待／1 秒淡出 |
| 评论卡片外围 | 已迁移 SwiftUI，整合构建、完整检查及详情评论进入／返回和播放评论停留验收通过 | 保持单行截断、时间与焦点样式；受控长文／表情视觉及更长期趋势不由短期停留代替 |
| 共享 Feed 背景 | 已迁移 SwiftUI 材质与布局，构建与网格分页／焦点验收通过 | 缓存与 640×360 下采样桥接保留；详情原图不变 |
| 账号管理、旧个人页、旧 Tab 自定义 | 无活动入口的旧 UI／导航已审查删除；共享模型、刷新协议与账号存储保留，静态引用／Storyboard 检查及 Debug 构建通过 | 不增加新入口；登录、退出与持久化仍需统一回归 |
| 设置选择／服务器输入 | 已迁移 SwiftUI；选中值与取消返回、实际键盘编辑后取消均通过 | 保留系统 URL 键盘，不复制键盘；取消不得写入 |
| 播放器收藏夹选择 | 已接入共享 ActionSelectionScreen，编译／状态及实际连续两次取消返回验收通过 | 保留 presenter 路径和确认／取消时 inFlightKinds 清理 |
| 详情投币／收藏选择 | 已接入共享 ActionSelectionScreen，投币／收藏打开取消与返回焦点专项通过 | 保留今日投币异步信息、数量限制、视频身份隔离及取消不写入 |
| 画质／速度／弹幕／直播线路菜单 | 已审查，属于 AVKit transportBarCustomMenuItems 原生接口 | 保留 UIMenu／UIAction；片头片尾／SponsorBlock contextualActions 同属原生接口 |
| Debug 文本覆盖层 | 已迁移非交互 SwiftUI 多行文本，构建／计时器契约、实际显示与关闭验收通过 | 保留单次计时器、关闭即停及播放器退出释放 |
| AVPlayerViewController／AVKit info 接口 | 明确保留原生边界 | Apple 播放、字幕／章节、遥控器与信息面板 API |
| AVPlayer／DASH 加载／投屏接口 | 非展示业务，不属于 SwiftUI 改写 | 保持已验证生命周期与并发边界 |
| DanmakuKit／遮罩绘制 | 明确保留原生绘制边界 | 弹幕逐帧渲染与像素／路径输出不是 SwiftUI 列表 |

### 最终验收对照（2026-10-06）

上表实现与边界分类保留；其中“仍须统一复验”“待补”属于之前批次状态，
现由以下终态证据替代，不表示还有自动实施任务：

| 目标要求 | 最终证据与限制 |
| --- | --- |
| 实际可迁移 UI 与入口 | SceneDelegate/AppDelegate 的登录及 Menus 九个入口已审查；共享 Feed、详情、设置、选择、账号侧栏和覆盖展示使用 SwiftUI；无入口旧 UI 不新增入口 |
| 必要原生边界 | CommonPlayer 保留 AVPlayerViewController；导航 containment、系统搜索/键盘、富文本附件和弹幕/遮罩绘制桥接保留；不是遗漏迁移 |
| 分批回归及编译 | 各批次证据见下方；最终 66 项脚本全部通过，`/tmp/atv-final-refresh-script-checks.log`；BiliNetwork 两项 host 测试通过，`/tmp/atv-final-network-host-tests.log` |
| 导航、焦点、返回与分页 | 最终 UI 43 项主应用测试全部通过，包括推荐分页、关注、影视筛选、历史源身份、热门、分类侧栏、设置取消及季选择 |
| 播放生命周期及组件 | 同一完整套件包含扩展/重复播放、后台返回、历史续播、普通弹幕与直播长测；评论 2、跑马灯 3、Loading 2 项通过，旧图拒绝和宿主释放采用受控生产组件验收，不冒充全网络切集压力测试 |
| 原图与性能边界 | 详情背景保留原分辨率，Feed 缩略图下采样；阶段资源采样及分配栈证据保留，不据此声明无泄漏或普遍性能提升 |
| 完整终态 | `/tmp/atv-rewind-final-unified-ui.log`，50 项 0 失败、5850.803 秒、退出 0；结果包路径见文首 |
| Release 交付 | `/tmp/atv-final-focus-release-ipa.log` 构建通过；IPA ZIP 校验通过、arm64 AppleTVOS、最低部署 18.6，无签名，SHA256 见文首 |
| 保护与外部验收 | 保留工作区修改，未提交/推送，未更新真机；仅专用模拟器验收。tvOS18.6 实际运行、真实扫码和手机投屏由用户外部验收，不以编译或 fixture 代替 |

完成标准：清单无未审查区域，且无尚未实施的合理可迁移项目；布局、状态、焦点、
遥控器返回、请求生命周期与性能验证后才标记完成。真机验收仍由用户执行。

入口补验（2026-10-05）：`/tmp/atv-hot-weekly-ui.log` 通过 1 项，0 失败。
独立模拟器当前仅安装 tvOS 27.0；tvOS 18.6 的运行时行为尚无本机运行证据，
不能用部署版本或编译通过代替最低版本运行验收。

本批证据（2026-10-04）：`/tmp/atv-swiftui-current-batch.log` 构建成功；
`check-following-state.rb`、`check-reply-detail-state.rb`、
`check-comment-render-reuse.rb` 通过；
`/tmp/atv-swiftui-following-actions-ui.log` 两项原生 UI 验收通过，0 失败。
测试只使用独立模拟器，未更新真机。现有 IPA 尚未包含本批修改。

搜索批次证据：`check-search-state.rb` 从缺少生产状态的失败转为通过；
`/tmp/atv-swiftui-search-verified-build.log` 构建成功，
`/tmp/atv-swiftui-search-final-ui.log` 搜索与关注 UP 两项验收通过，0 失败。
原生搜索框输入 Swift、搜索结果横向焦点、打开详情／返回和退出搜索均实际执行。
移除 UICollectionView 搜索结果实现与无引用 UpCell，搜索去重保留接口顺序。

共享列表批次（进行中）：`check-feed-grid-state.rb`、`check-feed-snapshot.rb`、
`check-feed-lifecycle.rb`、`check-performance.rb`、`check-swiftui-selection.rb` 通过。
`/tmp/atv-feed-batch-build.log` 构建成功；`/tmp/atv-feed-batch-ui.log` 中影视筛选、
推荐分页／顶部焦点、关注 UP 三项通过。播放验收首次因历史中的固定样本缺失未进入播放器，
补充搜索同一视频的备用入口后，`/tmp/atv-feed-playback-ui.log` 重验通过（1 项，0 失败），
实际进入播放、评论 Tab、评论详情并返回。仍需历史恢复、各分类及大列表专项回归，
不能把这四项通过视为全项目完成。
迁移过程中发现图片原始尺寸侵入焦点边界，已通过 UIViewRepresentable 的布局提议修正；
原生顶部 Tab 与 SwiftUI 网格的方向衔接保留在 SegmentViewController 边界。
影视筛选和 UP 空间头部改为列表内联内容，不再独立悬浮。

后续批次顺序：播放合集／选集展示及当前集定位；详情封面／简介／分组；
侧边栏／分类／旧入口审查；最后统一回归、Release 构建与 IPA。
每批整体验证，不按每个小改动重复全量测试。

播放选集／合集批次：`check-episode-selection.rb` 提取生产状态，验证 10000 条
序列、当前身份、重复当前项与越界保护；`check-following-state.rb`、
`check-swiftui-selection.rb`、`check-swiftui-actions.rb` 均通过。
`/tmp/atv-episode-presenter-build.log` 构建成功；
`/tmp/atv-episode-presenter-ui.log` 三项验收通过，0 失败：合集当前项焦点、
重复当前项不重播、相邻项详情／播放切换、详情与播放选季排序／焦点，以及关注 UP 回归。
原 UIKit 选集／合集集合视图已移除，共享 SwiftUI 卡片和滚动标题桥接。
切换验收暴露 AVKit 信息面板已呈现时从播放器根控制器弹出详情失败的问题，
已改为沿公开 presentedViewController 链寻找当前呈现层；未使用私有 AVKit 类名。
季请求在面板退出／清理时取消，临时诊断日志已删除。
只使用独立模拟器，未更新真机；详情页主体与范围选择仍不在本批完成范围内。

详情推荐／合集批次：Storyboard 中两处 UICollectionView 已替换为普通 UIView
承载区，列表与卡片由 SwiftUI 管理；移除对应数据源、选择分支与旧分组布局。
共享卡片保留缩略图下采样，详情大背景原图加载未改变。
`check-detail-related-state.rb` 验证 10000 条原顺序、索引保护与清空／替换状态，
同时修正无合集的新视频可能沿用旧合集数组的问题。
`check-player-artwork.rb`、`check-performance.rb`、`check-comment-render-reuse.rb` 通过。
`/tmp/atv-detail-related-final-build.log` 构建成功；
`/tmp/atv-detail-related-ui.log` 三项验收通过，0 失败：初始播放入口可见、合集
当前身份／相邻焦点／打开详情、相关推荐焦点与返回、播放／评论返回和季选择回归。
这不是详情页全量迁移完成证据；简介／操作区、详情选集／范围和热门评论仍待实施。

详情热门评论批次：Storyboard 评论集合视图改为普通承载视图，移除评论
数据源／选中分支、集合布局与重复原生渐变容器；共享 CommentListView 管理
滚动和焦点按钮，CommentCard 保留原富文本／表情渲染。
`check-detail-comments-state.rb` 验证置顶顺序、按有效 rpid 去重、无 ID 评论保留、
10000 条列表、空状态和最大 620pt 视口；卡片保持 80pt，行间距 8pt。
首次 `/tmp/atv-detail-comments-ui.log` 评论专项因 8% 放大后左右各超出 3.36pt
而失败，另两项通过；修复共享列表的自适应水平留白后，
`/tmp/atv-detail-comments-inset-build.log` 构建成功，
`/tmp/atv-detail-comments-inset-ui.log` 三项全部通过，0 失败，覆盖评论详情返回
原焦点、连续滚动和两侧边界，及详情分组／播放评论回归。
`check-comment-render-reuse.rb`、`check-reply-detail-state.rb`、
`check-detail-related-state.rb`、`check-swiftui-selection.rb`、`check-performance.rb` 通过。
此前“热门评论待实施”的历史批次记录已被本批证据推进；详情主体和详情选集仍未完成。
未更新真机；未生成新 IPA。旧评论资源／无入口类仍待最终引用审查。

详情选集／范围批次：移除详情页最后的 UICollectionView 展示、旧范围集合布局、
RelatedVideoCell 及对应数据源，Storyboard 改为普通承载区。
SwiftUI 保留每 20 集一组、400pt 卡片宽度和原始播放索引；状态检查覆盖
10000 条／500 个范围、尾组截断、同 aid 不同 cid 的当前身份和越界滚动保护。
`/tmp/atv-detail-episodes-build.log` 构建成功；`/tmp/atv-detail-episodes-ui.log`
三项验收通过，0 失败（详情评论、推荐／合集、季与详情选集直接播放）。
为避免仅验证“可见”而遗漏错误定位，补充原始索引可访问性值与范围断言：
`/tmp/atv-detail-episodes-index-build.log` 构建成功；
`/tmp/atv-detail-episodes-index-ui.log` 选季专项通过，0 失败，实际点击 21–40
范围后确认焦点集索引落在 20..<40，再从详情点击相邻集播放并核对播放器当前集标题。
`check-detail-related-state.rb`、`check-episode-selection.rb`、
`check-detail-comments-state.rb`、`check-player-artwork.rb`、`check-swiftui-selection.rb` 通过。
此前详情选集待迁移记录已由本批推进；详情简介／操作区、侧边栏等剩余区域仍待处理。
未更新真机，最终统一回归和 Release IPA 尚未完成。

简介按钮批次（进行中）：移除 NoteDetailView 自定义 UIControl，Storyboard
改为普通承载视图，SwiftUI 简介按钮保留原全文阅读入口。构建
`/tmp/atv-detail-synopsis-build.log` 成功。固定长视频验收在
`/tmp/atv-detail-synopsis-diagnostic-ui.log` 因简介按钮不存在而失败；公开 view
接口证实 BV1e4Y96FEaJ 的 desc 和 dynamic 均为空，隐藏按钮符合原行为。
测试改用推荐入口，在 `/tmp/atv-detail-synopsis-content-ui.log` 重验；尚未标记
本批完成，不把空样本失败解释为生产 UI 缺陷或通过证据。

简介后续证据：`/tmp/atv-detail-synopsis-content-ui.log` 非空推荐样本专项通过，
1 项、0 失败，执行全文进入、UITextView 滚动与返回简介焦点。
标题改为 SwiftUI Text，沿用 40pt PingFangSC-Bold、两行截断与原 Storyboard
布局位置；UIHostingController 使用 intrinsicContentSize 适配标题高度。
`/tmp/atv-detail-title-build.log` 构建成功；
`/tmp/atv-detail-title-ui.log` 标题／简介／合集布局回归通过：2 项、0 失败，
包括 testDetailRelatedGroups 与 testDetailSynopsisNavigation。全文阅读继续保留
UITextView 边界；此证据不代表封面和操作区已完成迁移。

标题批次收尾：确认 DetailLabel 无源文件／Storyboard 引用后删除，并移除详情控制器
不再使用的 Alamofire、MarqueeLabel、TVUIKit 导入。
`/tmp/atv-detail-title-cleanup-build.log` 构建通过；detail-related-state、
detail-comments-state、episode-selection、comment-render-reuse 四项检查通过。

详情统计行批次：移除 Storyboard 内四个 UILabel、两个图标 UIImageView 与分隔点，
替换为整行 SwiftUI HStack。保留 20pt 文字、34pt 图标区域、8pt 内间距与原位置，
日期／BV 缺失时显示空白，不改变数据请求及互动按钮焦点。
`/tmp/atv-detail-statistics-final-build.log` 构建成功；
`/tmp/atv-detail-statistics-ui.log` 两项原生测试通过，0 失败。
简介专项增加日期格式、BV 前缀、非零宽度及右边界检查；合集布局／跳转继续通过。
detail-related-state、detail-comments-state、player-artwork、performance 检查通过。
本批未更新真机；操作按钮、作者信息及封面区域仍不在完成范围内。

详情作者区批次：整行改为 SwiftUI，移除头像 UIImageView、作者／关注 UIKit
按钮、粉丝／时长 UILabel 与时钟图标。头像复用 CachedRemoteImage，80x80
下采样、44pt 圆形显示；按钮高 38pt，行高 44pt，间距 12pt。
保留 UP 空间入口和现有关注请求；移除依赖旧时长标签的 UIFocusGuide，
SwiftUI 按钮负责该行焦点，详情初始焦点仍由播放按钮控制。
`/tmp/atv-detail-author-build.log` 构建成功；`/tmp/atv-detail-author-ui.log`
两项原生测试通过、0 失败：关注按钮焦点（不提交关注写操作）、作者入口、
UP 空间返回作者焦点、简介全文返回、统计信息与合集导航。
player-artwork、detail-related-state、following-state、swiftui-actions 检查通过。
未更新真机；播放互动按钮、封面和主导航等后续批次仍未完成。

详情播放互动批次（最终外观验收进行中）：移除五个 BLCustomButton 和空白焦点导向区，
改为 SwiftUI 按钮与 DetailActionsState。播放按钮宽 370pt，其余 100pt，
间距 16pt、整行高 100pt，图标胶囊高 68pt；聚焦放大 standardFocusScale（6%），
白色亮层 100%。保留 AVKit 播放入口、历史进度与系统投币／收藏弹窗。
check-detail-actions-state.rb 提取生产状态检查重复点赞、失败数量回滚、切换视频后
旧结果隔离、投币次数边界及点赞／投币重叠；相关状态、原图与性能检查通过。
`/tmp/atv-detail-actions-final-ui.log` 三项原生测试通过，0 失败（五按钮焦点、
初始播放焦点、投币弹窗取消与焦点恢复、作者／简介返回、合集及实际播放评论返回）。
早期失败在 `/tmp/atv-detail-actions-diagnostic-ui.log`：SDK 标题 StaticText 是
“投币个数.”，系统 Sheet 标签为“投币个数”；已改为查询 Sheet 和选项按钮。
随后补回 tvOS26 clear 原生玻璃与 tvOS18.6 dark material 回退；
`/tmp/atv-detail-actions-glass-build.log` 构建通过，
`/tmp/atv-detail-actions-glass-ui.log` 最终同三项测试正在执行，未标记最终通过。
此批未更新真机、未实际点赞／投币／收藏，也未生成 IPA。

播放互动最终补验：`/tmp/atv-detail-actions-glass-ui.log` 中合集与实际播放通过，
简介因推荐第一条无简介失败（生产代码按设计不显示空简介按钮）。样本选择现最多寻找
8 条有简介的推荐，仍必须完成全部简介、作者与互动焦点断言，不能跳过。
`/tmp/atv-detail-actions-glass-synopsis-ui.log` 重验通过，1 项、0 失败。
因此最终玻璃产物三项均有通过证据；这不是新一轮三项同时通过的单日志记录。

详情前景封面批次（进行中）：Storyboard 前景 UIImageView 替换为 SwiftUI
DetailCoverView，原 CAGradientLayer 渐隐改为 0／0.78／1 三个渐变停止点。
复用 CachedRemoteImage，未指定 downsampleSize（默认 nil），因此 Kingfisher
不添加 DownsamplingImageProcessor；原背景图片请求和播放器 initialCoverImage
仍未改变。共享桥接新增可选 0.35 秒淡入，遵守减少动态效果，其他调用方默认关闭。
`/tmp/atv-detail-cover-build.log` 构建通过；comment-render-reuse、player-artwork
检查通过。`/tmp/atv-detail-cover-ui.log` 三项原生验收正在运行，尚未标记通过。
背景／Loading 遮罩和主体滚动容器仍为 UIKit，继续列为待迁移，而非原生边界豁免。

前景封面最终证据：`/tmp/atv-detail-cover-ui.log` 三项原生验收通过，0 失败，
覆盖合集选择／新详情、初始播放焦点、五按钮／投币弹窗取消、简介／作者返回与实际
播放／评论详情返回。detail-actions-state、comment-render-reuse、player-artwork、
performance 检查通过，git diff --check 无问题。测试均自动终止 App，未留下持续播放。
原图路径经生产调用核对：DetailCoverView 不传 downsampleSize，共享桥接只有尺寸
非 nil 时添加 DownsamplingImageProcessor；后台原图请求及 initialCoverImage 仍沿用原路径。
这不是完整详情／导航迁移完成，未更新真机、未打包或提交。

详情背景／Loading 批次：背景改为 SwiftUI 原图与 regularMaterial，加载期间
叠加 48% 黑色和 ProgressView；外层 UIVisualEffectView 改普通内容承载容器，
移除 UIActivityIndicatorView、加载 UIVisualEffectView 及 shade UIView。
CachedRemoteImage 新增可选原图完成回调；生产 BackgroundState 按 URL 隔离旧回调，
保留原 UIImage 身份交给播放器，切换封面时清理旧的播放器封面引用。
状态检查使用 NSObject 作为图片身份替身，只证明引用／URL 状态契约，不证明解码
尺寸或实际内存曲线；原图路径由不传 downsampleSize 和桥接生产 options 核对。
`check-detail-background-state.rb`、detail-actions-state、comment-render-reuse、
player-artwork、detail-related-state、performance 检查通过。
`/tmp/atv-detail-background-final-build.log` 构建成功，新增捕获所有权警告已修正，
仅剩无 AppIntents 依赖的元数据提示。`/tmp/atv-detail-background-ui.log` 三项通过，
0 失败：加载结束移除遮罩、初始播放焦点、简介／作者与互动返回、合集和实际播放。
主体滚动／Stack 容器仍待迁移，历史调试层级里的长标题宽度亦需专项检查；
本批不宣称整个详情布局完成，不更新真机、不执行互动写入、不生成 IPA。

详情长标题宽度修复：新增 NativeUI `testDetailLongTitleLayout`，先在原产品中
复现标题宽 2036pt、右边界 2116pt 超出 1920pt 屏幕（width-red 日志）。
标题承载视图增加显式宽度约束，与操作区 contentWidth 同步：普通视频 834pt、
影视 718pt；保留两行标题和既有焦点路径。本批没有迁移主体 Stack 容器。
`/tmp/atv-detail-width-build.log` 构建成功，仅有 AppIntents 元数据跳过提示。
`/tmp/atv-detail-width-ui.log` 长标题、简介导航、推荐合集三项验收通过，0 失败。
detail-actions-state、detail-background-state、detail-related-state、player-artwork
检查通过。仅操作独立模拟器，不更新真机；完整迁移和统一 IPA 验收仍未完成。

详情信息卡片容器批次：`DetailInformationCard` 复用既有标题／作者／简介／
统计／互动视图，一个 UIHostingController 替代五个；删除 storyboard 纵向栈、
对应子承载视图与 UIVisualEffectView。SwiftUI VStack 统一负责 22pt 内部间距，
33pt 横向和 22pt 纵向内边距、54pt 圆角；tvOS26 regular 玻璃叠加 10% 黑色，
旧系统保留 dark material。内容宽度仍为 834pt／718pt，左下位置保持原玻璃边界。
新增卡片验收在旧产品中先失败（`/tmp/atv-detail-card-red.log`），
`/tmp/atv-detail-card-build.log` 构建成功，仅 AppIntents 元数据跳过提示；
`/tmp/atv-detail-card-ui.log` 长标题、推荐合集、简介导航及实际播放四项通过，
0 失败。actions-state、related-state、performance、player-artwork、comment-render-reuse
检查通过。外层 UIScrollView／分组 Stack 尚未迁移；没有更新真机或生成 IPA。

详情分组标题批次：四个 UILabel 改为共享 `DetailSectionHeading`，使用 34pt
medium、单行截断与 header 无障碍特征；合集标题由生产 ObservableObject 更新。
恢复原先空白的“视频选集”标题，保留季在选集上方的顺序。标题左右均受 88pt
边界约束，长合集名称不会撑开分组。原来的分组显隐及列表／滚动控制尚未重写。
新增标题契约在旧产品中失败（`/tmp/atv-detail-headings-red.log`），
`/tmp/atv-detail-headings-build.log` 构建成功，仅 AppIntents 元数据跳过提示。
`/tmp/atv-detail-headings-ui.log` 评论滚动／返回与推荐合集两项通过；
`/tmp/atv-detail-headings-season-ui.log` 多季／选集切换一项通过，全部 0 失败。
episode-selection、detail-related-state、detail-comments-state、comment-render-reuse、
swiftui-selection 检查通过。仅操作独立模拟器，不更新真机、不生成 IPA。

详情根容器批次（2026-10-05）：DetailScreen 替代详情 storyboard 场景、
UIScrollView 和分组 UIStackView，工厂直接创建控制器；请求、互动与 AVKit
呈现仍由控制器管理。原图封面、1020／420pt 展开高度、季／集／合集顺序保留。
旧产品在 detail.scroll 契约验收中失败；首次迁移验收发现 scrollDisabled 切换
导致第一次向下丢失焦点，已改为释放顶部 scrollPosition 定位，不能将首次失败
当作通过。`/tmp/atv-detail-screen-scroll-ui.log` 评论、长标题／初始播放焦点、
合集三项通过；`/tmp/atv-content-bounds-ui.log` 播放及季／选集两项亦通过。
`/tmp/atv-content-bounds-final-build.log` 构建成功；状态、图片、评论复用及性能
检查通过。全项目统一验收和 IPA 尚未完成。

共享缩略图边界：左右内容区最少 60pt（左侧额外保留侧栏空间），卡片宽度同步
扣除边距，卡片自身水平 spacing 为普通 20pt／大卡 30pt，焦点放大保留安全空间。
影视筛选滚动、播放和季切换验收通过；推荐实际分页从 24 加载到 95，但回顶后
向上回 Tab 首次失败，已补显式第一行向上路由。
`/tmp/atv-content-bounds-feed-final-ui.log` 推荐边界／分页／详情返回／回顶 Tab
专项重验通过，1 项 0 失败。未更新真机。

分类侧栏批次（2026-10-05）：CategoryDrawer 替代 CategoryViewController
的 UICollectionView 与 legacy 设置行；共享排行榜／收藏分类标题和选中状态。
SwiftUI FocusState 驱动侧栏收起／展开，保留 300pt 宽、展开 x40／收起 x-220，
保留 sideMenuAutoSelectChange 和逐项 autoSelect 条件，重复选择不重装内容控制器。
内容控制器管理和顶部 UISegmentedControl 尚未改写。
`/tmp/atv-category-drawer-build.log` 构建成功，仅 AppIntents 元数据跳过提示；
`/tmp/atv-category-drawer-ui.log` 排行榜分类上下选择、点击选中、右侧网格焦点和
向左恢复侧栏通过，1 项 0 失败；feed-grid-state 与 diff 检查通过。
收藏加载入口尚无专项验收，不将本批扩大为全分类页面完成；没有更新真机或 IPA。

收藏分类专项：新增 testFavoriteDrawerNavigation，实际验证异步收藏夹加载、
选中、右侧视频焦点、打开详情和返回收藏夹。首次在右侧跳转失败，诊断确认收藏夹
中心 y170、首行视频顶部 y206，方向焦点路径落在空白。增加仅在侧栏获焦时启用的
UIFocusGuide 桥接该间隙；始终启用时会阻挡左返，已由失败重验修正。
`/tmp/atv-category-guide-final-build.log` 构建成功；
`/tmp/atv-category-guide-final-ui.log` 排行榜与收藏两项通过，0 失败。
feed-grid-state、diff 检查通过。分段容器及主侧栏仍未迁移；未更新真机或 IPA。
