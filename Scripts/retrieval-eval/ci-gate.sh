#!/bin/bash
# The retrieval gate CI runs (Plan NY P7): the Mac runner over the fictional manual in
# fixtures/ci-gate, on the hashed embedder (HashEmbedder.swift), checked against the floor in
# fixtures/ci-gate/minimums.json. Exits 1 below the floor. A tripwire for regressions in the app's
# chunker, retriever, gate and edition rules, not a measure of retrieval quality. See README.md.
#
#   Scripts/retrieval-eval/ci-gate.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
fixture="$here/fixtures/ci-gate"
work="$(mktemp -d "${TMPDIR:-/tmp}/retrieval-ci-gate.XXXXXX")"
trap 'rm -rf "$work"' EXIT

# Built at -Onone, as the compile check builds it: the floor was recorded on this build.
# The 2023 manual (the manifest's second document) is the superseded edition.
env RETRIEVAL_EVAL_BUILD_DIR="$work/build" RETRIEVAL_EVAL_OPT=-Onone \
  RETRIEVAL_EVAL_VAULT="$fixture" RETRIEVAL_EVAL_ANSWER_KEY="$fixture/answers.jsonl" \
  RETRIEVAL_EVAL_WORKDIR="$work/store" RETRIEVAL_EVAL_EMBEDDER=hash RETRIEVAL_EVAL_SUPERSEDED=2 \
  RETRIEVAL_EVAL_MINIMUMS="${RETRIEVAL_EVAL_MINIMUMS:-$fixture/minimums.json}" RETRIEVAL_EVAL_LABEL="ci gate" \
  bash "$here/run.sh"
