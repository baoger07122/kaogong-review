# 笔记编辑返回与网页链接粘贴独立验证规格

## 目的与边界

基于发布候选 `91b6c9d294aa208da284c6cc9ff801eac8138bed`，将此前耗时且发生模拟器失联的两条笔记 UI 检查拆到相互独立的 macOS Actions job，取得可区分 App 行为、XCTest 输入动作和 runner 健康状态的证据。此验证 workflow 只监听专用分支 `codex/ipa-note-focused-validation`，仅有 `contents: read` 权限；不得创建 archive、导出 IPA、创建 Release、写入正式发布分支或触发正式发布 workflow。两项分别在全新 runner 与全新 iPad 模拟器执行，`fail-fast: false`，不运行任何其他测试。

## A. 已保存独立笔记的编辑、放弃与返回

- 入口：Debug iOS Simulator 测试启动参数创建隔离内存容器。夹具直接准备一条模拟错题以及一条已有标题为 `已保存标题` 的普通独立笔记，使验收从已有笔记阅读态开始，不在用例内创建无关题目或保存初始标题。
- 操作：打开该笔记；确认阅读标题和「已保存」状态；通过右上角菜单选「编辑笔记」；把标题改为唯一 `未保存标题-<短 ID>`，逐字断言新标题和「未保存」。点页面内返回按钮，等待放弃动作；若可见「继续编辑」就点它；若已确认是 iPad regular size class popover 且「继续编辑」不可见，则点击 popover 外页面左侧空白边距；先校验候选坐标在 popover 外，且没有覆盖按钮、输入框等交互控件。确认弹层关闭、编辑仍打开、草稿仍在且状态仍为「未保存」。在键盘显示和明确收起两种状态下各验证一次取消路径；最后重新点返回并执行真正的「放弃未保存的修改并返回」，重开相同记录 ID，断言标题仍是夹具保存值而非草稿，且默认处于阅读模式。
- 判定：任何点击未送达、标题/保存状态不符、放弃动作缺失、取消后草稿丢失或放弃后数据变更均使测试失败。失败时导出 xcresult；同时保存测试失败时截图、可访问性层级（若 XCTest 可读）、模拟器 boot 状态和相关统一日志摘要。不得以超时延长、跳过提示或仅看源码代替通过。

## B. 网页链接真实剪贴板粘贴

- 入口：现有空笔记错题 fixture 与正式内联编辑器。正文取得焦点且 iPad 软键盘显示时，键盘的 `inputAccessoryView` 提供水平格式栏。实际在此格式栏中滚动到「插入」并打开「网页链接」，进入 `native-web-link-address` 地址栏。
- 操作：仅在 `DEBUG && targetEnvironment(simulator)` 为现有格式栏 ScrollView 与插入菜单设置稳定 accessibility identifier；正式设备构建不包含这些测试定位标识；测试实际横向滚动附件栏到菜单控件可点击为止，不收起键盘、不把光标离开正文。进入地址栏后将固定完整 URL 写入系统 `UIPasteboard.general`，记录目标输入框选择状态和系统键盘状态；调用真实系统粘贴动作（Cmd+V 或可见的系统粘贴菜单），不得用 `typeText(URL)` 伪装粘贴。断言输入框值逐字等于完整 URL 后点「添加」，等待正文包含该链接，随后继续输入普通文字并确认正文仍在同一运行应用中可编辑。
- 判定与证据：若未输入完整 URL，检查 xcresult 的失败截图/无障碍快照、应用前后台状态、剪贴板值、输入框焦点及系统粘贴提示。只有证据证明 Cmd+V 被模拟器键盘层吞掉时，才可改用 UI 中真实的系统长按粘贴菜单；仍需断言剪贴板内容确实粘入。若焦点已在字段且系统真实粘贴成功但 App 未保存/插入链接，则根据证据修复 App。不得直接键入 URL。

## Workflow 与运行要求

- 文件：`.github/workflows/ios-note-focused-validation.yml`。
- 仅 `push.branches: [codex/ipa-note-focused-validation]` 且仅本 workflow、`native-ios/**`、`.github/actions/prepare-native-ios/**` 路径变化时运行；不配置 `workflow_dispatch`。
- 两个 job 独立且 `fail-fast: false`，各自 checkout 并确认 `HEAD == github.sha`，使用 `.github/actions/prepare-native-ios`，选用现有生产工作流的可用 iPad Simulator 选择规则及 `build-for-testing` 参数。每个 job 都使用自己的 runner、Simulator UDID、DerivedData 与唯一 `.xcresult` 路径。无标记的常规诊断提交运行两项；标题含 `[focused:discard]` 时只运行 A，含 `[focused:link]` 时只运行 B，以便新证据只重跑失败项。
- Job A 精确运行 `InlineNoteInteractionUITests/testIndependentSavedNoteEditCanDiscardWithoutSaving`；Job B 精确运行 `InlineNoteInteractionUITests/testPastingWebLinkReturnsToResponsiveInlineNote`。不执行表格、速算或其它 UI 测试。
- 失败时始终上传该 job 的 `.xcresult`（若生成）、截图和模拟器诊断文本；产物带 run ID 与短 SHA，保留期 14 天。每个测试设有有限 job/step timeout，超时仍记为失败并留下诊断。
- 开始验证前，检查 YAML 语法、分支和 paths 过滤、精确测试名称、workflow 中不存在 `archive`、`exportArchive`、`upload`、Release 或写分支步骤；检查 `git diff --check`。然后仅向专用验证分支推送一次触发。出现失败后按实际诊断修复，避免在相同失败原因下重复重跑。

