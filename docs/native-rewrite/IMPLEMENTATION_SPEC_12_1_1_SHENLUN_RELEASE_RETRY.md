# Native 12.1.1 Shenlun release retry

## Scope

Carry the already-integrated Shenlun reader changes from the failed 11.30.3 release attempt into the 12.1.1 release dated 2026-12-01 (Asia/Shanghai), while preserving the prior type-check fix and addressing the observed simulator UI-test infrastructure failure.

## Version and source boundaries

- Set `MARKETING_VERSION` to `12.1.1` and `CURRENT_PROJECT_VERSION` to `175`.
- Keep the four Shenlun commits and the explicit `CGFloat` test type fix already on the release branch.
- Do not add unrelated application behavior or alter the Release asset naming convention.

## Verification changes

The failed run `46443396872` did not reach a test assertion: `XCTDaemonErrorDomain Code=18` timed out waiting for the Accessibility loaded notification. Before the Shenlun UI test command, shut down and boot the temporary iPad simulator again, wait for `bootstatus -b`, and then run the tests. This only resets the ephemeral test device; it does not suppress failures.

The Shenlun UI step must include the affected existing tests:

- `testPinchZoomKeepsAnnotationCanvasAlignedWithPaper`
- `testAnswerAndReviewTabsSaveTheirOwnFields`
- `testRequirementsDrawingRestoresAfterLeavingPractice`
- `testDraftDoubtCanBeEditedAndDeletionRenumbersRemainingDoubt`

The first two cover reader zoom and answer/review persistence; the latter two cover the requirement-page annotation layers and doubt editing/numbering delivered in this batch.

Because a same-version validation commit may change only the workflow after the source has already been published, the simulator-scope detector must also set `RUN_SHENLUN=true` when `.github/workflows/ios-native-unsigned.yml` itself changes. This prevents a release-validation commit from silently skipping the required Shenlun checks.

## Acceptance and release

1. `git diff --check` and available Windows syntax checks pass.
2. The automatic workflow's domain checks, native compile, selected simulator tests, and the expanded Shenlun UI step pass.
3. The device-target archive, unsigned IPA packaging, and Release upload succeed.
4. Report completion only after the `native-v12.1.1` IPA asset is confirmed downloadable. iPad real-device interaction remains unverified unless separately tested.
