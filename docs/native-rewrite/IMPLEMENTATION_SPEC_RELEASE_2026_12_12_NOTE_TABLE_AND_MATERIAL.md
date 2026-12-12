# 笔记表格与资料分析材料发布 · 2026-12-12

本轮合并发布五项确认改动，以已经完成本地检查的源码 `785c7fd4780d53f333a397a4dd63156dfd137752` 为功能基线。

## 发布清单

| 需求 | 对应提交 | 实现与验收依据 |
| --- | --- | --- |
| 分屏底栏，页签贴底，新增按钮固定，表格工具位于上方居中 | `c7cfa853`、`785c7fd4` | [分屏底栏与表格键盘](IMPLEMENTATION_SPEC_NOTE_SPLIT_DOCK_AND_TABLE_KEYS.md)、[底部页签与单元格工具栏](IMPLEMENTATION_SPEC_NOTE_PAGE_DOCK_AND_CELL_TOOLBAR.md) |
| 表格文字编辑和 Esc 单元格选择模式 | `785c7fd4` | [分屏底栏与表格键盘](IMPLEMENTATION_SPEC_NOTE_SPLIT_DOCK_AND_TABLE_KEYS.md) |
| 表格自动序号，四种样式及跳过首行、单行 | `490212d8` | [自动序号与材料缩进](IMPLEMENTATION_SPEC_NOTE_AUTO_NUMBERING_AND_MATERIAL_INDENT.md) |
| 外部整行粘贴到现有单元格 | `8e583375` | [表格从外部粘贴单行](IMPLEMENTATION_SPEC_NOTE_TABLE_SINGLE_ROW_PASTE.md) |
| 资料分析材料沿用申论首行缩进 | `490212d8` | [自动序号与材料缩进](IMPLEMENTATION_SPEC_NOTE_AUTO_NUMBERING_AND_MATERIAL_INDENT.md) |
| 前轮确认且尚未入 IPA 的长按页签排序 | `f29f26ca` | [笔记页面排序](IMPLEMENTATION_SPEC_NOTE_PAGE_ORDER.md) |
| 前轮确认且尚未入 IPA 的删除、修改后滚动位置保持 | `f87332ef` | [笔记编辑滚动位置](IMPLEMENTATION_SPEC_NOTE_EDIT_SCROLL_POSITION.md) |

## 基线与触发

- GitHub 最新正式 IPA 为 `native-v12.11.2`，Build 198，发布源码 `8b17b1e5271e3484f867654f7854041e5f6b2c4b`。发布分支 `codex/ios-native-rewrite` 已有后续发布记录，核对时的分支头为 `0a88622cbdd1ffd2586bfbfc66c5b54db6f7d85e`。上轮交接的运行在推送前中断。
- 保留上述正式版基线，以及表格在位编辑、页签顺序和滚动位置相关提交。以此次确认的分屏稿与键盘规格作为当前底栏布局和按键行为依据。自动序号、行粘贴和首行缩进均是此次 IPA 新增，附带的行为用例待发布验证 job 执行。
- 推送前再次核对远端分支、Release、版本和 Build，优先使用尚未占用的 12.12.1 / Build 199。复用当前 `ios-native-unsigned.yml`。发布分支的原生源码或版本变更推送会自动触发工作流，只触发一次。保持 `run_simulator_tests` 为关，已存在的校验和 iOS 真机目标编译归档仍需通过。
- 记录发布源码 SHA、版本、Build、workflow run ID。跟踪该运行。失败时先查该任务日志并区分编译错误、行为断言与环境问题。只有在能说明原因时才验证或重试受影响任务。
- 发布完成需要核对指定 Release 的 IPA 资产、版本和可下载性，并在交付记录列出 iPad 实机待验收项。iPad 验收以外接键盘、分屏宽度和实际粘贴交互为准。发布交付使用固定 Release 页面，不下载整个 IPA 到本机。
