# Native 11.30.3 Shenlun reader release integration

## Scope

Integrate the four confirmed Shenlun reader changes that are not present on the 11.30.2 release line, preserve the 11.30.2 release and type-check fix, and prepare the next release as 11.30.3 / build 174.

## Included changes

1. `10a318d7f4e8cbcb3683f1026d1199a621bc5807` — readable material text and compact completed-review information (`SHENLUN_READABLE_MATERIAL_AND_COMPACT_REVIEW_SPEC.md`).
2. `4b880b9616a89b719c7f0572e60962ae220cda0b` — compact doubts, rich-text review, adaptive reference-answer height, source removal, and editing an existing paper (`SHENLUN_REVIEW_AND_PAPER_EDIT_SPEC.md`).
3. `bbb1d410f453f6a102fe5b432c9d2b5c9725a97a` — requirement-page doodle annotations with isolated layers, strokes, and backup (`SHENLUN_REQUIREMENTS_ANNOTATIONS_SPEC.md`).
4. `197c9c0d357bebe307a18492accf9a5c0db5b998` — final inline reader tool placement: drawing expanded by default beside Materials / Requirements, narrow-reader wrapping, canvas enabled after tapping the pen, and top-right overflow menu (`SHENLUN_READER_INLINE_DRAWING_SPEC.md`).

## Boundaries

- Preserve all existing 11.30.2 code, release metadata, and the `ExamsView` type-check fix.
- Do not include unrelated dirty worktrees or source-branch history.
- Keep requirement-page annotation layers isolated from material-page strokes; preserve saved and collapsed drawing state.
- Keep existing-paper editing and compact review navigation behavior from the supplied specs.

## Verification and release

- Run `git diff --check` and the repository's affected-domain behavior checks.
- Because Windows has no Xcode, rely on the single GitHub Actions device-target archive for native compilation and packaging; do not claim iPad interaction is verified.
- Push once after all checks. Track only the resulting workflow run and verify the Release IPA asset is uploaded and downloadable before reporting completion.
