# Native 12.1.4 error-detail press feedback release

## Scope and baseline

- Baseline is the latest remote branch containing the 12.1.2 library batch and the 12.1.3 card/type and option-image changes. Do not reuse or overwrite either earlier Release.
- Date and version: Asia/Shanghai 2026-12-01; target `12.1.4` / build `178`.
- Add reviewed commit `a534b7b91a1edf5643defc54bd237ecea6e3255b` and its `ERROR_DETAIL_BACK_PRESS_FEEDBACK_SPEC.md` plus delivery record.

## Required behavior

- The error-detail top-left back control gives immediate press feedback while preserving the existing navigation result. A press dragged off the control cancels the action; a tap released inside performs the existing back navigation. Edge-swipe and other return paths remain unchanged.
- Run the focused `InlineNoteInteractionUITests/testErrorDetailBackCancelsWhenDraggedOffAndReturnsOnTap` case; do not expand this behavior check to unrelated UI suites.

## Compile integration fix

CI run `46594271648` failed before tests at `LibraryDoodleSession.swift:911` with Swift's ambiguous-expression diagnostic even after specializing the toolbar as `NativePencilDrawingToolbar<EmptyView>`. The release source now explicitly types the conditional undo and clear closures as `(() -> Void)?` before passing them to that toolbar. This only resolves generic inference and preserves the split-doodle behavior.

Run `46595211734` then exposed a separate legacy-detail regression: error saves updated the canonical `question` key but left a legacy `title` key stale or absent, so reopening a card returned the old title. Error saves now write both keys from the same draft title, preserving legacy detail queries while keeping the newer question field.

## Verification and release

- Run `git diff --check`, native domain checks, and the affected library plus focused back-navigation test.
- CI must compile the device-target app, run the affected simulator checks, archive, package, and upload a new `native-v12.1.4` IPA. Verify the new Release asset is downloadable and keep the 12.1.2/12.1.3 assets untouched.
- iPad press timing, drag-off cancellation, edge-swipe interaction, and PencilKit responsiveness remain real-device acceptance items.
