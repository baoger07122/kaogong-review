# 笔记编辑返回与网页链接粘贴独立验证规格

## 目的与边界

基于发布候选 `91b6c9d294aa208da284c6cc9ff801eac8138bed`，将此前耗时且发生模拟器失联的两条笔记 UI 检查拆到相互独立的 macOS Actions job，取得可区分 App 行为、XCTest 输入动作和 runner 健康状态的证据。此验证 workflow 只监听专用分支 `codex/ipa-note-focused-validation`，仅有 `contents: read` 权限；不得创建 archive、导出 IPA、创建 Release、写入正式发布分支或触发正式发布 workflow。两项分别在全新 runner 与全新 iPad 模拟器执行，`fail-fast: false`，不运行任何其他测试。

## A. 已保存独立笔记的编辑、放弃与返回

- 入口：Debug iOS Simulator 测试启动参数创建隔离内存容器。夹具直接准备一条模拟错题以及一条已有标题为 `已保存标题` 的普通独立笔记，使验收从已有笔记阅读态开始，不在用例内创建无关题目或保存初始标题。
- 操作：打开该笔记；确认阅读标题和「已保存」状态；通过右上角菜单选「编辑笔记」；记录键盘可见状态并把标题改为唯一 `未保存标题-<短 ID>`；逐字断言新标题和「未保存」。点页面内返回按钮，断言“放弃未保存的修改并返回”及“继续编辑”两个动作均可访问；选择继续编辑并确认草稿仍在、仍未保存；隐藏键盘后再点返回，重复确认仍可出现；选择放弃；重开相同记录 ID，断言标题仍是夹具保存值而非草稿，且默认处于阅读模式。
- 判定：任何点击未送达、标题/保存状态不符、确认按钮缺失、取消后草稿丢失或放弃后数据变更均使测试失败。失败时导出 xcresult；同时保存测试失败时截图、可访问性层级（若 XCTest 可读）、模拟器 boot 状态和相关统一日志摘要。不得以超时延长、跳过提示或仅看源码代替通过。

## B. 网页链接真实剪贴板粘贴

- 入口：现有空笔记错题 fixture 与正式内联编辑器。实际点「插入」→「网页链接」，进入 `native-web-link-address` 地址栏。
- 操作：先将固定完整 URL 写入系统 `UIPasteboard.general`，记录目标输入框已取得焦点；调用真实系统粘贴动作（Cmd+V 或可见的系统粘贴菜单），不得用 `typeText(URL)` 伪装粘贴。断言输入框值逐字等于完整 URL 后点「添加」，等待正文包含该链接，随后继续输入普通文字并确认正文仍在同一运行应用中可编辑。
- 判定与证据：若未输入完整 URL，检查 xcresult 的失败截图/无障碍快照、应用前后台状态、剪贴板值、输入框焦点及系统粘贴提示。只有证据证明 Cmd+V 被模拟器键盘层吞掉时，才可改用 UI 中真实的系统长按粘贴菜单；仍需断言剪贴板内容确实粘入。若焦点已在字段且系统真实粘贴成功但 App 未保存/插入链接，则根据证据修复 App。不得直接键入 URL。

## Workflow 与运行要求

