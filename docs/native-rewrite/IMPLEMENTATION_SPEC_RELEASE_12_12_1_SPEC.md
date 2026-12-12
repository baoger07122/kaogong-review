# Native 12.12.1 note tables and materials release specification

## Baseline and full scope

- Latest official IPA: `native-v12.11.2`, version 12.11.2 / Build 198, app source `8b17b1e5271e3484f867654f7854041e5f6b2c4b`. The formal release branch also contains delivery records through `0a88622cbdd1ffd2586bfbfc66c5b54db6f7d85e`.
- The feature branch is directly based on that formal head and contains the December 12 scope record plus all approved commits listed there. The implementation details and approved designs remain in [the December 12 scope](IMPLEMENTATION_SPEC_RELEASE_2026_12_12_NOTE_TABLE_AND_MATERIAL.md).
- Newly confirmed behavior: split-view note dock and keyboard modes; four-style auto-numbering with row skips; external single-row TSV/HTML/Markdown paste; and Shenlun-style first-line indentation for data-analysis materials.
- Previously approved but not yet released features included in the same candidate: long-press page reordering and preserving document scroll position after table/body edits.
- Inherited from 12.11.2: inline table editing and wide-table rendering; ordinary-note reading/manual-save flows; wrong-question links; speed exclusion and result/history behavior.
- Version/build for 2026-12-12 Asia/Shanghai: 12.12.1 / 199.

## Feature requirements

1. **Split dock and table keyboard modes.** Follow [split dock and table keys](IMPLEMENTATION_SPEC_NOTE_SPLIT_DOCK_AND_TABLE_KEYS.md) and [page dock and cell toolbar](IMPLEMENTATION_SPEC_NOTE_PAGE_DOCK_AND_CELL_TOOLBAR.md). Keep page tabs at the bottom safe area, the plus action visible in narrow windows, the editing toolbar above tabs, native text cursor/arrow behavior, and Escape to commit text then select a cell. Table edit failures must preserve current text and focus.
2. **Page reordering and edit position.** Follow [page order](IMPLEMENTATION_SPEC_NOTE_PAGE_ORDER.md) and [edit scroll position](IMPLEMENTATION_SPEC_NOTE_EDIT_SCROLL_POSITION.md). Reorder the first page as well as later pages; cancellation discards temporary order; saving uses the existing note-level completion action. Preserve the reading snapshot and current viewport through edits, page changes, and text shortening.
3. **Automatic table numbering.** Follow [auto numbering and data-analysis indentation](IMPLEMENTATION_SPEC_NOTE_AUTO_NUMBERING_AND_MATERIAL_INDENT.md). Provide four styles; support skipping the header and an individual row; remap numbering across row/column changes; never overwrite incompatible manual values; preserve config through undo and the existing save path.
4. **External single-row paste.** Follow [single-row table paste](IMPLEMENTATION_SPEC_NOTE_TABLE_SINGLE_ROW_PASTE.md). Parse TSV, HTML and Markdown as one row, optionally match/remove an identified header, and fill only the existing target row. Reject multirow, oversized, or ambiguous structured data without partial writes. Preserve ordinary text paste, internal table clipboard semantics and computed numbering cells.
5. **Data-analysis material indentation.** Follow the same automatic-numbering/indentation specification. Apply Shenlun's 2 em first-line indent to material reading and editing, retain original stored text and paragraph breaks, and exclude stems/options/cards.

## Local and CI validation

- Review the full candidate diff from the official baseline, verify only the listed feature commits, release metadata, this specification and delivery record are included, then run `git diff --check` and the existing rich-text toolbar contract.
- The path-scoped non-simulator domain checks should select `NativeRichTextNoteBehavior`, `NativeRichTextPasteBehavior`, and `LibraryDataAnalysisMaterialLayoutBehavior`. Record actual outcomes from the release run. The iPad device-target archive is the native compilation evidence.
- Routine release skips simulator model/UI/screenshot steps. Do not manually dispatch the same push-triggered candidate.
- Publish through one push to `codex/ios-native-rewrite`. Verify the Release tag points to the final source SHA, its IPA asset is uploaded, the official URL returns a successful response, and `downloads/native/latest.json` matches version/build.

## iPad acceptance still required

After signing and installing the unsigned IPA, test narrow/split windows, page tabs and the fixed plus action, software/external keyboards and Escape mode changes, four numbering styles and skipped rows, TSV/HTML/Markdown row paste and failure cases, auto-number config save/reopen, Shenlun-style material indentation including HTML/empty paragraphs/images, tab drag ordering including the first page, and preserving scroll position after deleting/editing table/body content. These interactions are not simulator-verified for this release.
