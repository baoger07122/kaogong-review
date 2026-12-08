# 2026 年 12 月 8 日原生 App 发布范围

## 已发布基线

- GitHub 最新原生 Release 为 12.7.1／Build 187，源码 `eca90feb8da617745b7c265c16f867fa34ee4916`。工作区的远端跟踪分支 `origin/codex/ios-native-rewrite` 为 `e085036`，在已发布源码之上另有交付记录。启动发布前获取远端最新分支与版本。已确认 IPA 资产状态为 uploaded，下载地址跟随重定向后返回 HTTP 200。
- 继承 12.5.1 的资料分析套题、笔记卡片及首版段距，12.5.2 的套卷备注，12.5.3 的属性命名、跨模块笔记、卡片大小、标题编号、引用换行及申论固定纸面。继承 12.7.1 的常识知识首页入口、首页便签编辑器、错题卡题型同排及星标。根据发布分支现有交付记录核对源码。
- 常识网页底部格式栏已在 Sites 第 12 版独立上线，使用原站和现有权限。iPad 的 App 接入随本轮发布。浏览器粘贴错题链接和原生本地题库的多选选择器各按自己的实现规格验收。

## 本轮待发的三项原生改动

| 改动 | 执行依据 | 旧版差异与本地来源 |
| --- | --- | --- |
| 常识文件打开后隐藏外层 App 导航，返回常识文件库或加载失败恢复原生导航 | [独立文档](IMPLEMENTATION_SPEC_COMMON_KNOWLEDGE_FULL_DOCUMENT.md) | 12.7.1 已有首页入口。采用 `native-ios/Sources/Features/Home/CommonKnowledgeView.swift` 中的同源主框架文档状态桥接、导航联动和恢复。 |
| 普通笔记改成点「完成」手动保存 | [手动保存](IMPLEMENTATION_SPEC_LIBRARY_NOTE_MANUAL_SAVE.md) | 替换 12.5.3 的自动保存。采用 `LibraryNoteDocumentView.swift`，保留 `InlineNoteInteractionUITests.testIndependentNoteSavesOnlyWhenDoneIsTapped`。 |
| 普通笔记和错题笔记共用错题链接，表格同格可插入多条 | [原生错题链接](IMPLEMENTATION_SPEC_NATIVE_NOTE_WRONG_QUESTION_LINKS.md) | 合并 `RootTabView.swift`、`LibraryRecordDetailView.swift` 的路由与复制入口，`NativeRichTextEditor.swift`、`NativeRichTextFallbackParser.swift`、`NativeRichTextTableModel.swift` 以及新增的 `RichTextWrongQuestionLinkPicker.swift`。加入 `testWrongQuestionLinksSurviveTableCodingAndStructuralEdits`。 |

## 合并、检查及发布

1. 从最新远端发布分支做隔离整合。当前功能工作区基线较旧，包含许多同名未跟踪文件和旧测试。按上表逐项移植，保留远端较新的套题/选项图片界面、套卷视图类型名、CI 脚本、XCTest 层级定位及申论预载画布测试。当前工作区的 `git diff` 会将部分未跟踪文件显示为相对远端删除，不能把整份差异当作发布补丁。
2. 在发布前做次序、范围、版本和空白检查。由最新远端工作流按改动选择原生编译、Library 模型测试及最小相关 UI 用例。确保运行新加的手动保存用例，保留原有保存与导航断言。iPad 上的 WebKit 顶栏和链接点击回跳标记为待实机，不能用源码通过代替交互验收。
3. 在一次推送中触发发布分支的 IPA workflow。按最新远端版本递增版本及 Build。记录候选 SHA、版本、Build、workflow run ID，并确认对应 GitHub Release 的 IPA 已上传且可下载。启用日志证据驱动的故障判断，保留失败断言，不同时自动触发和手动触发。

已发送至「考公软件｜LUNA 代码执行与发布」，由 Luna 从最新发布分支整合、验证并发布。Windows 本地确认发布范围、源码路径与工作区差异，Xcode 编译、IPA 上传及 iPad 交互仍需核验。
