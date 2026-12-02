# Native 12.2.1 library editor responsiveness release

## Baseline and release

- Release baseline: `b2153cf`, which records the verified 12.1.4 simulator results.
- Asia/Shanghai date: 2026-12-02. Target version: `12.2.1`, build `179`.
- Include only this batch's six reviewed implementation specs and the linked-notes/tag-stars prototype, plus their implementation and focused behavior tests.

## Included behavior

- Relation picker input remains responsive while filtering candidates and supports the agreed keyboard selection flow.
- Error detail gives the question title clear hierarchy and preserves the configured display type.
- Rich-text table actions follow the specified order and remain accessible in narrow layouts.
- Ordinary note tables use the agreed compact style; pasted text preserves intentional blank lines and paragraph boundaries.
- Error details show related notes and allow tag stars to be managed and persisted using the approved prototype.
- Card-mode note timestamps appear at the lower left, table bottom borders remain visible, and error editing opens, saves, and returns responsively.

## Required checks

- Run `git diff --check` and native domain behavior checks for relation-candidate filtering, tags, table parsing, and paste line preservation.
- CI should run the affected `LibraryErrorEditAndNoteTests`, `InlineNoteInteractionUITests`, and rich-text paste behavior checks, then compile the device target, archive, package, and publish the IPA.
- Confirm that the related-note/tag-star UI matches the checked-in prototype and that existing relation/tag payloads remain readable.
- iPad keyboard responsiveness, table editing/paste, tag-star interaction, and error-detail return responsiveness remain device acceptance items.

## CI integration correction

Run `46842334244` stopped in `Run native domain behavior checks`: `NativeRichTextPasteBehavior.swift` called `NativeRichTextFallbackParser`, but the standalone `swiftc` command omitted `NativeRichTextFallbackParser.swift`. Add that existing source to the same compile invocation. This keeps the behavior check intact and only completes its declared dependency set.

Run `46842669281` passed the domain checks but failed device archive compilation because the memory-card height estimate still called `LibraryCardTypeHeader.estimatedHeight` without its new `starredPoints` argument. Supply an empty starred-tag list in that estimate; memory cards have no knowledge-point tags, so this preserves the intended layout while satisfying the shared header API.

Run `46844171314` passed compilation and all selected library model tests, including the new relation, tag-star, linked-note, and persistence tests. Its UI runner then failed before test setup with `Timed out waiting for AX loaded notification`. The workflow now runs `testOneCharacterDoneAndTopAlignedEditor` in its own bounded step after shutting down and rebooting the simulator, so UI startup is isolated from the preceding model suite.
