# Native 12.1.2 library tags and analysis doodle release

## Scope and baseline

- Release branch baseline: the latest `origin/codex/ios-native-rewrite` before this batch (`694679b`).
- Date and version: Asia/Shanghai 2026-12-01; target `12.1.2` / build `176`.
- Integrate, in dependency order, only these four confirmed feature commits: `bcb9ea9` (library card column width), `cf0eb16` (Return selects or creates an error tag), `8ff2fc4` (deleted-type tag migration and split analysis doodles), and `c305414` (legacy tag recovery and Pencil interaction responsiveness).
- Preserve the release branch's prior Shenlun changes, release records, and repository instructions; do not carry the source branch's unrelated `AGENTS.md` wording change.

## Required behavior

1. Library cards constrain content to each masonry column instead of allowing a card's long content to widen the column. The card remains readable in narrow and wide layouts.
2. In the error-tag picker, pressing Return selects the highlighted existing tag or creates the entered tag when no existing tag matches. The selection is scoped to the current module/category and preserves existing cancel behavior.
3. Deleting a question type migrates its tags into the legacy/uncategorized scope without dropping user labels. Data-analysis records expose independent question and material doodle panes; each pane persists its own PencilKit drawing and remains isolated from the other pane.
4. Existing legacy analysis tags are recovered when loading current records. Pencil interaction and drawing-session updates avoid unnecessary work so strokes remain responsive and saved drawings survive editor exit/re-entry.

## Verification

- Run `git diff --check` and the repository's native domain behavior checks.
- Run focused library tests covering tag Return selection/creation, deleted-type migration, legacy tag recovery, split analysis doodles, and doodle exit/save behavior. The relevant test files are `LibraryErrorEditAndNoteTests.swift` and `LibraryDoodleExitSessionTests.swift`.
- On CI, compile the device-target app and focused tests, run the selected simulator tests for the affected library scope, archive, package the unsigned IPA, and verify the 12.1.2 Release asset is downloadable.
- iPad Pencil latency, split-pane drawing isolation, and migration of real user data remain real-device/data-backup acceptance items; simulator and repository tests do not prove those in full.
