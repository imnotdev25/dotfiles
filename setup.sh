#!/usr/bin/env bash
# Interactive dotfiles installer for macOS, Debian, and Ubuntu.
#
# Run it from a clone:   ./setup.sh
# or straight from GitHub (no clone needed):
#   curl -fsSL https://raw.githubusercontent.com/imnotdev25/dotfiles/master/setup.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/imnotdev25/dotfiles/master/setup.sh | bash -s -- --yes
#
# Note: macOS ships Bash 3.2, so avoid mapfile, associative arrays, and empty array expansion.
set -euo pipefail

DOTFILES_REPO="${DOTFILES_REPO:-imnotdev25/dotfiles}"
DOTFILES_REF="${DOTFILES_REF:-master}"

usage() {
    cat <<'USAGE'
Usage: setup.sh [-y|--yes] [-h|--help]

  -y, --yes   Run every step with the default answers, without the menu or prompts.
  -h, --help  Show this help.

Environment: DOTFILES_REPO (default imnotdev25/dotfiles) and DOTFILES_REF (default master)
choose what `curl | bash` downloads. NO_COLOR disables colors.
USAGE
}

ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        -y | --yes) ASSUME_YES=1 ;;
        -h | --help) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 1 ;;
    esac
done

if [[ "$EUID" -eq 0 ]]; then
    echo "Run this script as your normal user, without sudo; it will use sudo for system packages." >&2
    exit 1
fi

if ! command -v sudo >/dev/null 2>&1; then
    echo "This installer requires sudo to install system packages and change the login shell." >&2
    exit 1
fi

# `curl | bash` runs this file without the rest of the repo, so download the repo and rerun its copy.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [[ ! -f "$SCRIPT_DIR/packages/install.sh" ]]; then
    DEST="$HOME/.local/share/dotfiles"
    echo "Downloading $DOTFILES_REPO ($DOTFILES_REF) to $DEST ..."
    tmp="$(mktemp -d)"
    curl -fsSL "https://github.com/$DOTFILES_REPO/archive/$DOTFILES_REF.tar.gz" \
        | tar -xzf - --strip-components=1 -C "$tmp"
    mkdir -p "$(dirname -- "$DEST")"
    rm -rf "$DEST"
    mv "$tmp" "$DEST"
    # Under `curl | bash`, standard input is the script itself; read answers from the terminal instead.
    if { : </dev/tty; } 2>/dev/null; then
        exec bash "$DEST/setup.sh" "$@" </dev/tty
    fi
    exec bash "$DEST/setup.sh" "$@"
fi

case "$(uname -s)" in
    Darwin)
        OS=macos
        ;;
    Linux)
        if [[ ! -r /etc/os-release ]]; then
            echo "Cannot identify the operating system; this installer requires macOS, Debian, or Ubuntu." >&2
            exit 1
        fi
        # shellcheck disable=SC1091
        source /etc/os-release
        if [[ "${ID:-}" != "debian" && "${ID:-}" != "ubuntu" ]]; then
            echo "This installer supports macOS, Debian, and Ubuntu only (found: ${ID:-unknown})." >&2
            exit 1
        fi
        OS=linux
        ;;
    *)
        echo "This installer supports macOS, Debian, and Ubuntu only (found: $(uname -s))." >&2
        exit 1
        ;;
esac

INTERACTIVE=1
if [[ "$ASSUME_YES" -eq 1 || ! -t 0 ]]; then
    INTERACTIVE=0
fi

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    BOLD=$'\033[1m' DIM=$'\033[2m' RED=$'\033[31m' GREEN=$'\033[32m'
    YELLOW=$'\033[33m' BLUE=$'\033[34m' CYAN=$'\033[36m' RESET=$'\033[0m'
else
    BOLD='' DIM='' RED='' GREEN='' YELLOW='' BLUE='' CYAN='' RESET=''
fi

