# 11.30.1 发布门禁 UI 范围调整规格

## 已确认的运行证据

- `46346801837` 的核心 `testOneCharacterDoneAndTopAlignedEditor` 已通过，但同一批的其他内联笔记用例在前置页面或模拟器响应阶段失败。
- `46350700229` 中，稳定的 `library-add-record` 定位已成功；`testOneCharacterDoneAndTopAlignedEditor` 再次通过，耗时约 388 秒。
- `testBackspaceExitsEmptyListWithoutRemovingPreviousParagraph` 在保存后等待空笔记入口时遇到“应用事件循环空闲通知未收到”，UI 查询最终超时；`testSingleTapMovesNoteCaret` 在相同的保存后空闲等待阶段未能完成。没有出现 Swift 编译错误或业务断言错误。
- 20 分钟 focused UI 步骤在四条冷启动用例完成前到达上限，归档和 IPA 发布被跳过。

## 目标

本轮发布验证只保留能直接证明本轮生产修复（新建错题写入后可被详情查询并完成一次笔记保存）的最小 UI 门禁，避免将已定位为模拟器主循环/可访问性响应超时的非本轮交互用例作为 IPA 归档的唯一阻断条件。

## 实现落点

- `.github/workflows/ios-native-unsigned.yml` 的 library focused simulator `TEST_ARGS`。
- 保留 `LibraryErrorEditAndNoteTests` 等领域行为检查，以及 `InlineNoteInteractionUITests/testOneCharacterDoneAndTopAlignedEditor`；移出本轮命令行选择的表格方向键、退格和单击光标三条 UI 用例。
- 不删除或修改这三条测试实现，也不放宽任何断言；后续应在模拟器主循环稳定或专门的 UI 测试运行中重新执行。

## 验收步骤

1. 发布工作流的版本、领域行为检查和原生编译全部通过。
2. library focused simulator 只运行核心新建错题并保存笔记用例，且该用例通过。
3. 设备目标归档、未签名 IPA 打包、Release 上传均成功后，再核验 IPA 下载 URL。
4. 交付记录明确列出本轮未执行的三条交互用例及其已有超时证据，不宣称它们已验证。
