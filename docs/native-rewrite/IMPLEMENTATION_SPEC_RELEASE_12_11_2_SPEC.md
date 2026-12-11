# Native 12.11.2 note-editing release specification

## Baseline and batch

- Published baseline: `native-v12.11.1`, version 12.11.1 / Build 197, app source `e1c04ad725a7acd1582338cc2a802df8c47385db`. The formal branch also contains its documentation-only delivery records at `8237817b46a4721cd9a505a1f78afc8e0208ca0d`.
- This release integrates the nine approved feature commits and the confirmed scope record in `IMPLEMENTATION_SPEC_RELEASE_2026_12_11_NOTE_EDITING.md`. The scope record links each detailed implementation specification and records the feature commit for audit.
- Previously released table editing/rendering, ordinary-note reading and manual save, wrong-question links, speed exclusion and history features remain inherited from 12.11.1.
- Version / build: 12.11.2 / 198, for 2026-12-11 Asia/Shanghai.

## Confirmed feature scope

1. **Table-cell editing:** Shift-click and Shift-arrow rectangular selection, Delete clearing, cell bold and ordered numbering. Follow [table cell selection and formatting](IMPLEMENTATION_SPEC_TABLE_CELL_SELECTION_AND_FORMAT.md).
2. **Note management and reading layout:** matching delete icon, landscape body width, and centered body/table toolbars. Follow [note delete icon](IMPLEMENTATION_SPEC_NOTE_DELETE_ICON.md), [landscape width](IMPLEMENTATION_SPEC_NOTE_LANDSCAPE_WIDTH.md), and [centered toolbars](IMPLEMENTATION_SPEC_CENTERED_EDITING_TOOLBARS.md).
3. **Wrong-question links and table clipboard:** new links preview at 14 characters with ellipsis; copying/cutting a table from the body preserves its structure; rectangular cell ranges support copy/cut/paste. Follow [short link labels](IMPLEMENTATION_SPEC_SHORT_WRONG_QUESTION_LINK_LABELS.md), [table clipboard and link labels](IMPLEMENTATION_SPEC_NOTE_TABLE_CLIPBOARD_AND_LINK_LABELS.md), and [range clipboard](IMPLEMENTATION_SPEC_TABLE_RANGE_CLIPBOARD.md). The 14-character threshold supersedes the earlier 18-character rule.
4. **Multi-page ordinary notes:** pages share the note record's title and classification; page edits, renames, and additions save through the existing note-level completion action. Follow [library note pages](IMPLEMENTATION_SPEC_LIBRARY_NOTE_PAGES.md).
5. **Wrong-question picker:** centered picker with related-word typography, subject/module filtering and selection groups. Follow [centered wrong-question picker](IMPLEMENTATION_SPEC_CENTERED_WRONG_QUESTION_LINK_PICKER.md).

## Validation and release

- Review the candidate diff against the published baseline and run `git diff --check` plus the existing rich-text toolbar contract.
- The path-scoped non-simulator domain behavior check should include `NativeRichTextNoteBehavior` because table-model sources changed. Record its exact result. Use the iPad device-target archive as native compile evidence.
- The initial archive for candidate `c211a6cb95d8f15477f9be38426a95f620d2547a` failed at `LibraryNoteDocumentView.swift:118` with Swift's “unable to type-check this expression in reasonable time” diagnostic. The evidence-based fix split the large SwiftUI body into separate document scroll content, geometry tracking, and toolbar properties, and extracted the subject-specific async fetch while preserving modifier order and existing actions/state. Corrected candidate `8b17b1e5271e3484f867654f7854041e5f6b2c4b` passed the device-target archive in run `48772469946`.
- Routine publication skips simulator model, UI, and screenshot tests. Do not manually dispatch the same candidate.
- Archive, package, and upload through the single automatic push-triggered workflow on `codex/ios-native-rewrite`. Verify the official release tag points at the release source SHA, IPA asset is uploaded, the official download responds successfully, and `downloads/native/latest.json` matches version/build.

## iPad acceptance

After installing the unsigned IPA with the user's signing method, verify table range selection and formatting, table clipboard round-trip including links, note pagination and manual save, landscape and narrow-window layout, centered picker filters, and delete confirmation. These interactions are not considered simulator-verified for this release.
