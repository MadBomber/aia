#!/usr/bin/env bash
# examples/11_multi_model.sh
#
# Demonstrates using multiple models in a single prompt.
#
# Comparison mode (default):
#   Each model answers on its own. AIA prints the responses one after
#   the other, with the robot's name and elapsed time when available.
#
# Cooperative (consensus) mode:
#   Each model answers independently, then the first model
#   synthesizes a unified response from all answers.
#
# Multiple models are specified as a comma-separated list with -m.
# This demo uses two Anthropic models (claude-sonnet-4-6 and claude-haiku-4-5).
#
# Prerequisites: Run 00_setup_aia.sh first (ANTHROPIC_API_KEY must be set).
# Usage: cd examples && bash 11_multi_model.sh

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

MODEL_A="claude-sonnet-4-6"
MODEL_B="claude-haiku-4-5"

echo "=== Demo 11: Multiple Models ==="
echo
echo "AIA can send the same prompt to multiple models at once."
echo "Specify models as a comma-separated list with -m."
echo
echo "  Comparison mode (default): show each model's response"
echo "  Cooperative mode (--consensus): synthesize a unified answer"
echo

echo "The prompt file prompts_dir/explain_recursion.md contains:"
echo "==="
cat prompts_dir/explain_recursion.md
echo "==="
echo

# --- Part 1: Comparison mode ---

echo "--- Part 1: Comparison mode (default) ---"
echo
echo "Each model answers on its own. AIA prints the responses one after the other."
echo
echo "Running: aia -c ${CONFIG} --no-output -m ${MODEL_A},${MODEL_B} explain_recursion"
echo

aia -c "${CONFIG}" --no-output -m "${MODEL_A},${MODEL_B}" explain_recursion

echo
echo

# --- Part 2: Cooperative (consensus) mode ---

echo "--- Part 2: Cooperative mode (--consensus) ---"
echo
echo "Both models answer, then ${MODEL_A} synthesizes a single"
echo "unified response from both answers."
echo
echo "Running: aia -c ${CONFIG} --no-output --consensus -m ${MODEL_A},${MODEL_B} explain_recursion"
echo

aia -c "${CONFIG}" --no-output --consensus -m "${MODEL_A},${MODEL_B}" explain_recursion
