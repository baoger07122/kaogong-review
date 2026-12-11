# 2026-12-11 笔记改动发布范围

核对基线为 GitHub 正式版 `native-v12.11.1` / Build 197，源码 `e1c04ad725a7acd1582338cc2a802df8c47385db`，正式发布分支当前为 `8237817b46a4721cd9a505a1f78afc8e0208ca0d`。候选功能源码为 `8e139c8fdc0489e5abdfa714e0fea1e8af61f832`，继承基线中的笔记原位表格编辑和阅读渲染、手动保存、速算剔除及结果页历史优化。

| 已确认项目 | 实现规格 | 功能提交 |
| --- | --- | --- |
| 表格 Shift 选区、Delete 清除及单元格加粗和编号 | [单元格选择与格式](IMPLEMENTATION_SPEC_TABLE_CELL_SELECTION_AND_FORMAT.md) | `95cba6bb` |
| 笔记删除菜单沿用错题删除图标 | [删除笔记图标](IMPLEMENTATION_SPEC_NOTE_DELETE_ICON.md) | `551099cf` |
| 全横屏笔记正文宽度调整 | [横屏笔记](IMPLEMENTATION_SPEC_NOTE_LANDSCAPE_WIDTH.md) | `ad8c26ed` |
| 正文与表格工具栏按内容宽度居中 | [居中编辑工具栏](IMPLEMENTATION_SPEC_CENTERED_EDITING_TOOLBARS.md) | `4e061847` |
| 插入链接短标题和正文整表剪贴 | [短标题](IMPLEMENTATION_SPEC_SHORT_WRONG_QUESTION_LINK_LABELS.md)、[整表剪贴](IMPLEMENTATION_SPEC_NOTE_TABLE_CLIPBOARD_AND_LINK_LABELS.md)。后者用 14 字替换前者的 18 字 | `3f8145b8`、`bdd70210` |
| 表格多格及整表选区复制、剪切和粘贴 | [矩形选区剪贴](IMPLEMENTATION_SPEC_TABLE_RANGE_CLIPBOARD.md) | `28328a87` |
| 普通笔记底部页签、新增、改名和统一手动保存 | [笔记多页面](IMPLEMENTATION_SPEC_LIBRARY_NOTE_PAGES.md) | `a133f588` |
| 错题链接居中弹窗、共享词语库字号与行高、科目与模块筛选、选中分组 | [错题链接弹窗](IMPLEMENTATION_SPEC_CENTERED_WRONG_QUESTION_LINK_PICKER.md) | `8e139c8f` |

- 本轮本地候选通过 Git 差异检查和现有富文本工具栏静态检查。Swift 语法解析见各项规格。原生 Apple 编译和 iPad 交互待验证。
- 日常发布跳过模拟器。当前 `ios-native-unsigned.yml` 的 `run_simulator_tests` 默认 false，自动 push 路径的模拟器步骤受同一开关约束。保留受影响的非模拟器检查、设备归档、打包及发布验证。
- 核对线上基线和候选后，在独立发布 worktree 更新合法版本和 Build，使用一次发布触发。已有自动推送触发时，无需再发起手动运行。失败先查该次运行的失败步骤和日志。
- 记录最终 SHA、版本／Build、workflow run ID、归档及 Release。确认该 Release 下的新 IPA 资产存在且下载链接可访问，随后在 Luna 发布对话交付。iPad 实机行为单独列为待确认。
