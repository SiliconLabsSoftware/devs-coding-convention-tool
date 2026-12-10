# Code Convention Tool

Code formatting and static analysis for GitHub Actions runners (Ubuntu 24.04), with an optional Docker image for local runs. Identical checks in CI and locally.

Enforces [Silicon Labs coding standard](https://github.com/SiliconLabsSoftware/agreements-and-guidelines/blob/main/coding_standard.md) using:
- **Formatting** - Uncrustify for C/C++, Ruff for Python, trailing whitespace, EOF newlines
- **Linting** - Clang-tidy naming conventions for C/C++, Ruff for Python
- **Spelling** - Codespell

Outputs: `CodingConventionTool.txt` (report), `code-fix.patch` (auto-fix diff)

## How It Works

By default the composite action installs its tools directly on the runner, so no Docker daemon is needed:

1. **Your workflow** checks out your code to `${{ github.workspace }}`
2. **`install.sh` installs** pre-commit, uncrustify 0.84.0 (built from source), and clang-tidy on the runner.
   Ephemeral runners rebuild Uncrustify for each job; persistent self-hosted runners reuse the install in their tool cache.
3. **`entrypoint.sh` copies** the action's config files into a temporary directory, so custom inputs never change the action checkout
4. **Pre-commit runs** checks against your code, modifying files in-place
5. **Results saved** to your workspace: `CodingConventionTool.txt`, `code-fix.patch`

Set `use-docker: "true"` to run the same scripts inside the Docker image instead.

### Runner requirements

- Ubuntu 24.04 (`runs-on: ubuntu-24.04` or a self-hosted Ubuntu 24.04 runner), x64 or arm64
- Network access to GitHub (uncrustify source, pre-commit hooks) and PyPI (pre-commit)
- Missing apt packages (`git`, `python3`, `python3-venv`, `clang-tidy`, `cmake`, `make`, `g++`) are installed with passwordless `sudo`.
  On a self-hosted runner without `sudo`, install them once:
  ```bash
  sudo apt-get install -y git python3 python3-venv clang-tidy cmake make g++
  ```
- You can also prepare a self-hosted runner ahead of time by running `install.sh` as the runner user.
  With `RUNNER_TOOL_CACHE` set to the runner's tool cache directory, the action reuses that install.

**Security for Internal Repos:**
- Use `runs-on: [self-hosted, ...]` to keep proprietary code on-premises
- All processing is local; no code transmitted externally
- Only action config files (public tools) are downloaded

## Usage

### GitHub Actions
```yaml
- name: Checkout
  uses: actions/checkout@v4

- name: Code Convention Check
  uses: SiliconLabsSoftware/devs-coding-convention-tool@main
  with:
    exclude-regex: ""           # Optional: regex pattern to exclude paths from all checks
    codespell-ignore-words: ""  # Optional: comma-separated words for codespell to ignore
    codespell-skip-paths: ""    # Optional: comma-separated glob patterns for codespell to skip
    use-docker: "false"         # Optional: "true" runs the checks in the Docker image
```

### Local (Ubuntu 24.04)

```bash
git clone https://github.com/SiliconLabsSoftware/devs-coding-convention-tool.git ./tmp/devs-coding-convention-tool
bash ./tmp/devs-coding-convention-tool/install.sh
export PATH="$HOME/.cache/devs-coding-convention-tool/bin:$PATH"
SW_REPO_DIR="$(pwd)" ACTION_REPO_DIR=./tmp/devs-coding-convention-tool \
    bash ./tmp/devs-coding-convention-tool/entrypoint.sh
```

### Local Docker

**Quick Start** (from your repo root):
```bash
# Build image
mkdir -p ./tmp
git clone https://github.com/SiliconLabsSoftware/devs-coding-convention-tool.git ./tmp/devs-coding-convention-tool
docker build -t devs-coding-convention-tool ./tmp/devs-coding-convention-tool

# Run checks
docker run --rm -v "$(pwd):/src" devs-coding-convention-tool
```

**Legacy Docker fallback** (Ubuntu 22.04 with Uncrustify 0.64):
```bash
docker build \
    -f ./tmp/devs-coding-convention-tool/Dockerfile-old \
    -t devs-coding-convention-tool:legacy-0.64 \
    ./tmp/devs-coding-convention-tool
docker run --rm -v "$(pwd):/src" devs-coding-convention-tool:legacy-0.64
```

This uses the original Uncrustify config from `tools/uncrustify/uncrustify_old.cfg`. The action's `use-docker: "true"` input continues to use the current `Dockerfile` and Uncrustify 0.84.

**With Custom Config:**
```bash
docker run --rm \
    -v "$(pwd):/src" \
    -e EXCLUDE_REGEX=".*\/generated\/.*|.*\.pb\.c" \
    -e CODESPELL_IGNORE_WORDS="his,acpi,pullrequest" \
    -e CODESPELL_SKIP_PATHS="docs/*,third_party/*" \
    devs-coding-convention-tool
```

Files modified in-place. Review: `git diff`

## Configuration

Default rules shipped with the action:

| Tool           | Config Path                       | Notes              |
| -------------- | --------------------------------- | ------------------ |
| **Uncrustify** | `tools/uncrustify/uncrustify.cfg` | Company standard   |
| **Clang-Tidy** | `tools/.clang-tidy`               | Naming conventions |
| **Codespell**  | `tools/.codespell/`               | Spell checking     |
| **Ruff**       | `tools/ruff.toml`, used as Ruff's user-level config during the run | Python linting and formatting |

### Ruff configuration

The tool provides a `ruff.toml` by default for the most useful set of lints and formatting rules. However, you can create your own project-specific configuration either in a `ruff.toml`, or the project's own `pyproject.toml`. These files will override the shared default. Copy the relevant settings from `tools/ruff.toml` and adapt them for the project. See the following configurations as an example:

```toml
# ruff.toml
line-length = 88
indent-width = 2

[lint]
extend-select = ["I"]

[format]
quote-style = "single"
```

Or put them into a `pyproject.toml`, under `[tool.ruff]`:

```toml
# pyproject.toml
[tool.ruff]
line-length = 88
indent-width = 2

[tool.ruff.lint]
extend-select = ["I"]

[tool.ruff.format]
quote-style = "single"
```

For more information on configurations and rules, see [ruff docs](https://docs.astral.sh/ruff/).

### Inputs

| Input                    | Description                      | Format                                            | Example                        |
| ------------------------ | -------------------------------- | ------------------------------------------------- | ------------------------------ |
| `exclude-regex`          | Paths to exclude from all checks | Regex (pipe-separated)                            | `.*\/generated\/.*\|.*\.pb\.c` |
| `codespell-ignore-words` | Words codespell should ignore    | Comma-separated                                   | `his,acpi,pullrequest`          |
| `codespell-skip-paths`   | Files codespell should skip      | Comma-separated globs (fnmatch-style), avoid `**` | `docs/*,third_party/*`         |
| `use-docker`             | Run checks in the Docker image   | `"true"` or `"false"` (default)                  | `"true"`                       |

#### Note:
The 00-Check-Code-Convention.yml workflow is excluded by default. It shall contain the additional ignored words.
Which would trigger the action to fail on that workflow file. If you want to use a different workflow filename,  
you must exclude that filename explicitly.

Custom inputs are applied at runtime by `handle_custom_inputs.py`, to a temporary copy of the config files.

## Reference

### Run-time Config Files

The config files reference absolute `/action/` paths. On each run, `entrypoint.sh` copies `.pre-commit-config.yaml` and `tools/` into a temporary directory and rewrites those paths to point at it:

```
<temporary directory>               # Removed when the run ends
├── .pre-commit-config.yaml         # /action/ paths rewritten; exclude-regex appended
├── config/ruff/ruff.toml           # Ruff user-level config (via XDG_CONFIG_HOME)
└── tools/
    ├── .clang-tidy
    ├── .codespell/                 # Custom ignore words and skip paths appended
    ├── ruff.toml
    └── uncrustify/

<your repository>                   # SW_REPO_DIR: github.workspace, or /src in Docker
├── (your source files)
├── CodingConventionTool.txt        # Generated report
└── code-fix.patch                  # Generated patch
```

In the Docker image the action files live in `/action/` and the tools in `/opt/devs-coding-convention-tool/`.
