# Native 12.1.1 Shenlun UI test fix

## Evidence

Workflow run `46556040452` compiled successfully and passed the model simulator tests. The Shenlun UI step failed at `ShenlunReaderInteractionUITests.swift:211` while checking the review note after switching away and back; the test then continued with a stale accessibility element and produced repeated `kAXErrorServerNotFound` messages until the 12-minute timeout.

## Target behavior

The test must verify that the review note survives switching to the answer/score section and back to the review section, without relying on an element reference captured before the view was rebuilt.

## Implementation boundary

- Set `continueAfterFailure = false` in `testAnswerAndReviewTabsSaveTheirOwnFields` so a real first assertion failure is reported directly instead of cascading into AX timeout noise.
- After returning to the review section, query `shenlun-review-note` again and assert its value; keep the assertion and all subsequent score persistence checks.
- Do not change production code, loosen assertions, or remove any of the four Shenlun UI test cases.

## Acceptance

1. `git diff --check` passes.
2. The selected simulator run reports the review-note assertion directly if it still fails, and otherwise reaches the score persistence checks.
3. The expanded Shenlun UI step remains enabled by the workflow-scope fix and still runs all four affected tests.
