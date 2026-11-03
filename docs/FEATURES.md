# 功能与验收清单

更新：2026-10-09。根据当前侧边栏入口、设置和播放插件整理。

## 当前验收状态

实际入口审计未发现遗漏的合理可迁移 UIKit 自绘页面。66 项回归脚本通过，
网络包 2 项 host 测试通过，Debug 模拟器构建与 Release 无签名 IPA 构建通过。
最新完整 UI 验收已通过，日志为 `/tmp/atv-rewind-final-unified-ui.log`：
50 项、0 失败，5850.803 秒，进程退出 0、`TEST SUCCEEDED`。
包含扩展播放生命周期、历史续播、分页、焦点导航、季切换和持续播放检查。
`build/ipa/BilibiliAtv.ipa` 已重新构建，包含最新单卡片焦点修复；
`/tmp/atv-final-focus-release-ipa.log` 退出 0，ZIP 完整性通过，已完成模拟器统一验收。
前轮失败涉及单卡片焦点导航，以及测试样本剩余时长、回退准备时机和步数预算。
修复后扩展播放、普通弹幕和普通播放长测三项专项全部通过（3047.639 秒）；
先前完整轮次的失败与专项复验记录保留在 `SWIFTUI-INVENTORY.md`。
真机、真实扫码登录与手机投屏由用户验收，未更新真机；本机只有 tvOS 27
运行时，tvOS18.6 当前为部署／编译兼容证据，不是最低版本实际运行证明。
阶段 RSS 和 CPU 采样、分配栈检查不能扩大为无泄漏或性能提升百分比。

## 平台与架构

主应用为 Swift 6，最低 tvOS 18.6。UIKit 管理导航与系统输入／播放接口，AVKit
负责原生播放器；侧栏、顶部 Tab、共享内容网格、详情根滚动与卡片、设置、
登录展示、筛选、季选择及播放评论等界面使用 SwiftUI。tvOS 26 玻璃效果按系统版本启用。当前持续目标是迁移全部合理可迁移的
实际 UI，保留明确的系统／绘制边界；逐项进度见 `SWIFTUI-INVENTORY.md`。

本轮新增：播放互动面板、相关视频面板、关注 UP 网格和评论详情的列表／状态使用
SwiftUI；互动业务的关注、点赞回滚和收藏选择逻辑保留。搜索结果分组与卡片亦
已迁移，系统搜索输入／建议词保留，搜索请求可取消并隔离过期结果。
BuildTools 自身使用 Swift 6、
macOS 13+，SwiftFormat 保留 0.55.5 和自身语言模式；已实际运行 Swift 6 输入
格式化及幂等检查，没有对仓库做全量格式化。

## 已实现功能

| 入口 | 功能 | 实现位置 |
| --- | --- | --- |
| 账号 | 二维码登录、侧栏账号状态、退出确认默认取消；账户与凭据持久化（没有账号切换页面入口） | LoginViewController、AccountManager、MenusViewController、MainSidebarView |
| 推荐 | 网页端推荐优先、移动端推荐、沉浸推荐；移动端刷新新增置顶、去重、新旧分隔、保留最多 500 条旧记录 | WebRecommendViewController、MobileRecommendViewController、FeaturedBrowserViewController |
| 关注 | 更新动态、正在直播、关注 UP；UP 内容列表 | FollowsViewController、LiveViewController、FollowUpsViewController、UpSpaceViewController |
| 影视 | 已订阅、电影、电视剧、综艺、纪录片、番剧；网页精选与横向多条件筛选、重置 | CinemaViewController |
| 收藏与历史 | 收藏内容、历史记录、稍后再看；恢复对应集数和播放时间 | FavoriteViewController、HistoryViewController、ToViewViewController、PlayInfoResolver |
| 搜索与发现 | 搜索及本地搜索历史、热门视频、每周必看、排行榜 | SearchResultViewController、HotViewController、WeeklyWatchViewController、RankingViewController |
| 详情 | 原分辨率封面背景、简介和发布信息、交互按钮、相关推荐、合集、选集、热门评论 | VideoDetailViewController |
| 视频播放 | 原生 AVKit、DASH 资源加载、画质与倍速、连播与循环、历史恢复、字幕与章节、同时在看 | VideoPlayerViewController、VideoPlayerViewModel、播放器插件 |
| 播放预热 | 浏览焦点停留后预取并复用详情请求；详情页预热索引、初始化数据和续播片段；单资源片段缓存上限 4 MiB，最多四个资源；未命中或失败回退 CDN | PlayContextCache、PlayerMediaWarmupManager、BilibiliVideoResourceLoaderDelegate |
| 季与选集 | 详情和播放页均可横向选择季，按 season_id 倒序；选集随季切换 | 共享季选择组件、VideoCollectionInfoPlugin |
| 评论 | 单行评论预览、焦点交互、详情与时间信息 | ReplyDetailViewController、播放评论界面 |
| 弹幕 | 视频 Protobuf 分段弹幕、直播实时弹幕；显示范围、字号、时长、透明度、描边、过滤与去重 | VideoDanmuProvider、LiveDanMuProvider、DanmuViewPlugin、Settings |
| 设置 | 两列布局、原生开关、固定标题和独立滚动区域；画质、音频、界面、弹幕和投屏选项 | SettingsViewController |
| 投屏 | UPnP/SSDP 发现、HTTP 接收与 NVA 会话/控制；SwiftNIO 传输与有界输出 | BiliBiliUpnpDMR、Packages/BiliNetwork |