## 正式发布门槛

两项测试均须在最终正式候选的精确 SHA 上通过。正式发布还需核对此前有效的同一源码检查与设备目标 archive，确保源码/版本输入匹配该 SHA；不把独立诊断分支或不同 SHA 的通过结果/IPA 冒充正式候选。只有在一轮完整正式 workflow 对应的 GitHub Release IPA 已上传并通过下载链接检查后才报告发布完成。实体 iPad 的键盘、导航和粘贴仍须单独记录为实机待验。

## 按控件实际布局修正测试

- A：该确认弹层保留原生 `Button("继续编辑", role: .cancel)`。在 iPad regular size class，SwiftUI 把 `confirmationDialog` 呈现为 popover，取消动作由点击弹层外实现，不显示标准取消按钮（Apple 文档：`https://developer.apple.com/documentation/swiftui/view/confirmationDialog(_:isPresented:titleVisibility:actions:)`）。测试先等待弹层和放弃动作；如果 `继续编辑` 可见就点击；否则需确认 `app.popovers.firstMatch` 存在，并点击弹层外页面左侧空白边距；先校验候选点位在 popover 外且未覆盖按钮、输入框等交互控件。确认 popover 消失、标题草稿和未保存状态保持，再重开弹层点「放弃未保存的修改并返回」。不可在 regular-size iPad 上硬性要求取消角色按钮存在。
- B：`NativeRichTextEditor.keyboardToolbar` 把水平滚动格式条与「收起键盘」控件一起放在 UITextView 的 `inputAccessoryView`。插入菜单在格式条尾端；测试要在正文仍聚焦、键盘仍显示时横向滚动这条格式栏到「插入」，再选「网页链接」。不得先收起键盘，因为那会移除这条附件栏。Accessibility identifier 仅在 `DEBUG && targetEnvironment(simulator)` 生效，不改变正式设备构建或交互行为。进入地址框后仍须用 UIPasteboard + Cmd+V 或系统 Paste 菜单并校验完整 URL。

## 首轮诊断及迭代

- 验证提交 `31ef846da6f62dcc6c454c455b8694efb2d5d6f0`（run `48531552139`）的两个编译 job 均成功，测试结果彼此独立。
- A job 的单项测试没有开始：`SpeedInteractionUITests-Runner` 在启动阶段报 `XCTDaemonErrorDomain Code=18: Timed out waiting for AX loaded notification`，xcresult 汇总为 runner 初始化失败，0 passed。这是 XCTest/模拟器启动证据，不能据此判定 App 返回确认逻辑有错。
- B job 在地址输入前失败。事件轨迹显示正文焦点仍在且键盘出现时，「插入」位于 `inputAccessoryView` 横向格式栏末端；先前的测试错误地收起键盘，使附件栏移除。该测试尚未测试剪贴板路径，也不支持判定 App 粘贴故障。旧建议“收起键盘再点插入”已撤销。
- 第二轮 B 用例（run `48536157577`，提交 `43e91dfc398d69d73878a2c07c8fc228e28dea3a`）确认 runner 正常启动，但测试误点软键盘 `Return` 并把它当成隐藏键盘，仍未进入链接地址框。同轮 A 在 Apple Silicon iPad Pro 13-inch 模拟器找到了「放弃未保存的修改并返回」，regular-width 下 popover 未显示 role-cancel 的「继续编辑」。Apple 文档说明取消可点击弹层外完成；保留 App 原生按钮。
- run `48543428744` / SHA `7ce90ba0924d6a160b670061521e62b6246807ad`：B 的 `testPastingWebLinkReturnsToResponsiveInlineNote` 通过，完成真实 UIPasteboard 粘贴并继续编辑；A 找到了放弃动作，但选取的状态文字并非弹层外可点目标，约 72 秒后在测试目标安全性断言失败。popover frame 为 `{{372.0, 62.0}, {288.0, 137.5}}`。失败定位为测试目标选错，未出现 App 放弃逻辑异常证据。
- 下一提交标题含 `[focused:discard]`，只启动 A。点击弹层外屏幕左侧空白边距前，检查点位在 popover 外且未覆盖可交互控件；B 保留其已通过 SHA、runner 与测试配置的记录，不重复运行。