# 11.30.1 内联笔记 UI 测试启动稳定性规格

## 范围

本轮只调整 `InlineNoteInteractionUITests` 的测试启动与页面定位，不改变应用生产代码、数据模型或用户流程。上一次发布运行中，内联笔记测试在打开错题库后未能在等待窗口内找到「新增错题」，导致测试在进入保存与笔记编辑之前失败；另一条新建错题后进入详情并完成笔记编辑的用例已经通过。

## 目标行为

- 测试通过稳定的 accessibility identifier 定位错题库入口、错题类型和新增按钮，不依赖动态可见文字或列表中的首个元素。
- 模拟器冷启动和前一用例退出较慢时，测试在合理上限内等待应用及页面完成，不把启动延迟误判为功能失败。
- 每个测试仍使用独立的应用进程边界；不复用前一测试的导航状态或数据。

## 实现落点

- `native-ios/Tests/UI/InlineNoteInteractionUITests.swift` 的 `openQuestionWithEmptyNote()`。
- 使用既有的 `root-tab-library`、`library-kind-错题`、`library-add-record` 和 `library-error-question` 标识；必要时只将错题类型切换到选中状态。
- 延长仅限页面入口和新增按钮的等待窗口，并保留原有保存后「点击添加错题笔记」断言。

## 边界与不变项

- 不修改 `LibraryRecordRepository`、详情导航或保存逻辑；新建记录能被详情查询验证仍由 `LibraryErrorEditAndNoteTests` 覆盖。
- 不隐藏或跳过内联笔记表格、退格和光标测试；它们必须真正进入详情页后再执行。
- 真正的页面缺失、按钮不可点击或保存失败仍应让测试失败，不能用无条件睡眠或忽略错误掩盖。

## 验收步骤

1. 运行发布工作流的 library focused simulator scope。
2. 确认 `testOneCharacterDoneAndTopAlignedEditor` 继续通过，且新建错题后详情可见。
3. 确认退格、表格方向键和单击光标用例不再因找不到「新增错题」而在前置步骤失败；若仍失败，记录具体的页面元素或启动日志。