500 条限制针对刷新时携带的旧推荐，并非整个当前分页会话的硬上限。
季排序使用接口的 season_id，不保证重发行版本的实际发布日期顺序。

## 实验性或外部服务依赖

- 防挡弹幕包含网络遮罩和本地 Vision 路径；效果、性能取决于素材与设备。
- SponsorBlock 跳过片段依赖第三方标记服务，缺少标记时不会保证可跳过。
- 自定义地区服务属于可选配置，可靠性与权限取决于所配置的外部服务。
- 推荐、影视分类、字幕、章节、同时在看、播放权限和高清/无损音频均依赖
  Bilibili 接口、账号权限及视频本身；网页与移动端推荐来源不同，不保证一致。
- 玻璃外观取决于系统版本、辅助功能设置和背景内容。

## 验证范围

自动检查覆盖请求编码/签名、账户与登录生命周期、弹幕缓存及并发、遮罩生命周期、
资源加载、图片处理、列表去重/分页恢复、SwiftUI 编译及投屏网络边界。
之前里程碑的全部 `scripts/check-*.rb` 通过，日志为 `/tmp/atv-upgrade-all-checks.log`；
这不是当前持续迁移工作树已完成统一回归的证明。
已有模拟器验收覆盖设置焦点、历史恢复、播放/退出、季选择和评论导航等；
具体运行、失败后重试与限制见 `scripts/SWIFT6-MIGRATION.md`。

完整互动面板及关注 UP 原生遥控器焦点与返回验收通过，日志为
`/tmp/atv-swiftui-following-actions-ui.log`；测试没有改变账号关注、点赞或收藏状态，
并自动终止应用。AVKit 核心和弹幕绘制保留原生边界；沉浸推荐展示、部分容器
及系统弹窗仍待迁移审查，不能视为最终保留结论。不可达的旧账号管理／Tab
自定义展示、个人页及旧导航／配置消费岛已经删除，账号存储和当前刷新协议保留。
详情请求保存取消句柄，并隔离过期代次；这不等于已实测消除所有内存增长。

之前里程碑的 37 个回归脚本通过（`/tmp/atv-buildtools-actions-all-checks.log`）；
Release IPA 打包与完整性检查通过（`/tmp/atv-buildtools-actions-final-ipa.log`）。
输出 `build/ipa/BilibiliAtv.ipa` 同时包含推荐分页修复，但尚未包含后续持续迁移修改。
当前目标结束后会重新统一回归与打包。未更新真机。

以下由用户后续外部验收，不标记为已完成：

- Apple TV 真机持续播放、内存压力和不同内容的稳定性。
- 手机实际投屏发现、播放、拖动进度、状态同步和重新连接。
- 手机真实扫码登录和令牌刷新。
- 有真实章节的视频网络播放及直播解码帧连续性压力测试。

历史模拟器内存数据没有复现持续增长，但不能据此证明所有素材和设备无泄漏。
编译成功与未签名 IPA 完整性检查不等于安装、签名或真机验收成功。
