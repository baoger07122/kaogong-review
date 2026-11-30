# Native 11.30.3 test type-check fix

## Scope

The 11.30.3 workflow's compile step reports an ambiguous `greatestFiniteMagnitude` at lines 47–48 of `ShenlunWorkspacePaperLayoutTests.swift`. The failing expressions were introduced by the readable-material reader test in `10a318d`.

## Target behavior

Keep the test measuring the reader at widths 240 and 540 with an effectively unbounded height. Only make the height's numeric type explicit so Xcode 26 can compile the test.

## Implementation boundary

- Change only the two `CGSize` height arguments in `ShenlunWorkspacePaperLayoutTests.swift` to `CGFloat.greatestFiniteMagnitude`.
- Do not change the reader layout, assertions, production code, or release version.

## Acceptance

1. `git diff --check` passes.
2. The workflow compile step gets past these two diagnostics and reports any subsequent failure directly.
3. The focused reader test retains its narrow-versus-wide height assertion for iPad layout behavior.
