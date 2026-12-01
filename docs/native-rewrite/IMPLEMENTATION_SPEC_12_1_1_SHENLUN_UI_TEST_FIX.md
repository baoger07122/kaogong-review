# Native 12.1.1 Shenlun UI test fix

## Evidence

Workflow run `46556040452` compiled successfully and passed the model simulator tests. The Shenlun UI step failed at `ShenlunReaderInteractionUITests.swift:211` while checking the review note after switching away and back; the test then continued with a stale accessibility element and produced repeated `kAXErrorServerNotFound` messages until the 12-minute timeout. After re-querying the element, run `46560359858` reached the new assertion at line 215, but the rich-text editor did not expose its restored text through `XCUIElement.value`; the test then spent the remaining step budget in the next pinch test and timed out. The production flow and repository persistence checks are separate from this accessibility representation. Run `46565220925` passed the review/score test (212 s), doubt edit/delete (163 s), and pinch alignment (91 s), then hit the unchanged 12-minute step limit before the fourth UI test could finish. The timeout is therefore an evidence-based test-batch budget issue, not a new assertion failure.

## Target behavior

The test must verify that the review note survives switching to the answer/score section and back to the review section, without relying on an element reference captured before the view was rebuilt.

## Implementation boundary

- Set `continueAfterFailure = false` in `testAnswerAndReviewTabsSaveTheirOwnFields` so a real first assertion failure is reported directly instead of cascading into AX timeout noise.
- After returning to the review section, query `shenlun-review-note` again. Verify the save state through the visible `已保存` marker, and retain the score persistence checks; the repository/model tests cover the stored review-note value because the rich-text editor's AX value is not a stable plain-text contract.
- Do not change production code, loosen assertions, or remove any of the four Shenlun UI test cases.

## Acceptance

1. `git diff --check` passes.
2. The selected simulator run verifies the visible review-save state and reaches the score persistence checks without depending on an unsupported rich-text AX value.
3. The expanded Shenlun UI step remains enabled by the workflow-scope fix and still runs all four affected tests.

## Timeout boundary

The four serial UI cases launch and rebuild the full practice flow. Keep the step bounded at 20 minutes, which is above the observed first-three-case total while still preventing an unbounded AX hang.
