# Native 12.14.1 speed result and error-card menu release specification

## Baseline and scope

- Latest official release: `native-v12.12.1`, version 12.12.1 / Build 199, app source `7dbd6ffcbf5f335ebe73934ddcf7cd39f6778f25`.
- Latest formal branch before integration: `e5adcf9d86a42426ce54810d80ff6c737af42181`; retain its release records and manifest.
- Source feature commits: `791edb2a39ccaaa2a5e960c3f2dd707453ebf6ac` and `36adeab2a9dd27c382a06b52887ece35a90b8386`. The older source branch's version/manifest/record history is not part of this release.
- Version/build for 2026-12-14 Asia/Shanghai: 12.14.1 / 200.

## Confirmed changes

1. **Speed result exclusion entry.** In `SpeedPracticeView.speedToolbar`, replace the result page's ellipsis menu with a direct 44 × 44 pt toolbar button using the existing `minus.circle` icon, black 17 pt semibold style, and accessibility identifier `speed-result-edit-exclusions` / label “剔除题目”. Preserve the existing eligibility condition: a nonempty result, outside doodle mode. One tap opens the existing multi-select exclusion page; cancel returns to the result without applying changes, and completion preserves the existing preference and struck-through excluded expression behavior. Do not show this button during an active question, on empty/history results, or while doodling.
2. **Remove duplicate error-card mode menu entry.** In `LibraryView.headerMenu`, remove only the dynamic “错题模式／重做模式” entry for `.errors`. Preserve the separate “看／刷” control, its `native.library.errors.redoMode` preference, and how error details select their default mode. Preserve search, mastered-state, display, and source menu entries and their ordering; non-error library categories retain their current conditions.

## Acceptance and validation

- Speed: complete a practice round, tap the result toolbar minus-circle once, verify the exclusion page opens; cancel and verify the result remains; reopen, exclude an item, finish, and verify its expression is struck through. Check doodle-mode toolbar behavior.
- Error cards: in the error-card list, verify the “⋯” menu no longer duplicates the “看／刷” choice; separately set “看” and “刷”, open a supported item in each state, and verify the corresponding detail mode. Search and “已掌握” remain available.
- Run the existing affected speed domain behavior checks and the native iPad device-target archive/resource/version checks. Routine release skips simulator model/UI/screenshot steps per AGENTS.md; static source review is not interactive validation.
- Release only through one push to `codex/ios-native-rewrite`, following the workflow's actual path filters. Record the release SHA, run ID, archive, asset state and actual HTTP response for the IPA link.

## Inherited features and remaining device checks

Inherit the 12.12.1 note-table, split dock, table keyboard, auto-numbering, external row paste, material indentation, page reorder and scroll-retention features; do not repeat or overwrite their records. On an iPad, verify direct exclusion entry/cancel/apply, toolbar transition during doodling, removal of the duplicate menu entry, and that “看／刷” still opens the intended mode.
