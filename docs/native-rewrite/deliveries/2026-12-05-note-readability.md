# 2026-12-05 笔记排版交付记录

## 本轮范围

- 行测笔记列表卡片按实际内容增高，日期放在摘要后并左对齐。对应规格：`IMPLEMENTATION_SPEC_NOTE_CARD_READABILITY.md`。
- 错题笔记编辑、粘贴、预览及阅读共用更宽松的段落和表格间距，同时保留空段及既有内容格式。对应规格：`IMPLEMENTATION_SPEC_ERROR_NOTE_READING_SPACING.md`。
- 后续用户确认将资料分析套题一并纳入发布，和本记录中的两项笔记改动合并发布于 12.5.1 / Build 184，源码提交 `f11d9f5d70242350973871370ecfeea1379fe6dc`。

## 实现核对

- `LibraryRecordCard` 对笔记使用紧凑的内容驱动布局，摘要从已有正文快照提取；标题、摘要、数量关系信息和日期按规格排列。摘要处理不改变原 payload、详情正文、搜索内容或排序字段。
- 错题笔记显式编辑模式开启阅读间距策略；旧笔记读取时只在内存中排版。系统 HTML 表格粘贴、Markdown 和纯文本粘贴复用该策略；普通换行、软换行和空段仍走现有编辑器保存路径。表格继续使用现有附件及列宽适配。
- 策略用例覆盖普通段落、标题、列表、表格、引用、空段和来源间距上限；笔记快照用例核对表格边界及空段。列表快照用例核对首段摘要、跳过标题/表格占位、搜索字段和 payload 不变。

## 检查结果与限制

- 以最新发布分支 `4599bc7e5889ef4da83ff8fbcb5a4c1a7e8afa6f` 建立本地分支，`git apply --check` 通过后应用补丁。
- `git diff --check` 通过。
- 代码审查核对了显式错题笔记入口、粘贴处理、旧笔记阅读排版和响应式表格路径。
- 本 Windows 环境没有 `swiftc` 或 `xcodebuild`，本地未运行 XCTest。
- 发布 workflow [47470822881](https://github.com/baoger07122/kaogong-review/actions/runs/47470822881) 中，36 项选定 Library 模拟器测试零失败；笔记编辑聚焦 UI 用例 `testOneCharacterDoneAndTopAlignedEditor` 通过。领域检查、应用与聚焦测试编译通过；实体 iPad 尚未验收。
- 系统 RTF/HTML 粘贴、保存重开及 iPad 窄分屏仍需实际设备验收。IPA 已随 12.5.1 上传并确认可下载，详见 [`12.5.1-implementation.md`](12.5.1-implementation.md)。
