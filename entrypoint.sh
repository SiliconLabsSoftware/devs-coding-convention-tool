#!/bin/bash
# Run the coding convention checks on SW_REPO_DIR.
#
# Runs natively on a runner prepared by install.sh (the default for the
# GitHub Action) and as the Docker image entrypoint.
#
# Environment variables:
#   SW_REPO_DIR       Repository to check (default: /src)
#   ACTION_REPO_DIR   Checkout of this action (default: /action)
#   EXCLUDE_REGEX, CODESPELL_IGNORE_WORDS, CODESPELL_SKIP_PATHS
#                     Optional custom inputs, see action.yml
set -euo pipefail

SW_REPO_DIR="${SW_REPO_DIR:-/src}"
ACTION_REPO_DIR="${ACTION_REPO_DIR:-/action}"

# The configs reference "/action/..." paths. Copy them into a private working
# directory and point those paths at it. The copy also keeps the custom inputs
# from changing the action checkout, which a self-hosted runner reuses.
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
cp "$ACTION_REPO_DIR/.pre-commit-config.yaml" "$WORK_DIR/"
cp -R "$ACTION_REPO_DIR/tools" "$WORK_DIR/tools"
sed -i "s|/action/|$WORK_DIR/|g" \
    "$WORK_DIR/.pre-commit-config.yaml" \
    "$WORK_DIR/tools/.codespell/.codespellrc"
PRE_COMMIT_CONFIG="$WORK_DIR/.pre-commit-config.yaml"

# Shared Ruff defaults, used only when the checked repository has no Ruff
# configuration of its own.
mkdir -p "$WORK_DIR/config/ruff"
cp "$WORK_DIR/tools/ruff.toml" "$WORK_DIR/config/ruff/ruff.toml"

cd "$SW_REPO_DIR" || exit 1
rm -f code-fix.patch

# Trust the repository for this run only, without changing the global git
# config (the Docker container runs as root on a mounted checkout).
# Appends to any GIT_CONFIG_* entries the job already set.
GIT_CONFIG_INDEX="${GIT_CONFIG_COUNT:-0}"
export "GIT_CONFIG_KEY_${GIT_CONFIG_INDEX}=safe.directory"
export "GIT_CONFIG_VALUE_${GIT_CONFIG_INDEX}=$SW_REPO_DIR"
export GIT_CONFIG_COUNT=$((GIT_CONFIG_INDEX + 1))

echo "=== Configuration Status ==="
echo "EXCLUDE_REGEX: ${EXCLUDE_REGEX:-<not set>}"
echo "CODESPELL_IGNORE_WORDS: ${CODESPELL_IGNORE_WORDS:-<not set>}"
echo "CODESPELL_SKIP_PATHS: ${CODESPELL_SKIP_PATHS:-<not set>}"
echo "==========================="

if [ -n "${EXCLUDE_REGEX:-}" ] || [ -n "${CODESPELL_IGNORE_WORDS:-}" ] || [ -n "${CODESPELL_SKIP_PATHS:-}" ]; then
    SCRIPT_PATH="$ACTION_REPO_DIR/handle_custom_inputs.py"
    if [ ! -s "$SCRIPT_PATH" ]; then
        echo "ERROR: missing or empty handler script: $SCRIPT_PATH" >&2
        exit 1
    fi
    ACTION_REPO_DIR="$WORK_DIR" python3 "$SCRIPT_PATH"
fi

echo "Installing pre-commit hooks..."
pre-commit install-hooks --config "$PRE_COMMIT_CONFIG"

echo "Running pre-commit..."
set +e
XDG_CONFIG_HOME="$WORK_DIR/config" \
    pre-commit run --config "$PRE_COMMIT_CONFIG" --all-files 2>&1 | tee CodingConventionTool.txt
PC_EXIT=${PIPESTATUS[0]}
set -e

if ! git diff --quiet; then
    git diff > code-fix.patch
    echo "Generated code-fix.patch from modified files."
else
    echo "No modified files detected; skipping code-fix.patch creation."
fi

if [ "$PC_EXIT" -ne 0 ]; then
    echo "Pre-commit failed with exit code $PC_EXIT"
    exit "$PC_EXIT"
fi
