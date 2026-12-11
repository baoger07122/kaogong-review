# Native 12.11.1 release scope and acceptance

## Release baseline and scope

- Latest official release before this batch: 12.10.1 / Build 196, source `22b6ac8ca96c467fcb0165fd4f9b9460c924460c`.
- Latest formal branch before integration: `8095d344da459794b5d48abfcb3c6d7708f543a6`, the release-record commit directly after the 12.10.1 source. The approved feature commit `af89dc218ad90033d36315c5cba2cc30cd1703c3` has this exact parent.
- This round adds the confirmed table interaction and rendering repair in [IMPLEMENTATION_SPEC_NOTE_INLINE_TABLE_RESTORE.md](IMPLEMENTATION_SPEC_NOTE_INLINE_TABLE_RESTORE.md). It supersedes the older table-sheet editing behavior described in [IMPLEMENTATION_SPEC_NOTE_READ_MODE_AND_TABLE_DISPLAY.md](IMPLEMENTATION_SPEC_NOTE_READ_MODE_AND_TABLE_DISPLAY.md). The ordinary-note reading mode and manual-save boundary remain unchanged.
- Previously confirmed speed result exclusion, fast final-question transition, serialized history writes and 30-day retention, ordinary-note reading/manual editing and wrong-question links are inherited from 12.10.1; do not duplicate or overwrite them.
- No other unconfirmed worktree changes are part of this release.

## Version and workflow

- Asia/Shanghai release date: 2026-12-11.
- Version / build: 12.11.1 / 197.
- Push to `codex/ios-native-rewrite` is the single automatic release trigger. Do not dispatch the same source separately.
- Follow the repository rule: simulator tests are skipped for this release. Run applicable non-simulator checks and the iPad device-target archive/package/upload workflow. A successful archive is a build result, not device interaction acceptance.

## Required checks and acceptance

1. Review the full candidate diff against 12.10.1 and confirm only the approved inline-table restoration, its specification/test updates, this release record, and the version increment are included.
2. Run `git diff --check` and the available rich-text toolbar/domain checks. The source worktree previously passed Swift syntax checks; this Windows release host has no Xcode toolchain, so native compilation must be evidenced by the device-target archive job.
3. The release workflow must validate the version, run applicable non-simulator domain checks, archive for the iPad device target, package the unsigned IPA, and upload the asset. Simulator jobs remain intentionally skipped.
4. On an iPad, open an existing ordinary note, choose `⋯ → 编辑笔记`, edit an existing table cell in place, insert a table and confirm the first cell receives focus, edit a wide table by horizontal scrolling, follow a table wrong-question link and return, then tap the note-level `完成` and reopen to confirm saved content. Verify reading mode remains read-only and discard still preserves the saved version.

## Boundaries

- Table cell completion updates only the note editing draft. The note-level `完成` remains the save boundary.
- Preserve the existing wrong-question links, table structure, dimensions, column widths, text, and HTML; no data migration is intended.
- Simulator interaction is not claimed for this release. The table rendering, pan gesture, link hit-testing, editing alignment, and save/reopen behavior remain for the user's iPad acceptance.
