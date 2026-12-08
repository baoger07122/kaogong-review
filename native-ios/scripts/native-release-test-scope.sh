#!/usr/bin/env bash
set -euo pipefail

candidate_sha="${1:?candidate commit is required}"
full="${2:-false}"

# Use the installed release as the baseline. A test-only fix after a failed
# release still needs to cover all app changes that have not shipped.
published_version=$(
  git show "$candidate_sha:downloads/native/latest.json" 2>/dev/null |
    python3 -c 'import json, sys; print(json.load(sys.stdin)["version"])' 2>/dev/null
) || published_version=""
base_sha=""
if [[ "$published_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  base_sha=$(git rev-parse --verify "refs/tags/native-v${published_version}^{commit}" 2>/dev/null) || base_sha=""
fi
if [[ -z "$base_sha" ]] || ! git merge-base --is-ancestor "$base_sha" "$candidate_sha"; then
  echo "No usable published baseline. Running all checks." >&2
  base_sha=""
  full=true
fi

changed() {
  [[ "$full" == "true" ]] || ! git diff --quiet "$base_sha" "$candidate_sha" -- "$@"
}

library=false
library_ui=false
shenlun=false
speed=false
if changed \
  'native-ios/Sources/Features/Library/Library*.swift' \
  'native-ios/Sources/Features/Shared/NativeRichText*.swift' \
  native-ios/Sources/Features/Home native-ios/Sources/Features/Exams \
  native-ios/Tests/Library native-ios/Tests/Exams native-ios/Tests/UI/InlineNoteInteractionUITests.swift; then
  library=true
fi
if changed \
  'native-ios/Sources/Features/Library/LibraryRecordEditor*.swift' \
  native-ios/Sources/Features/Library/LibraryRecordDetailView.swift \
  native-ios/Sources/Features/Library/LibraryView.swift \
  'native-ios/Sources/Features/Library/LibraryInlineNote*.swift' \
  'native-ios/Sources/Features/Shared/NativeRichText*.swift' \
  native-ios/Tests/UI/InlineNoteInteractionUITests.swift; then
  library_ui=true
fi
if changed \
  'native-ios/Sources/Features/Library/Shenlun*.swift' \
  native-ios/Tests/Shenlun native-ios/Tests/ShenlunWorkspaceBehavior.swift \
  native-ios/Tests/UI/ShenlunReaderInteractionUITests.swift; then
  shenlun=true
fi
if changed \
  'native-ios/Sources/Features/Speed/SpeedPracticeFlow.swift' \
  'native-ios/Sources/Features/Speed/SpeedPracticeView.swift' \
  'native-ios/Sources/Features/Speed/SpeedQuestionEngine.swift' \
  'native-ios/Sources/Features/Speed/SpeedResultView.swift' \
  native-ios/Tests/SpeedEstimateRulesTests.swift \
  native-ios/Tests/SpeedPracticeFlowTests.swift; then
  speed=true
fi

run=false
if [[ "$library" == "true" || "$shenlun" == "true" || "$full" == "true" ]]; then
  run=true
fi
printf '%s\n' \
  "base_sha=$base_sha" "full=$full" "run=$run" \
  "library=$library" "library_ui=$library_ui" "shenlun=$shenlun" \
  "speed=$speed" \
  "question_bank=$full" "navigation=$full" "contracts=$full"
