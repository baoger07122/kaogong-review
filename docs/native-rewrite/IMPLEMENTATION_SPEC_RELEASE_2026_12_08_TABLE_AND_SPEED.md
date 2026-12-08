# 2026 年 12 月 8 日原生发布交接

## 已发布基线

- 已核实最新 GitHub Release 为 `native-v12.8.1`，12.8.1／Build 188，源码 `56c407b4725e864b11bcd7f22117d5cfd4d8afbf`，运行 `47986677931`，IPA 状态为 uploaded。发布分支当前为 `8decadfe292410dbb1419678c9ed03ba3127208d`，含交付记录和下载索引。发布前再核实远端分支。
- 继承 [12.8.1 交付记录](deliveries/12.8.1-implementation.md) 里的常识文档导航、普通笔记手动「完成」与原生错题链接。继承此前已发布的资料分析套题、卡片布局、备注、错题属性命名、笔记模块及编号、引用格式、申论纸面和涂鸦、本地首页入口及便签编辑。

## 全部待发布改动

| 项目 | 实现规格 | 候选源码与检查 |
| --- | --- | --- |
| 速算结果页按完整算式逐题剔除，可撤回，后续训练、竞速及复练应用 | [速算逐题剔除](IMPLEMENTATION_SPEC_SPEED_EXCLUSIONS_AND_NOTE_COLUMN_WIDTH.md) | `Features/Speed` 的四个改动文件及相应速算行为测试。保留历史答题结果。 |
| 按内容分配列宽，并允许表格内横滑、逐列加宽或缩窄、恢复自动 | [表格横滑与列宽](IMPLEMENTATION_SPEC_NATIVE_TABLE_COLUMN_WIDTH_AND_SCROLL.md) | `NativeRichTextTableModel.swift`、`NativeRichTextEditor.swift` 及 `NativeRichTextNoteBehavior.swift`。本规格替换上一份规格中要求所有列挤入窗口的布局。保持短列紧凑、正文换行、手动值随列保存。 |
| 选中、复制、剪切、粘贴整格，按方向插入行列 | [整格操作与插入方向](IMPLEMENTATION_SPEC_NATIVE_TABLE_CELL_ACTIONS.md) | 同一原生表格编辑器及模型，携带文字、加粗和错题链接。核对宽度与单元格的行列迁移可以并存。 |
| 添加链接后粘贴卡住或退出 | [链接粘贴稳定性](IMPLEMENTATION_SPEC_NATIVE_NOTE_LINK_PASTE_STABILITY.md) | 合并 `NativeRichTextEditor.swift`、`NativeRichTextFallbackParser.swift`、`RichTextWrongQuestionLinkPicker.swift` 的本轮改动。核对 `testPastingWebLinkReturnsToResponsiveInlineNote` 与有限 ID 的粘贴校验。实机异常退出根因仍未确认。 |
| 笔记类型新增、删除后在编辑和列表中生效 | [笔记类型应用](IMPLEMENTATION_SPEC_NATIVE_NOTE_TYPES_APPLICATION.md) | 编辑、列表、卡片及 `NoteTypeRepository` 共用同科目／模块目录。补齐索引、字段持久化和 `LibraryErrorEditAndNoteTests` 的两项回归。 |
| 错题详情更多菜单文案改为「复制链接」 | [复制菜单文案](IMPLEMENTATION_SPEC_NATIVE_NOTE_WRONG_QUESTION_LINKS.md#复制菜单文案调整) | `LibraryRecordDetailView.swift` 的站内链接操作。 |

## 发布执行

1. 从最新发布分支在 Luna 的工作区整合，当前功能工作区仅作为实现来源。保留已发布的 `PreparedContent`、较新的导航与测试定位、资源检查和 CI 选择脚本。功能工作区旧基线的未跟踪文件会在直接对比中呈现为删除，逐项按规格移植，并对照实际源码。
2. 检查全部六项齐备后，按仓库现行规划执行相关领域检查、编译、链接和表格键盘交互对应的最小模拟器验证，并检查速算与笔记类型。当前 Windows 仅完成静态检查。横滑手势、滚动后的链接命中和外接键盘待实机验证。
3. 核对远端版本后递增版本与 Build。一次推送到发布分支触发 IPA 流程，跟踪该 SHA 的运行。失败先按实际日志定位和修复。完成时验证上传的同版本 IPA 可下载并记录版本、Build、SHA、运行链接、Release 及待实机事项。

### 候选 CI 修复记录

- 首个候选 `c7334e2` 的设备归档与编译失败，已在后续提交恢复表格链接范围映射、编辑器主体和内联输入状态；修复候选 `e7f3854` 的设备归档成功。
- `e7f3854` 的聚焦 Library 测试有三项真实断言失败：旧笔记 `tag` 字段未进入索引、引用回退解析未接受合法站内错题链接、HTML 引用未在显示文本中稳定定位。修复分别纳入旧笔记索引兼容回读、受校验的 `kaogong-review` 链接解析、引用段落来源匹配与 14 pt 首行/续行缩进。
- `b3a5ac5` 修复后前两项测试通过。剩余引用测试定位到共享 `applyBlock(.quote)` 会把新解析的 14 pt 缩进清零；最终修正统一在引用块应用时设置缩进。需以新 CI 测试结果为准。
- `0e1cb0c` 的全部 43 条 Library 模型测试通过。聚焦编辑 UI 步骤在 15 分钟 workflow 上限超时：日志记录第一条测试运行 365.403 秒，第二条开始后被总上限截断，第三条未运行。保留三项用例，将该步骤上限据此调整为 25 分钟；新运行需完整通过三项才可发布。
- `413b197` 已通过 43 条 Library 模型测试、设备归档和 IPA 打包；聚焦 UI 的前两条通过，链接粘贴用例在检查正文值时失败。Actions 详细日志显示测试查询到的 `library-inline-note-editor` 是 SwiftUI 容器（XCUI 类型 `Other`），此前没有给承载正文的 `UITextView` 设置该标识，辅助函数因而退回查询容器，不能据此证明正文没有插入链接。修正为将相同标识直接传给实际 `UITextView`，并让 UI 辅助函数只查询 `app.textViews`；新候选必须重新验证 URL 正文回写及回到正文继续输入。
- `2c55751` 的重验证在编译阶段遇到 `LibraryInlineNoteView.body` 类型检查超时（非链接测试失败）。将富文本编辑器构造提取到 `inlineNoteTextEditor` 子视图，并保持正文 `UITextView` 的显式无障碍标识。该构建中设备归档继续成功，但验证 job 未进入 XCTest；后续候选必须重新编译并完整执行聚焦编辑器 UI 用例。
- 这些修复仍需在新候选 CI 中重新运行对应的 Library 模型和 UI 测试；源码差异检查不能替代其运行结果。

### 12.8.2 最终发布结果

- 发布源码 `f0988943c48b5722508808102f48453e8f573260`，12.8.2／Build 189，Actions run [48076921195](https://github.com/baoger07122/kaogong-review/actions/runs/48076921195) 全部成功。发布后工作流生成 [12.8.2 交付记录](deliveries/12.8.2.md) 和 `downloads/native/latest.json`。
- 影响范围领域检查、速算行为检查、选定模拟器检查、应用及聚焦测试编译、设备目标归档、dSYM 与资源验证、IPA 打包和 Release 上传均通过。三个聚焦 Library UI 用例均通过，其中网页链接粘贴后回到正文并继续编辑用时 165.757 秒。
- Release `native-v12.8.2` 的 IPA 资产状态为 uploaded，大小 7,508,846 字节。下载 URL HEAD 请求经 GitHub 302 跳转后最终 HTTP 200；验证未下载 IPA 内容。
- 待实体 iPad 确认：横向表格滚动和调列、外接键盘行列导航、较长格式内容整格粘贴与方向插入、真实设备链接粘贴及异常退出场景、恢复备份后的笔记类型作用域和筛选、详情菜单最终文案。
