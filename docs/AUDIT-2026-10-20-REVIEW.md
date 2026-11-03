# 审计修复复核与任务完成度

更新时间：2026-10-21（北京时间）。本报告复核 2026-10-20 的审计修复；不把工作区中原有的 SwiftUI/Swift 6 迁移全部算作本轮新增修改。

## 当前结论

2026-10-21 补充修复已完成：下述两个功能缺口及测试桩已修正，最终全量脚本 **85/85 通过**，其中网络包 **6 tests、0 failures**，Release 模拟器集成构建通过。证据为 `/tmp/atv-review-final-checks.json`、`/tmp/atv-review-final-check-*.rb.log`、`/tmp/atv-review-final-build.log`。本轮未打包 IPA。下文保留原始发现与复现证据；原 12 项的实现及代码回归已完成，但不代表真机验收全部完成。

当前约束：后续不打包 IPA、不运行真机 archive；按相关修改成批验证。必要的模拟器构建允许。保留全部原有未提交修改，不提交、推送或发布。

## 需要修复

### 1. [P2] 异常响应仍会被互动接口当成成功

位置：`BilibiliLive/Request/WebRequest.swift:249`，并关联 `requestData` 的两个 `.responseData` 分支。

新修改将投币、收藏、关注改为收到成功结果后更新界面，但共享 JSON 解析仍使用 `json["code"].intValue`。无效 JSON 或缺少 code 时默认得到 0；传输层也未验证 HTTP 状态。因此服务器返回 503 HTML、`{}` 或 `{"message":"upstream unavailable"}` 时，接口仍返回成功，界面可能显示并未完成的互动。

证据：从当前生产代码提取解析器，配合实际 SwiftyJSON 源码运行，上述三种响应均被接受为 success/null。复现脚本 `/tmp/atv-review-probes.rb`，输出 `/tmp/atv-review-probes.log`。

最小修复：在共享层验证 HTTP 状态；在 Bilibili JSON 响应边界严格验证 JSON 解析结果及明确存在、类型正确的业务 code。合法 `code: 0` 且 `data: null` 的成功响应仍需保留。检查 ApiRequest 同类路径和受影响测试桩，不给原始二进制接口强加 JSON 格式。

### 2. [P2] 迟到的点赞状态会覆盖刚成功的点赞

位置：`BilibiliLive/Component/Video/VideoDetailViewController.swift:403`；状态逻辑 `Component/Video/DetailActionsView.swift:62`。

详情页先发出点赞状态查询；用户随后点赞并成功；原先的查询最后返回未点赞。成功回调已清除 `likeInFlight`，而查询回调只检查投币的 `acceptsRemote("coin")`，所以又把 liked 改为 false，点赞数却仍是增加后的值。

证据：提取当前生产 DetailActionsState 和实际查询回调，控制回调顺序，复现 `liked=false, count=11`。同一复现脚本、日志见上一项。播放器面板已有本地点赞变更保护，详情页仍有此缺口。

最小修复：为点赞状态查询加入本地修改版本或已提交状态保护；确保成功后拒绝迟到的旧结果，失败时仍可恢复。加入一次真实回调顺序的行为用例，不仅验证状态模型的同步方法。

### 3. [P2] JSON 回调回归测试桩未适配 session 参数

位置：`scripts/check-swift6-json-callback.rb:90`。

该脚本提取的 ApiRequest 泛型方法已经有 `session: Session = .default`，但测试桩缺少 Session 类型和 session 参数，编译失败，无法检查原有并发、错误传播和取消行为。

证据：最近全量记录 83/84，通过项之外唯一失败为该脚本。日志 `/tmp/atv-remediation-check-swift6-json-callback.rb.log` 明确报 `cannot find type 'Session' in scope` 及多余实参。该脚本目前不在 CI 稳定子集中，不能据此声称 CI 一定失败，但不能声称全部回归通过。

最小修复：更新测试桩以匹配生产签名，保留已有断言；与前两项相关回归一起运行。

## 已核查实现范围

- 账号与登录：原 token/MID 绑定、过期响应隔离、退出时捕获 Cookie、Keychain 迁移、持久化失败回滚、二维码生命周期。
- 网络与安全：WBI key 和编码边界、Release 诊断路由、Session 构造配置、CDN 流式采样上限。
- 互动与投屏：调用方成功/失败处理、迟到状态、连接数/空闲期/待执行命令预算。
- 清理与验证：旧 cell 和依赖引用、稳定检查与网络包 CI。删除依赖仅剩一处描述旧 MarqueeLabel 行为的注释，无实际引用。

## 验证证据与限制

2026-10-20 独立复核批次：9/9 脚本通过（accounts、WBI、Session、取消、详情互动、动作选择、登录生命周期、native login、CDN）。清单 `/tmp/atv-review-checks.json`。网络包独立复跑 6 tests、0 failures，日志 `/tmp/atv-review-network.log`。这些通过结果没有覆盖上述新增反例。

执行方最新全量记录为 83/84。最新模拟器构建记录因 Menus 退出闭包语法错误失败；语法修复后执行方只重跑了真机 archive/IPA，因此最终模拟器构建仍需补齐。旧 IPA 成功不能替代本轮验收，后续不得再次打包。

建议将上述三项一起修复，再成批运行相关回归及一次模拟器集成构建；若共享响应层改变影响广泛，再运行全量脚本。无源代码变化时无需为进度查询重复整套验证。

真实账号登录/退出、Apple TV 上的 Keychain 迁移、手机投屏、实际 CDN 排序及长时间播放仍未验收。报告不据此承诺真机行为。

补充结论：1、2、3 已修复并补齐最终代码回归与模拟器验证；真实账号及真机验收仍未完成，限制如上。