ok() { printf '%s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
warn() { printf '%s!%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
note() { printf '%s›%s %s\n' "$CYAN" "$RESET" "$*"; }

# ask VAR "Question" "default" [secret]: Enter keeps the default; --yes and non-terminal runs take it silently.
ask() {
    local __ask_var=$1 __ask_prompt=$2 __ask_default=${3:-} __ask_secret=${4:-} __ask_hint __ask_reply=''
    __ask_hint=$__ask_default
    if [[ -n "$__ask_secret" && -n "$__ask_default" ]]; then
        __ask_hint='keep current'
    fi
    if [[ "$INTERACTIVE" -eq 1 ]]; then
        printf '%s?%s %s%s: ' "$CYAN" "$RESET" "$__ask_prompt" "${__ask_hint:+ ${DIM}[$__ask_hint]${RESET}}"
        if [[ -n "$__ask_secret" ]]; then
            read -r -s __ask_reply || true
            echo
        else
            read -r __ask_reply || true
        fi
    fi
    printf -v "$__ask_var" '%s' "${__ask_reply:-$__ask_default}"
}

BREW=''
load_brew() {
    local brew_bin
    for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [[ -x "$brew_bin" ]]; then
            BREW="$brew_bin"
            eval "$("$brew_bin" shellenv)"
            return 0
        fi
    done
}

if [[ "$OS" == macos ]]; then
    load_brew
    LIST_TOOL=eza
else
    LIST_TOOL=exa
fi

mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"

# Fish helpers. The first argument after `fish -c` is a placeholder so later arguments may start with "-".
fish_get() {
    fish -c 'set -l name $argv[2]; set -q $name; and printf "%s" $$name' _ "$1" 2>/dev/null || true
}

fish_set_universal() {
    # The value travels in an environment variable, so quotes and "$" in it are never parsed as Fish code.
    __DOTFILES_VALUE="$2" fish -c 'set -eg -- $argv[2] 2>/dev/null; set -Ux -- $argv[2] $__DOTFILES_VALUE' _ "$1"
}

npm_local() {
    # Install into ~/.local, so no system-wide or Homebrew global packages, using the nvm.fish Node.js.
    fish -c 'nvm use --silent $nvm_default_version >/dev/null 2>&1; npm install --global --prefix "$HOME/.local" $argv[2..-1]' _ "$@"
}

# ---------------------------------------------------------------------------- steps

step_packages() {
    # Homebrew and packages/Brewfile on macOS; apt packages, uv, cloudflared, Tailscale, and Neovim on Linux.
    bash "$SCRIPT_DIR/packages/install.sh"
}

step_fish() {
    fish -c 'curl -sL https://raw.githubusercontent.com/jorgebucaran/fisher/main/functions/fisher.fish | source; and fisher install jorgebucaran/fisher'
    fish -c 'fisher install jorgebucaran/nvm.fish; and nvm install latest; and set --universal nvm_default_version latest'
    if [[ -d "$HOME/.local/share/omf" ]]; then
        note "Oh My Fish is already installed."
    else
        curl -fsSL https://raw.githubusercontent.com/oh-my-fish/oh-my-fish/master/bin/install | fish
    fi

    local fish_config_dir="$HOME/.config/fish"
    mkdir -p "$fish_config_dir/conf.d" "$fish_config_dir/functions" "$fish_config_dir/completions"
    install -m 0644 "$SCRIPT_DIR"/fish/functions/*.fish "$fish_config_dir/functions/"
    install -m 0755 "$SCRIPT_DIR/scripts/ai-chat.py" "$HOME/.local/bin/ai-chat"
    if command -v uv >/dev/null 2>&1; then
        uv generate-shell-completion fish >"$fish_config_dir/completions/uv.fish"
    fi

    local gencomp_tools="fd ag $LIST_TOOL fzf rg nano curl python3 podman tailscale tailscaled cloudflared node npm nvm nvim lazygit"
    fish -c "fish_add_path --prepend \"\$HOME/.local/bin\"; and fisher install ryotako/fish-completion-generator PatrickF1/fzf.fish; and gencomp fish $gencomp_tools"

    {
        if [[ -n "$BREW" ]]; then
            echo "$BREW shellenv | source"
        fi
        cat <<'FISH_CONFIG'
fish_add_path --prepend "$HOME/.local/bin"

set -gx FZF_DEFAULT_COMMAND 'fd --hidden --strip-cwd-prefix --exclude .git'
fzf_configure_bindings --directory=ctrl-t
FISH_CONFIG
    } >"$fish_config_dir/conf.d/dotfiles-setup.fish"

    local fish_path current_shell
    fish_path="$(command -v fish)"
    if [[ "$OS" == macos ]]; then
        # macOS only allows login shells listed in /etc/shells.
        if ! grep -Fxq "$fish_path" /etc/shells; then
            echo "$fish_path" | sudo tee -a /etc/shells >/dev/null
        fi
        current_shell="$(dscl . -read "/Users/$USER" UserShell | awk '{print $2}')"
    else
        current_shell="$(getent passwd "$USER" | cut -d: -f7)"
    fi
    if [[ "$current_shell" != "$fish_path" ]]; then
        sudo chsh -s "$fish_path" "$USER"
    fi
}

step_ai_clis() {
    npm_local @kilocode/cli @opencode-ai/cli @onkernel/cli
    npm_local --ignore-scripts @earendil-works/pi-coding-agent
    if [[ -x "$HOME/.local/bin/opencode2" && ! -e "$HOME/.local/bin/opencode" ]]; then
        ln -s opencode2 "$HOME/.local/bin/opencode"
    fi

    if command -v claude >/dev/null 2>&1; then
        note "Claude Code is already installed: $(command -v claude)"
    else
        curl -fsSL https://claude.ai/install.sh | bash
    fi
    # macOS gets Codex from the Brewfile cask; elsewhere use npm.
    if command -v codex >/dev/null 2>&1; then
        note "Codex is already installed: $(command -v codex)"
    else
        npm_local @openai/codex
    fi

    fish -c 'functions -q gencomp; and gencomp fish $argv[2..-1]; or true' _ claude codex kilo opencode pi kernel
}

step_claude() {
    local base_url token haiku sonnet opus
    note "Saved as Fish universal variables (set -Ux), so every new shell and Claude Code sees them."
    ask base_url "Gateway base URL (ANTHROPIC_BASE_URL)" "$(fish_get ANTHROPIC_BASE_URL)"
    ask token "Gateway token (ANTHROPIC_AUTH_TOKEN)" "$(fish_get ANTHROPIC_AUTH_TOKEN)" secret
    ask haiku "Haiku model (ANTHROPIC_DEFAULT_HAIKU_MODEL)" claude-haiku-5.5
    ask sonnet "Sonnet model (ANTHROPIC_DEFAULT_SONNET_MODEL)" claude-sonnet-5.5
    ask opus "Opus model (ANTHROPIC_DEFAULT_OPUS_MODEL)" claude-opus-5.5

    set_universal_if_given ANTHROPIC_BASE_URL "$base_url"
    set_universal_if_given ANTHROPIC_AUTH_TOKEN "$token"
    set_universal_if_given ANTHROPIC_DEFAULT_HAIKU_MODEL "$haiku"
    set_universal_if_given ANTHROPIC_DEFAULT_SONNET_MODEL "$sonnet"
    set_universal_if_given ANTHROPIC_DEFAULT_OPUS_MODEL "$opus"
}

set_universal_if_given() {
    if [[ -n "$2" ]]; then
        fish_set_universal "$1" "$2"
        ok "Set $1"
    else
        warn "Left $1 unset (no value given)."
    fi
}

step_codex() {
    if ! command -v uv >/dev/null 2>&1; then
        echo "uv is required for this step; run the System packages step first." >&2
        return 1
    fi
    # Defaults for the gateway come from the Claude settings, since both usually point at the same LiteLLM proxy.
    DOTFILES_GATEWAY_URL="$(fish_get ANTHROPIC_BASE_URL)" \
        DOTFILES_GATEWAY_TOKEN="$(fish_get ANTHROPIC_AUTH_TOKEN)" \
        DOTFILES_INTERACTIVE="$INTERACTIVE" \
        uv run --quiet --script "$SCRIPT_DIR/scripts/codex-config.py"
}

step_mcp() {
    local context7_url=https://mcp.context7.com/mcp/oauth kernel_url=https://mcp.onkernel.com/mcp
    if command -v claude >/dev/null 2>&1; then
        if ! claude mcp get context7 >/dev/null 2>&1; then
            claude mcp add --scope user --transport http context7 "$context7_url"
        fi
        if ! claude mcp get kernel >/dev/null 2>&1; then
            kernel mcp install --target claude-code
        fi
        ok "Claude Code: context7 and kernel MCP servers"
    else
        warn "Claude Code is not installed; skipped its MCP servers."
    fi

    if command -v codex >/dev/null 2>&1; then
        # `kernel mcp install` has no Codex target, so add Kernel's hosted server directly.
        if ! codex mcp get context7 >/dev/null 2>&1; then
            codex mcp add context7 --url "$context7_url"
        fi
        if ! codex mcp get kernel >/dev/null 2>&1; then
            codex mcp add kernel --url "$kernel_url"
        fi
        ok "Codex: context7 and kernel MCP servers"
    else
        warn "Codex is not installed; skipped its MCP servers."
    fi

    # Firecrawl CLI and its skills for every detected agent; browser sign-in only when not signed in yet.
    local auth_flag=--browser
    if command -v firecrawl >/dev/null 2>&1 && firecrawl status 2>/dev/null | grep Authenticated >/dev/null; then
        auth_flag=--skip-auth
    fi
    fish -c 'nvm use --silent $nvm_default_version >/dev/null 2>&1; npx -y firecrawl-cli@latest init --all $argv[2]' _ "$auth_flag"
    ok "Firecrawl CLI and skills"

    note "Context7 and Kernel sign in with OAuth: run /mcp in Claude Code, and"
    note "'codex mcp login context7' and 'codex mcp login kernel' for Codex."
}

step_neovim() {
    # Install the AstroNvim starter template only when there is no existing Neovim config.
    local nvim_config="$HOME/.config/nvim" backup_suffix dir
    if [[ -e "$nvim_config" ]]; then
        note "Skipping AstroNvim: $nvim_config already exists. Move it aside and rerun to install AstroNvim."
        return 0
    fi
    # Plugin data from a previous config can conflict with AstroNvim, so back it up.
    backup_suffix="bak.$(date +%Y%m%d%H%M%S)"
    for dir in "$HOME/.local/share/nvim" "$HOME/.local/state/nvim" "$HOME/.cache/nvim"; do
        if [[ -e "$dir" ]]; then
            mv "$dir" "$dir.$backup_suffix"
            note "Backed up $dir to $dir.$backup_suffix"
        fi
    done
    git clone --depth 1 https://github.com/AstroNvim/template "$nvim_config"
    rm -rf "$nvim_config/.git"
    # Install plugins now so the first launch is ready to use.
    nvim --headless '+Lazy! sync' +qa \
        || warn "AstroNvim plugin sync did not finish; it will resume the next time you start nvim."
}

step_nano() {
    curl -fsSL https://raw.githubusercontent.com/galenguyer/nano-syntax-highlighting/master/install.sh | bash

    local nanorc="$HOME/.nanorc"
    if ! grep -Fq '# >>> dotfiles setup >>>' "$nanorc" 2>/dev/null; then
        cat >>"$nanorc" <<'NANO_CONFIG'

# >>> dotfiles setup >>>
set titlecolor brightwhite,blue
set statuscolor brightwhite,green
set errorcolor brightwhite,red
set selectedcolor brightwhite,magenta
set stripecolor ,yellow
set numbercolor cyan
set keycolor cyan
set functioncolor green
set linenumbers
set mouse
set tabstospaces
set tabsize 2
set jumpyscrolling
set autoindent
set matchbrackets "(<[{)>]}"
# <<< dotfiles setup <<<
NANO_CONFIG
    fi
}

# ---------------------------------------------------------------------------- menu

STEPS=(step_packages step_fish step_ai_clis step_claude step_codex step_mcp step_neovim step_nano)
LABELS=(
    "System packages (Homebrew or apt, uv, cloudflared, Tailscale)"
    "Fish shell: Fisher, Oh My Fish, nvm.fish with Node.js, functions, login shell"
    "AI CLIs: Claude Code, Codex, Kilo Code, OpenCode, Pi, Kernel"
    "Claude Code gateway settings (ANTHROPIC_* Fish universal variables)"
    "Codex LiteLLM provider and profiles (~/.codex/config.toml)"
    "MCP servers and skills: Context7, Kernel, Firecrawl"
    "Neovim with AstroNvim"
    "Nano syntax highlighting and settings"
)
SELECTED=(1 1 1 1 1 1 1 1)

menu() {
    local choice n i mark
    while true; do
        printf '\n%sChoose what to set up%s\n' "$BOLD" "$RESET"
        for i in "${!STEPS[@]}"; do
            if [[ "${SELECTED[i]}" -eq 1 ]]; then
                mark="${GREEN}[x]${RESET}"
            else
                mark="${DIM}[ ]${RESET}"
            fi
            printf '  %s %s%d%s  %s\n' "$mark" "$CYAN" $((i + 1)) "$RESET" "${LABELS[i]}"
        done
        printf '\n%sToggle numbers (e.g. "4 5"), a = all, n = none, Enter = start, q = quit:%s ' "$DIM" "$RESET"
        read -r choice || choice=q
        case "$choice" in
            '') return 0 ;;
            q | Q) echo "Nothing installed."; exit 0 ;;
            a | A) for i in "${!STEPS[@]}"; do SELECTED[i]=1; done ;;
            n | N) for i in "${!STEPS[@]}"; do SELECTED[i]=0; done ;;
            *)
                for n in $choice; do
                    if [[ "$n" =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#STEPS[@]})); then
                        SELECTED[n - 1]=$((1 - SELECTED[n - 1]))
                    else
                        warn "Ignoring '$n': pick a number from 1 to ${#STEPS[@]}."
                    fi
                done
                ;;
        esac
    done
}

printf '\n%s%s dotfiles %s %s%s %s · %s%s\n' "$BOLD" "$BLUE" "$RESET" "$DIM" "$OS" "$(uname -m)" "$SCRIPT_DIR" "$RESET"
if [[ "$INTERACTIVE" -eq 1 ]]; then
    menu
fi

PASSED='' FAILED=''
for i in "${!STEPS[@]}"; do
    if [[ "${SELECTED[i]}" -ne 1 ]]; then
        continue
    fi
    printf '\n%s%s━━ %s%s\n' "$BOLD" "$BLUE" "${LABELS[i]}" "$RESET"
    # Each step runs in its own subshell, so one failure is reported and the remaining steps still run.
    set +e
    (set -e; "${STEPS[i]}")
    rc=$?
    set -e
    if [[ "$rc" -eq 0 ]]; then
        PASSED="$PASSED  ${GREEN}✔${RESET} ${LABELS[i]}"$'\n'
    else
        FAILED="$FAILED  ${RED}✘${RESET} ${LABELS[i]} (exit $rc)"$'\n'
    fi
    if [[ "${STEPS[i]}" == step_packages && "$OS" == macos ]]; then
        load_brew # packages/install.sh may have just installed Homebrew.
    fi
done

printf '\n%sSummary%s\n%s%s' "$BOLD" "$RESET" "$PASSED" "$FAILED"
if [[ -z "$PASSED$FAILED" ]]; then
    echo "  Nothing selected."
fi
echo
note "Log out and back in so Fish becomes your login shell."
if [[ "$OS" == macos ]]; then
    note "Set your terminal font to 'JetBrainsMono Nerd Font' (use iTerm2, WezTerm, Kitty, or Ghostty for true color)."
    note "Run 'podman machine init && podman machine start' before using Podman."
    note "Run 'sudo brew services start tailscale' and then 'tailscale up' to connect Tailscale."
else
    note "Run 'sudo tailscale up' to connect Tailscale."
fi

if [[ -n "$FAILED" ]]; then
    warn "Some steps failed; scroll up for the error, fix it, and rerun those steps from the menu."
    exit 1
fi
