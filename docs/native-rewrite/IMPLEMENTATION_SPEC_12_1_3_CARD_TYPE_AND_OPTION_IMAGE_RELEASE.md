# Native 12.1.3 card type and option image release

## Scope and baseline

- Baseline is the published-branch head containing the 12.1.2 library/tag batch; do not reuse its IPA or overwrite its Release.
- Date and version: Asia/Shanghai 2026-12-01; target `12.1.3` / build `177`.
- Add the already reviewed feature commit `1b11e8336c04b3d6254c915ba7bb63deef3772fd` and retain its `CARD_TYPE_AND_ANALYSIS_OPTION_IMAGE_WIDTH_SPEC.md` and delivery record.

## Required behavior

- Every error card shows the effective question type at the upper right using the existing compact secondary style, including ordinary, graph-reasoning, verbal, judgment, and data-analysis cards. Narrow columns keep the type visible without changing tag storage or migration rules.
- Data-analysis question option images expose an independent size control in create/edit. The width fraction is persisted by option position in drafts and saved records, restores after reopen, defaults legacy images to full width, and resets a removed/re-added option to full width.

## Integration fix

The 12.1.2 CI run (`46592884707`) reached native compilation but failed with Swift's `type of expression is ambiguous without a type annotation` at `LibraryDoodleSession.swift:911` while inferring the `NativePencilDrawingToolbar` call. The first 12.1.3 integration tried the generic specialization alone, but CI run `46594271648` reproduced the same error. The release integration now also gives the conditional undo/clear closures explicit `(() -> Void)?` types before passing them to `NativePencilDrawingToolbar<EmptyView>`; this is a compile-only disambiguation and does not alter toolbar behavior.

## Verification

- Run `git diff --check` and the native domain behavior checks.
- Run the focused library tests for card question-type rendering, option-image width persistence/reopen, legacy full-width fallback, tag recovery, split doodle isolation, and PencilKit save/exit behavior.
- CI must compile the device-target app and focused tests, run the affected library simulator tests, archive, package, and upload a new `native-v12.1.3` IPA. Verify the Release asset is downloadable.
- iPad Pencil latency, real-data migration, narrow-window layout, and image replacement behavior remain real-device acceptance items.
