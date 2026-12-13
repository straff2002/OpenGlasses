#!/bin/bash
# The local retrieval eval on a Mac, on the device's embedding model. See README.md.
#
#   RETRIEVAL_EVAL_VAULT=/path/to/vault RETRIEVAL_EVAL_ANSWER_KEY=/path/to/answers.jsonl \
#     [RETRIEVAL_EVAL_WORKDIR=/path/outside/the/repo] [RETRIEVAL_EVAL_EMBEDDER=contextual|eg2[:dim]] \
#     [RETRIEVAL_EVAL_LABEL=name] [RETRIEVAL_EVAL_RECOGNISE=off|grid|words] \
#     [RETRIEVAL_EVAL_BASELINE=/path/to/an/earlier/outcomes-….jsonl] [RETRIEVAL_EVAL_VARIANTS=1] \
#     [RETRIEVAL_EVAL_REWRITES=/path/to/rewrites.json] [RETRIEVAL_EVAL_STANDIN=/path/to/rewrites.json] [RETRIEVAL_EVAL_MERGE=1] [RETRIEVAL_EVAL_SYMPTOM_ASK=1] \
#     Scripts/retrieval-eval/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
src="$root/OpenGlasses/Sources/Services"
build="${RETRIEVAL_EVAL_BUILD_DIR:-${TMPDIR:-/tmp}/retrieval-eval-build}"
mkdir -p "$build"

# A compile-only check skips optimisation: what it checks is the file list, and -O is minutes slower.
opt=-O; if [ "${EVAL_COMPILE_ONLY:-}" = 1 ]; then opt=-Onone; fi
# The CI gate (ci-gate.sh) builds at -Onone too, locally and in CI alike, so its floor is read off
# the same build it is checked with.
opt="${RETRIEVAL_EVAL_OPT:-$opt}"
swiftc "$opt" -parse-as-library -D RETRIEVAL_EVAL -target "$(uname -m)-apple-macos26.0" -o "$build/retrieval-eval" \
  "$here/main.swift" "$here/Stubs.swift" "$here/Tuning.swift" "$here/HashEmbedder.swift" "$here/Minimums.swift" \
  "$root/OpenGlassesTests/RetrievalEval/RetrievalEvalCore.swift" \
  "$root/OpenGlassesTests/RetrievalEval/RetrievalEvalRerank.swift" "$root/OpenGlassesTests/RetrievalEval/RerankOrder.swift" \
  "$root/OpenGlassesTests/RetrievalEval/EvalIntervals.swift" "$root/OpenGlassesTests/RetrievalEval/EvalOutcomes.swift" \
  "$src/RAG/DocumentStore.swift" "$src/RAG/DocumentReconstructor.swift" "$src/RAG/DocumentChunker.swift" \
  "$src/RAG/Embedder.swift" "$src/RAG/EmbeddingBackend.swift" "$src/RAG/CoreMLEmbeddingBackend.swift" "$here/SearchModel.swift" "$src/RAG/EmbeddingVersion.swift" \
  "$src/RAG/PassageLocation.swift" "$src/RAG/EmbeddingScript.swift" \
  "$src/Vault/VaultRetriever.swift" "$root/Tools/LicenceIssuance/Sources/LicenceIssuance/VaultPackRules.swift" "$src/Vault/ClauseReference.swift" "$src/Vault/CodeTokenizer.swift" \
  "$src/Vault/LexicalSupport.swift" "$src/Vault/SymptomClarifier.swift" "$src/Vault/RetrievalQueryVariants.swift" "$src/Vault/ManualQueryRewrite.swift" "$src/Vault/ManualLanguageSearch.swift" "$src/Vault/TermRule.swift" "$src/Vault/TermRuleStopwords.swift" \
  "$src/Vault/DocumentLanguageProfile.swift" "$src/Vault/ChunkSizing.swift" "$src/Vault/PageReference.swift" "$src/Vault/SpokenNumber.swift" "$src/Vault/DocumentEditions.swift" "$src/Vault/PrintedRevision.swift" "$src/Vault/ManualWork.swift" "$src/Vault/CitationEdition.swift" "$src/Vault/BackOfBookIndex.swift" "$src/Vault/ManualPassageLimit.swift" "$src/Vault/VaultModelIndex.swift" \
  "$src/Vault/TableExtractor.swift" "$src/Vault/CaptionWords.swift" "$src/Vault/TableChecks.swift" "$src/Vault/TableRowPassage.swift" "$src/Vault/TableReference.swift" \
  "$src/Vault/PDFTableReader.swift" \
  "$src/Vault/RecognisedTable.swift" "$src/Vault/CellCertainty.swift" "$src/Vault/PictureRegion.swift" \
  "$src/Vault/PictureTableReading.swift" "$src/Vault/VisionTableReader.swift" \
  "$src/Vault/Charts/ChartCandidate.swift" "$src/Vault/Charts/ChartReading.swift" "$src/Vault/Charts/ChartPassage.swift"

# Scripts/check-eval-harnesses.sh builds every harness this way, to catch a stale file list.
if [ "${EVAL_COMPILE_ONLY:-}" = 1 ]; then exit 0; fi

export RETRIEVAL_EVAL_EXTRACTOR="${RETRIEVAL_EVAL_EXTRACTOR:-$root/Scripts/extract-manual-text.swift}"
exec "$build/retrieval-eval"
