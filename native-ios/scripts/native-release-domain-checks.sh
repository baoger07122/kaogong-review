#!/usr/bin/env bash
set -euo pipefail

base_sha="${1-}"
candidate_sha="${2:?candidate commit is required}"
full="${3:-false}"

if [[ -z "$base_sha" ]] || ! git diff --quiet "$base_sha" "$candidate_sha" -- native-ios/scripts/native-release-domain-checks.sh; then
  full=true
fi

check() {
  local name="$1"
  shift
  if [[ "$full" != "true" ]] && git diff --quiet "$base_sha" "$candidate_sha" -- "$@"; then
    return
  fi
  echo "Running $name"
  swiftc -parse-as-library "$@" -o "$RUNNER_TEMP/$name"
  "$RUNNER_TEMP/$name"
}

check exam-domain-behavior \
  native-ios/Sources/Features/Exams/ExamReportParser.swift \
  native-ios/Sources/Features/Library/LibraryReviewSourcePolicy.swift \
  native-ios/Tests/ExamDomainBehavior.swift

check library-relation-candidate-behavior \
  native-ios/Sources/Features/Library/LibraryRelationCandidateScope.swift \
  native-ios/Tests/LibraryRelationCandidateBehavior.swift

check library-quantity-type-selection-behavior \
  native-ios/Sources/Features/Library/LibraryQuantityTypeSelectionPolicy.swift \
  native-ios/Tests/LibraryQuantityTypeSelectionBehavior.swift

check library-quantity-error-cause-compatibility-behavior \
  native-ios/Sources/Features/Library/LibraryDataAnalysisCauseLayout.swift \
  native-ios/Sources/Features/Library/LibraryQuantityErrorCauseCompatibility.swift \
  native-ios/Tests/LibraryQuantityErrorCauseCompatibilityBehavior.swift

check native-rich-text-fallback-behavior \
  native-ios/Sources/Features/Shared/NativeRichTextFallbackParser.swift \
  native-ios/Tests/NativeRichTextFallbackBehavior.swift

check native-rich-text-paste-behavior \
  native-ios/Sources/Features/Shared/NativeRichTextMarkdown.swift \
  native-ios/Sources/Features/Shared/NativeRichTextFallbackParser.swift \
  native-ios/Sources/Features/Shared/NativeRichTextTablePasteParser.swift \
  native-ios/Sources/Features/Shared/NativeRichTextPastePolicy.swift \
  native-ios/Tests/NativeRichTextPasteBehavior.swift

check shenlun-workspace-behavior \
  native-ios/Sources/Features/Library/ShenlunAnswerGridLayout.swift \
  native-ios/Sources/Features/Library/ShenlunMaterialTextFormatter.swift \
  native-ios/Sources/Features/Library/ShenlunPaperPasteParser.swift \
  native-ios/Tests/ShenlunWorkspaceBehavior.swift

check library-data-analysis-cause-layout-behavior \
  native-ios/Sources/Features/Library/LibraryDataAnalysisCauseLayout.swift \
  native-ios/Tests/LibraryDataAnalysisCauseLayoutBehavior.swift

check library-word-error-association-behavior \
  native-ios/Sources/Features/Library/LibraryWordErrorAssociationPolicy.swift \
  native-ios/Tests/LibraryWordErrorAssociationBehavior.swift

check speed-growth-presentation-behavior \
  native-ios/Sources/Features/Speed/SpeedGrowthPresentation.swift \
  native-ios/Tests/SpeedGrowthPresentationBehavior.swift

check word-review-domain-behavior \
  native-ios/Sources/Features/Home/WordReviewSchedulingPolicy.swift \
  native-ios/Sources/Data/Legacy/LegacyWordReviewRestorePolicy.swift \
  native-ios/Tests/WordReviewDomainBehavior.swift

check library-data-analysis-material-layout-behavior \
  native-ios/Sources/Features/Library/LibraryDataAnalysisMaterialLayout.swift \
  native-ios/Tests/LibraryDataAnalysisMaterialLayoutBehavior.swift

check home-daily-todo-behavior \
  native-ios/Sources/Features/Home/HomeDailyTodoPolicy.swift \
  native-ios/Tests/HomeDailyTodoBehavior.swift

check knowledge-point-name-sorter-behavior \
  native-ios/Sources/Features/Home/KnowledgePointNameSorter.swift \
  native-ios/Tests/KnowledgePointNameSorterBehavior.swift

check word-review-enrollment-behavior \
  native-ios/Sources/Features/Home/WordReviewSchedulingPolicy.swift \
  native-ios/Sources/Features/Home/WordReviewEnrollmentPolicy.swift \
  native-ios/Tests/WordReviewEnrollmentBehavior.swift

check speed-statistics-behavior \
  native-ios/Sources/Features/Speed/SpeedModels.swift \
  native-ios/Sources/Features/Speed/SpeedHistoryModels.swift \
  native-ios/Sources/Features/Speed/SpeedEstimateRules.swift \
  native-ios/Tests/SpeedStatisticsBehavior.swift

check inline-note-finish-policy-behavior \
  native-ios/Sources/Features/Library/LibraryInlineNoteFinishPolicy.swift \
  native-ios/Tests/LibraryInlineNoteFinishPolicyBehavior.swift

check native-rich-text-note-behavior \
  native-ios/Sources/Features/Shared/NativeRichTextFallbackParser.swift \
  native-ios/Sources/Features/Shared/NativeRichTextNoteInlineHTMLPolicy.swift \
  native-ios/Sources/Features/Shared/NativeRichTextNoteListHTMLPolicy.swift \
  native-ios/Sources/Features/Shared/NativeRichTextNoteParagraphHTMLPolicy.swift \
  native-ios/Sources/Features/Shared/NativeRichTextTablePasteParser.swift \
  native-ios/Sources/Features/Shared/NativeRichTextTableModel.swift \
  native-ios/Tests/NativeRichTextNoteBehavior.swift

check library-knowledge-point-reference-behavior \
  native-ios/Sources/Features/Library/LibraryKnowledgePointReference.swift \
  native-ios/Sources/Features/Home/VerbalReasoningKnowledgePointLibraryPolicy.swift \
  native-ios/Tests/LibraryKnowledgePointReferenceBehavior.swift

check library-knowledge-point-policy-behavior \
  native-ios/Sources/Features/Library/LibraryKnowledgePointReference.swift \
  native-ios/Sources/Features/Library/LibraryKnowledgePointPolicy.swift \
  native-ios/Sources/Features/Home/VerbalLegacyKnowledgePointMigrationPolicy.swift \
  native-ios/Tests/LibraryKnowledgePointPolicyBehavior.swift

check library-knowledge-point-tag-layout-behavior \
  native-ios/Sources/Features/Library/LibraryKnowledgePointTagLayoutPolicy.swift \
  native-ios/Tests/LibraryKnowledgePointTagLayoutBehavior.swift

check library-prepared-write-behavior \
  native-ios/Sources/Features/Library/LibraryPayloadDecodeCoordinator.swift \
  native-ios/Tests/LibraryPreparedWriteBehavior.swift