- 文件：`.github/workflows/ios-note-focused-validation.yml`。
- 仅 `push.branches: [codex/ipa-note-focused-validation]` 且仅本 workflow、`native-ios/**`、`.github/actions/prepare-native-ios/**` 路径变化时运行；不配置 `workflow_dispatch`。
- 两个 job 独立且 `fail-fast: false`，各自 checkout 并确认 `HEAD == github.sha`，使用 `.github/actions/prepare-native-ios`，选用现有生产工作流的可用 iPad Simulator 选择规则及 `build-for-testing` 参数。每个 job 都使用自己的 runner、Simulator UDID、DerivedData 与唯一 `.xcresult` 路径。
- Job A 精确运行 `InlineNoteInteractionUITests/testIndependentSavedNoteEditCanDiscardWithoutSaving`；Job B 精确运行 `InlineNoteInteractionUITests/testPastingWebLinkReturnsToResponsiveInlineNote`。不执行表格、速算或其它 UI 测试。
- 失败时始终上传该 job 的 `.xcresult`（若生成）、截图和模拟器诊断文本；产物带 run ID 与短 SHA，保留期 14 天。每个测试设有有限 job/step timeout，超时仍记为失败并留下诊断。
- 开始验证前，检查 YAML 语法、分支和 paths 过滤、精确测试名称、workflow 中不存在 `archive`、`exportArchive`、`upload`、Release 或写分支步骤；检查 `git diff --check`。然后仅向专用验证分支推送一次触发。出现失败后按实际诊断修复，避免在相同失败原因下重复重跑。

## 正式发布门槛

两项测试均须在最终正式候选的精确 SHA 上通过。正式发布还需核对此前有效的同一源码检查与设备目标 archive，确保源码/版本输入匹配该 SHA；不把独立诊断分支或不同 SHA 的通过结果/IPA 冒充正式候选。只有在一轮完整正式 workflow 对应的 GitHub Release IPA 已上传并通过下载链接检查后才报告发布完成。实体 iPad 的键盘、导航和粘贴仍须单独记录为实机待验。

## 首轮诊断及迭代

- 验证提交 `31ef846da6f62dcc6c454c455b8694efb2d5d6f0`（run `48531552139`）的两个编译 job 均成功，测试结果彼此独立。
- A job 的单项测试没有开始：`SpeedInteractionUITests-Runner` 在启动阶段报 `XCTDaemonErrorDomain Code=18: Timed out waiting for AX loaded notification`，xcresult 汇总为 runner 初始化失败，0 passed。此为 XCTest/模拟器基础设施证据，不能据此判定 App 返回确认逻辑有错。下一次改用 GitHub macOS 15 Apple Silicon runner，仍只跑 A。
- B job 真正启动单项测试，但在地址输入前失败。事件轨迹显示输入正文后点「插入」时，该按钮位于屏幕下缘且不可点击。该测试准备步骤未先收起软键盘，尚未测试剪贴板路径，也不支持判定 App 粘贴故障。修正测试顺序：先收起并断言键盘关闭、确认「插入」可点，再走真实剪贴板粘贴/Cmd+V 与 UIKit 长按粘贴回退。
- 将结果记录为本轮测试夹具问题和一次 runner 初始化问题；不修改产品编辑逻辑。新一轮只运行上述两个独立用例，仍上传 xcresult 与 runner/simulator 诊断。
- 第二轮 B 用例（run `48536157577`，提交 `43e91dfc398d69d73878a2c07c8fc228e28dea3a`）确认测试 runner 正常启动，且新加的键盘收起前置断言触发。XCTest 轨迹显示辅助方法点击了软键盘 `Return` 键，但它在多行正文输入中仍保留键盘，因此不应把 Return 当作收起键盘。下一轮将只认可明确标为「隐藏/收起键盘」的系统控件，再用交互下滑收起；继续在粘贴前断言键盘不可见。此轮仍未到达链接地址输入框，不构成 App 剪贴板功能失败。
- 同轮 A 用 Apple Silicon runner 正常启动 iPad Pro 13-inch 模拟器并执行了测试。首次返回后在 82 秒已观察到「放弃未保存的修改并返回」，随后立即查询「继续编辑」的 `.exists` 为 false；该检查没有等待控件进入 accessibility tree。因为产品 `confirmationDialog` 已明确声明两个按钮，当前仍无法区分展示动画/快照时序与实际缺少第二动作。下一轮对第二按钮做有限 `waitForExistence`，若仍不存在，先保存当时屏幕截图与完整 accessibility tree，再决定是否改 App。
