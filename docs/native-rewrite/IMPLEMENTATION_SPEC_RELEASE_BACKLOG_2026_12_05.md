# 2026 年 12 月 5 日待发布需求核对与合批

上一条发布指令的交接仅包含套卷复盘备注。GitHub 最新 Release 为 `native-v12.5.2`，版本 12.5.2／Build 185，源码 `d302647e34749be6529f966c630ae5e72165a597`，IPA 下载返回 HTTP 200。用户要求发布默认覆盖发出指令前所有已确认的待发布需求。

## 已在发布基线

| 需求 | 首次发布 | 核对依据 |
| --- | --- | --- |
| 资料分析单题与套题、五题共享材料、旧题归单题 | 12.5.1／184 | `f11d9f5`，套题源码与模拟器用例 |
| 笔记列表卡片按内容排版，收紧对齐留白，日期在左下 | 12.5.1／184 | `1bbe434`，笔记卡片与摘要实现 |
| 错题笔记粘贴与阅读间距的第一版 | 12.5.1／184 | `1bbe434`，后续收紧间距在下方单列 |
| 套卷备注普通行距、空行压缩、整改重点、旧 HTML 编辑和输入高度 | 12.5.2／185 | `d302647`，`ExamReviewNoteTests` 和发布记录 |

## 已有本地实现，待合批发布

| 需求 | 执行依据 |
| --- | --- |
| 错题属性命名，考点标签改为考点、错因标签改为错因、旧文字错因改为说明 | `IMPLEMENTATION_SPEC_LIBRARY_ATTRIBUTE_NAMES.md` |
| 错题卡片第一条标签和右侧题型同排、长标签在胶囊内折行 | `IMPLEMENTATION_SPEC_ERROR_CARD_HEADER_ALIGNMENT.md` |
| 笔记按科目和模块区分，白底原位编辑、自动保存并兼容旧笔记 | `IMPLEMENTATION_SPEC_LIBRARY_NOTE_MODULE_AND_DOCUMENT.md` |
| 题卡大小按模块及错题／笔记分别记忆 | `IMPLEMENTATION_SPEC_LIBRARY_SCOPED_CARD_SIZE.md` |
| 笔记标题微缩、按当前列表自动编号 | `IMPLEMENTATION_SPEC_NOTE_TITLE_SIZE_AND_NUMBERING.md` |
| 错题笔记格式光标、引用／标注间距、空引用图标与间隔、顶格、收紧普通段距、引用内换行和多行粘贴 | `IMPLEMENTATION_SPEC_NOTE_FORMAT_RETURN_AND_QUOTE_SPACING.md`、`IMPLEMENTATION_SPEC_NOTE_QUOTE_MULTILINE_AND_TIGHTER_SPACING.md`、`IMPLEMENTATION_SPEC_NOTE_QUOTE_MARKER_AND_ALIGNMENT.md` |
| 申论保留第一种固定纸面、原生文字清晰度、文字纸面默认 120% 和涂鸦响应 | `IMPLEMENTATION_SPEC_SHENLUN_SINGLE_READER_AND_INK.md` |

引用的键盘行为按最后确认的规格执行。Enter 结束引用。Shift+Enter 和触屏菜单在同一个引用内另起一行；列表等格式既有的退出方式按其规格验收。用户已复测的双 Enter 退出正常，不当作待修回归。正文最终采用后一份段距规格。申论仅保留用户最后确认的第一种样式。

## 合并及验收

1. 从 12.5.2 的最新发布分支开始整合已确认的缺项。对照现有工作区的实现和各份规格。处理新基线对同一文件的后续改动时，以各功能最新确认的行为为依据，逐项复核已发布的套题、笔记卡片和套卷备注。
2. 核对旧备份字段、标签引用和星标。用同时有考点、错因、说明的旧错题验收文案及编辑分流。测试短标签同排和长标签折行，查看窄分屏。
3. 核对笔记跨模块筛选、原位自动保存、标题编号和卡片大小记忆。用外接键盘、触屏菜单和多行粘贴验证引用，并覆盖保存重开、原有列表退出和富文本附件。
4. 申论以最小交互用例检查固定纸面与新笔迹链路，验证翻页、切图层和重开。实体 iPad 清晰度、笔延迟及软件键盘手感按实际验证结果记录。
5. 以本清单逐项核对发布候选源码后集中触发 IPA。已发布条目注明继承的版本。待发条目齐备且必要检查通过后进入同一次发布。Release 的 IPA 可下载后记录版本、Build、SHA、运行链接及待实机项目。
