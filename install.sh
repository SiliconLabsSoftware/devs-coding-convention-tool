#!/usr/bin/env bash
# SPDX-FileCopyrightText: Silicon Laboratories Inc. https://www.silabs.com
# SPDX-License-Identifier: Zlib
#
# Install the coding convention tools on an Ubuntu 24.04 host: a GitHub-hosted
# runner, a self-hosted runner, or the Docker image.
#
#   - apt packages (only the missing ones): git, python3, python3-venv, cmake,
#     make, g++, clang-tidy
#   - uncrustify, built from source (the Ubuntu package is too old)
#   - pre-commit, in a private virtual environment
#
# Everything except the apt packages goes into CCT_INSTALL_DIR. The tools are
# linked into "$CCT_INSTALL_DIR/bin", which is added to GITHUB_PATH when the
# script runs inside a GitHub Actions job.
#
# Environment variables:
#   CCT_INSTALL_DIR     Install location
#                       (default: $RUNNER_TOOL_CACHE/devs-coding-convention-tool,
#                       or ~/.cache/devs-coding-convention-tool outside Actions)
#   UNCRUSTIFY_VERSION  uncrustify release tag without prefix (default: 0.84.0)
#   PRE_COMMIT_VERSION  pre-commit version from PyPI (default: 4.3.0)

set -euo pipefail

UNCRUSTIFY_VERSION="${UNCRUSTIFY_VERSION:-0.84.0}"
PRE_COMMIT_VERSION="${PRE_COMMIT_VERSION:-4.3.0}"

if [ -n "${CCT_INSTALL_DIR:-}" ]; then
    INSTALL_DIR="$CCT_INSTALL_DIR"
elif [ -n "${RUNNER_TOOL_CACHE:-}" ]; then
    INSTALL_DIR="$RUNNER_TOOL_CACHE/devs-coding-convention-tool"
else
    INSTALL_DIR="$HOME/.cache/devs-coding-convention-tool"
fi

UNCRUSTIFY_DIR="$INSTALL_DIR/uncrustify-$UNCRUSTIFY_VERSION"
VENV_DIR="$INSTALL_DIR/pre-commit-$PRE_COMMIT_VERSION"
BIN_DIR="$INSTALL_DIR/bin"

log() {
    echo "[install] $*"
}

check_os() {
    if [ "$(uname -s)" != "Linux" ] || [ ! -r /etc/os-release ]; then
        echo "ERROR: this installer supports Ubuntu 24.04 only." >&2
        exit 1
    fi
    # shellcheck disable=SC1091
    . /etc/os-release
    if [ "${ID:-}" != "ubuntu" ] || [ "${VERSION_ID:-}" != "24.04" ]; then
        echo "WARNING: tested on Ubuntu 24.04, found ${PRETTY_NAME:-unknown OS}." >&2
    fi
}

# The tools are installed for the system Python, not one from actions/setup-python
# that a later job may remove from a shared tool cache.
SYSTEM_PYTHON=/usr/bin/python3

uncrustify_installed() {
    "$UNCRUSTIFY_DIR/bin/uncrustify" --version >/dev/null 2>&1
}

pre_commit_installed() {
    "$VENV_DIR/bin/pre-commit" --version >/dev/null 2>&1
}

