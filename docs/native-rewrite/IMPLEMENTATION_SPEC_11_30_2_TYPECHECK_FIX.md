# Native 11.30.2 type-check fix

## Scope

The first 11.30.2 release workflow reached the native domain checks but failed while compiling `ExamsView.swift` at the accuracy-sorting expression. This fix is limited to making that existing sort expression easier for Swift's type checker to infer; it must not change sorting semantics or the exam statistics UI.

## Existing and target behavior

- Existing behavior: `ExamsView.exams` sorts by exam date for `最新`, otherwise computes each record's accuracy and sorts descending for `正确率高→低` or ascending for `正确率低→高`.
- Target behavior: preserve those exact results while decomposing the tuple/ternary expression into named, typed helpers so the iOS compiler can type-check the view.

## Implementation and boundaries

- Change only `native-ios/Sources/Features/Exams/ExamsView.swift`.
- Introduce a small typed accuracy entry and a comparator helper (or equivalent local decomposition); retain the existing `-1` fallback for records without question counts.
- Do not alter filters, display strings, statistics calculations, navigation, or the nine already-integrated release features.

## Acceptance

1. `git diff --check` passes.
2. The native workflow's compile step succeeds, allowing the existing focused Shenlun/Library checks, device archive, IPA packaging, and Release upload to run.
3. Accuracy ordering remains descending for high-to-low and ascending for low-to-high; records without counts remain ordered using the existing `-1` fallback.
4. iPad interaction and visual behavior remain a separate real-device verification item.
