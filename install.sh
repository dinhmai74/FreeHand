#!/bin/sh
# Install Freehand with uv, which also provides the Python it runs on; nothing else needs to be installed first.
# A checkout uses its own .venv and links ~/.local/bin/freehand to it; other sources use an isolated uv tool.
#
#   curl -LsSf https://raw.githubusercontent.com/microsoft/FreeHand/main/install.sh | sh
#
set -eu

checkout=""
if [ -z "${FREEHAND_INSTALL_SPEC+x}" ] && [ -f "$0" ] &&
    [ -f "$(dirname -- "$0")/pyproject.toml" ]; then
    checkout="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
    spec="$checkout"
else
    spec="${FREEHAND_INSTALL_SPEC:-git+https://github.com/microsoft/FreeHand}"
fi
caller_path="$PATH"     # the PATH of the shell that ran this, which is where `freehand` is typed next

if ! command -v uv >/dev/null 2>&1; then
    echo "Installing uv (https://docs.astral.sh/uv/), which manages Freehand's Python environment..."
    if command -v curl >/dev/null 2>&1; then
        curl -LsSf https://astral.sh/uv/install.sh | sh
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- https://astral.sh/uv/install.sh | sh
    else
        echo "error: neither curl nor wget is available to download uv" >&2
        exit 1
    fi
    PATH="${XDG_BIN_HOME:-$HOME/.local/bin}:$HOME/.cargo/bin:$PATH"
    export PATH
fi

bin_dir="$HOME/.local/bin"
mkdir -p "$bin_dir"
installed="$bin_dir/freehand"
if [ -n "$checkout" ]; then
    launcher="$checkout/.venv/bin/freehand"
    if [ -e "$installed" ] && [ ! -L "$installed" ]; then
        echo "error: $installed already exists and is not a symlink; move it aside and rerun" >&2
        exit 1
    fi
    if [ -L "$installed" ] && [ -e "$installed" ] && [ "$(readlink "$installed")" != "$launcher" ]; then
        echo "error: $installed points to another installation; move it aside and rerun" >&2
        exit 1
    fi
    # Keep the checkout editable and do not remove development extras already installed in its environment.
    UV_PROJECT_ENVIRONMENT="$checkout/.venv" \
        uv sync --project "$checkout" --python 3.12 --locked --no-dev --inexact
    if [ ! -x "$launcher" ]; then
        echo "error: uv did not create the Freehand launcher at $launcher" >&2
        exit 1
    fi
    ln -sfn "$launcher" "$installed"
else
    UV_TOOL_BIN_DIR="$bin_dir" uv tool install --upgrade --python 3.12 "$spec"
fi

echo
echo "Freehand is installed at $bin_dir/freehand. Next:"
case ":$caller_path:" in
    *":$bin_dir:"*) ;;
    *)
        # uv's own installer adds the directory to the shell's startup files, which only new shells read
        if [ -f "$bin_dir/env" ]; then
            echo "  . \"$bin_dir/env\"     # or open a new terminal: $bin_dir is not on this shell's PATH yet"
        else
            echo "  uv tool update-shell   # then open a new terminal: $bin_dir is not on PATH yet"
        fi ;;
esac
echo "  freehand login      # Continue with ChatGPT (or an API key: freehand login openai | anthropic)"
echo "  cd your/project && freehand"
