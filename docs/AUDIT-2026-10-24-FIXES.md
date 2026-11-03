# 2026-10-24 审计修复记录

保留审计前全部工作区改动；本轮不提交、不推送、不 archive、不生成 IPA。

## 逐项状态

| 项 | 状态 | 最小修复与回归 |
| --- | --- | --- |
| 1 视频尺寸 | 已实现 | 缺失、零或负尺寸不写 RESOLUTION，跳过 I-frame 条目；不改变音频共用模型的可选字段。`check-audit-media-boundaries.rb` 执行生产尺寸校验。 |
| 2 网络遮罩 | 已实现 | 累计下载最多 64 MiB；单段流式 inflate 最多 16 MiB，每次只分配 32 KiB 输出块；兼容 gzip/zlib；单帧编码最多 512 KiB、解码 SVG 最多 256 KiB；单段最多 12000 帧、窗口最多 1800 帧。超限/损坏停止并释放本遮罩，不影响 AVPlayer。保留取消、代次及 30 秒时间窗口；解析改用游标，避免逐帧复制整段剩余数据。`check-audit-media-boundaries.rb` 覆盖正常 gzip/zlib、超限压缩炸弹、截断；现有 mask-header/danmu-cache 覆盖头部和窗口。 |
| 3 连续切季 | 已实现 | 保存 seasonTask，立即递增选择代次；新选择、普通加载与退出取消旧任务，返回后核对代次。`check-audit-playback-selection.rb` 覆盖乱序与退出。 |
| 4 番外解析 | 已实现 | 明确指定集复用 findEpisodeById（含 section），不存在则可恢复报错，不播放首集。选择回归覆盖番外和未知集。 |
| 5 直播排序 | 已实现 | 单次严格比较：fmp4 优先，其余按清晰度降序；相同格式/清晰度返回 false。选择回归验证并列及不同格式。 |
| 6 共享请求取消 | 已实现 | detail/playerInfo 共享成功结果先按代次提交缓存，单等待者取消不再破坏其余等待者的成功响应。保留账号/偏好失效检查。`check-audit-playback-cache.rb` 覆盖双等待者取消和代次隔离。 |
| 7 PiP 生命周期 | 已实现，设备验收待做 | 视频与直播共用真正退出条件与 stopPlayback；直播不再在临时消失时停止模型；PiP/临时消失不取消模型订阅、不移除信息页；关闭 PiP 清理一次，拒绝停止后的迟到安装。`check-audit-player-lifecycle.rb` 验证视频与直播生产生命周期分支。 |
| 8 WBI 前置请求 | 已实现 | nav/网页请求走统一 WebSession 10 秒边界；取消贯穿签名前置步骤；并发刷新共用请求，单等待者取消隔离，失败缓存 5 秒。clear 切换代次并恰好一次结束旧等待者；WbiMaterial 携带生产请求的 version，持久缓存原子校验版本，晚到旧响应不能回填。`check-audit-wbi-lifecycle.rb` 覆盖取消、合并、失败缓存、到期重试、中途 clear、持久提交竞态，以及 clear 窗口中新等待者加入旧 nav 后不能重标记旧结果的受控并发用例。保留转义与密钥校验。 |
| 9 卡片位置缓存 | 已实现 | 列表替换/卡片消失时裁剪位置，点击同步捕获矩形以保留转场。`check-audit-feed-frames.rb` 覆盖 1000 次替换与卡片移除。 |
| 10 CI 门槛 | 已实现 | 全部 check 脚本分成源码/行为与产物相关两批，单次 Release 模拟器构建供七个依赖产物的脚本复用；包含 JSON 边界、上述新回归和 BiliNetwork 测试。原 nightly 条件未扩大，未执行发布。 |

## 边界与兼容性

遮罩限制是防御性资源预算，不是官方协议上限：1800 帧可容纳 30 秒窗口 60fps；12000 帧可容纳 30fps 的约 400 秒单段。超过预算的合法超长/复杂资源也会停用遮罩，视频与弹幕继续；目前没有官方资源全集证明这些预算覆盖所有视频。64 MiB 压缩文件仍是整段保留，但解压前后均有独立上限，窗口变化只保留邻近路径。真实长视频、复杂 SVG 性能和设备峰值仍需验收。

## 验证证据

- 关联隔离回归：`/tmp/atv-check-audit-playback-selection-2026-10-24.log`、`/tmp/atv-check-audit-playback-cache-2026-10-24.log`、`/tmp/atv-audit-wbi-lifecycle-2026-10-24.log`。
- 全量脚本结果：`/tmp/atv-audit-fixes-checks.json`，逐项日志 `/tmp/atv-fixes-check-*.rb.log`，运行摘要 `/tmp/atv-audit-fixes-checks.log`。
- Xcode 27.1 Release tvOS Simulator：`/tmp/atv-audit-fixes-release-final.log`，最终源码构建成功。产物 `/tmp/atv-audit-derived/Build/Products/Release-appletvsimulator`，依赖 `/tmp/atv-audit-sourcepackages`。
- 最终结果（2026-10-24）：全部 94/94 个 check 脚本通过，包含 BiliNetwork 6 个测试、0 失败；以上最终源码 Release 模拟器构建成功；`git diff --check` 通过。未执行提交、推送、archive、IPA 或发布。

## 尚未验证

系统 PiP 的进入→返回→切集→关闭、真机长期播放内存、真实网络章节/遮罩、登录、手机投屏、最低系统及全部遥控器焦点路径未实测。Swift 编译和生产逻辑隔离测试不能替代这些设备验收。
