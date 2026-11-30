# 11.28.2 错题保存持久化与详情进入修复

## 入口与现有行为

- 入口：题库页「新增错题」或错题详情编辑，复用 `LibraryRecordEditorView` 和 `LibraryRecordRepository.save`。
- 当前实现先在 `ModelContext.transaction` 内插入或替换 `StoredRecord`，但事务结束后没有显式调用 `ModelContext.save()`。
- 新建错题保存完成后，`LibraryView` 会把当前编辑路由替换为详情路由；详情依赖同一查询上下文刷新出刚保存的记录。
- 11.28.2 聚焦 UI 用例在点击保存后出现长时间 idle 等待，且详情中的「点击添加错题笔记」未出现；这不是笔记内容断言本身，而是保存后的记录刷新/详情进入没有完成。

## 目标行为

- 新建和编辑错题在事务成功后立即持久化到 SwiftData，并让同一查询上下文可见。
- 保存成功后详情路由能加载同一记录，空笔记显示「点击添加错题笔记」；已有错题编辑仍保留版本与原始载荷校验。
- 保存失败时不报告成功，不覆盖原始记录；保留现有关联同步、错题详情交接缓存和错误提示。

## 实现落点

- 在 `LibraryRecordRepository.save` 的事务完成后恢复显式 `context.save()`，并保留性能埋点。
- 在 `LibraryErrorEditAndNoteTests` 增加新建记录的独立 `ModelContext` 回读断言，验证写入确实落盘，而不是仅在当前内存上下文中可见。
- 不改变路由结构、载荷格式、笔记编辑器或其他集合的字段映射。

## 边界与验收

- 既有记录的原始载荷和 `updatedAt` 并发保护仍生效；关联关系和标签事务继续一次提交。
- 新建错题保存后打开详情，空笔记占位符可见；详情中输入一字并点「完成」后显示「已保存」且详情标题仍存在。
- 运行 `LibraryErrorEditAndNoteTests` 与聚焦 `InlineNoteInteractionUITests`；Windows 仅做静态检查，Xcode 归档和模拟器结果以 GitHub Actions 为准。