# Install only the apt packages whose tools are missing, so a prepared
# self-hosted runner does not need sudo.
install_apt_packages() {
    local missing=()

    command -v git >/dev/null 2>&1 || missing+=(git)
    [ -x "$SYSTEM_PYTHON" ] || missing+=(python3)
    # ensurepip is missing when python3-venv is not installed.
    "$SYSTEM_PYTHON" -c "import ensurepip" >/dev/null 2>&1 || missing+=(python3-venv)
    command -v clang-tidy >/dev/null 2>&1 || missing+=(clang-tidy)
    # g++ also pulls in the libc and libstdc++ headers clang-tidy needs.
    command -v g++ >/dev/null 2>&1 || missing+=(g++)

    # Build tools are needed only when uncrustify has to be built.
    if ! uncrustify_installed; then
        command -v cmake >/dev/null 2>&1 || missing+=(cmake)
        command -v make >/dev/null 2>&1 || missing+=(make)
    fi

    if [ "${#missing[@]}" -eq 0 ]; then
        log "apt packages: all present"
        return
    fi

    local sudo_cmd=()
    if [ "$(id -u)" -ne 0 ]; then
        if ! sudo -n true >/dev/null 2>&1; then
            echo "ERROR: missing packages and no passwordless sudo: ${missing[*]}" >&2
            echo "Install them once on this runner: sudo apt-get install ${missing[*]}" >&2
            exit 1
        fi
        sudo_cmd=(sudo -n)
    fi

    log "apt packages: installing ${missing[*]}"
    "${sudo_cmd[@]}" apt-get -o DPkg::Lock::Timeout=300 update -q
    "${sudo_cmd[@]}" env DEBIAN_FRONTEND=noninteractive \
        apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends ca-certificates "${missing[@]}"
}

install_uncrustify() {
    if uncrustify_installed; then
        log "uncrustify $UNCRUSTIFY_VERSION: already installed"
        return
    fi

    log "uncrustify $UNCRUSTIFY_VERSION: building from source"
    # Build inside the install dir so the final mv is an atomic rename on the
    # same filesystem.
    local build_dir
    build_dir="$(mktemp -d "$INSTALL_DIR/.build.XXXXXX")"
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "uncrustify-$UNCRUSTIFY_VERSION" \
        https://github.com/uncrustify/uncrustify.git "$build_dir/src"
    cmake -S "$build_dir/src" -B "$build_dir/build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$UNCRUSTIFY_DIR" >/dev/null
    cmake --build "$build_dir/build" --parallel "$(nproc)" >/dev/null
    DESTDIR="$build_dir/stage" cmake --install "$build_dir/build" >/dev/null

    # Move into place only once the build succeeded, so an interrupted build
    # never leaves a broken install behind.
    rm -rf "$UNCRUSTIFY_DIR"
    mv "$build_dir/stage$UNCRUSTIFY_DIR" "$UNCRUSTIFY_DIR"
    rm -rf "$build_dir"
}

install_pre_commit() {
    if pre_commit_installed; then
        log "pre-commit $PRE_COMMIT_VERSION: already installed"
        return
    fi

    log "pre-commit $PRE_COMMIT_VERSION: installing"
    # A venv cannot be moved after creation, so build it in place. A broken
    # venv fails the --version check above and is rebuilt here.
    rm -rf "$VENV_DIR"
    "$SYSTEM_PYTHON" -m venv "$VENV_DIR"
    "$VENV_DIR/bin/python" -m pip install --quiet --disable-pip-version-check \
        "pre-commit==$PRE_COMMIT_VERSION"
}

link_tools() {
    mkdir -p "$BIN_DIR"
    ln -sfn "$UNCRUSTIFY_DIR/bin/uncrustify" "$BIN_DIR/uncrustify"
    ln -sfn "$VENV_DIR/bin/pre-commit" "$BIN_DIR/pre-commit"

    if [ -n "${GITHUB_PATH:-}" ]; then
        echo "$BIN_DIR" >> "$GITHUB_PATH"
    fi
}

check_os

# Serialize installs from concurrent jobs that share the install dir. Leftover
# build dirs from interrupted runs are removed while holding the lock.
mkdir -p "$INSTALL_DIR"
exec 9>"$INSTALL_DIR/.lock"
flock 9
rm -rf "$INSTALL_DIR"/.build.*

install_apt_packages
install_uncrustify
install_pre_commit
link_tools

log "installed into $INSTALL_DIR"
"$BIN_DIR/uncrustify" --version
"$BIN_DIR/pre-commit" --version
# Read the whole output first: piping into head can fail with SIGPIPE.
clang_tidy_version="$(clang-tidy --version)"
echo "${clang_tidy_version}" | sed -n '/version/{p;q;}'
