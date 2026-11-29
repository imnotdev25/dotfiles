#!/usr/bin/env bash
# Installs system packages: Homebrew and the Brewfile on macOS, apt packages on Debian and Ubuntu.
# Note: macOS ships Bash 3.2, so avoid mapfile, associative arrays, and empty array expansion.
set -euo pipefail

if [[ "$EUID" -eq 0 ]]; then
    echo "Run this script as your normal user, without sudo; it will use sudo for system packages." >&2
    exit 1
fi

PACKAGES_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$HOME/.local/bin"

install_macos() {
    # Homebrew needs the Xcode Command Line Tools, which also provide the C compiler AstroNvim uses.
    if ! xcode-select -p >/dev/null 2>&1; then
        echo "Install the Xcode Command Line Tools first: xcode-select --install" >&2
        exit 1
    fi

    if ! command -v brew >/dev/null 2>&1; then
        NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    fi
    local brew_bin
    for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [[ -x "$brew_bin" ]]; then
            eval "$("$brew_bin" shellenv)"
            break
        fi
    done

    brew bundle --file "$PACKAGES_DIR/Brewfile"

    # Homebrew installs gdu as gdu-go because coreutils also ships a gdu (GNU du).
    # ~/.local/bin comes first in PATH, so this link makes gdu the disk usage analyzer AstroNvim expects.
    if command -v gdu-go >/dev/null 2>&1; then
        ln -sf "$(command -v gdu-go)" "$HOME/.local/bin/gdu"
    fi
}

# Debian moves end-of-life releases to archive.debian.org, and their packages then return 404 on the normal
# mirrors. SBC images (Armbian and others) often still ship such a release, so point apt at the archive.
use_debian_archive() {
    local f backup_dir debian_hosts='(deb|security|httpredir|ftp(\.[a-z]+)?)\.debian\.org'
    backup_dir="/etc/apt/dotfiles-backup.$(date +%Y%m%d%H%M%S)"
    for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [[ -f "$f" ]] || continue
        grep -Eq "$debian_hosts" "$f" || continue
        # Back up outside sources.list.d, where apt would warn about the extra files.
        sudo mkdir -p "$backup_dir"
        sudo cp -a "$f" "$backup_dir/"
        sudo sed -i -E "s#$debian_hosts#archive.debian.org#g" "$f"
        echo "Pointed $f at archive.debian.org (backup in $backup_dir)." >&2
    done
    echo "Debian $VERSION_CODENAME has reached end of life and gets no security updates; upgrade when you can." >&2
}

install_linux() {
    local apt=(sudo apt-get)

    # shellcheck disable=SC1091
    . /etc/os-release
    case "${VERSION_CODENAME:-}" in
        buster | bullseye)
            use_debian_archive
            "${apt[@]}" -o Acquire::Check-Valid-Until=false update
            ;;
        *)
            "${apt[@]}" update
            ;;
    esac
    "${apt[@]}" install -y \
        fish \
        fd-find \
        silversearcher-ag \
        exa \
        fzf \
        bat \
        hexyl \
        ripgrep \
        nano \
        curl \
        python3 \
        podman \
        git \
        unzip \
        build-essential

    # Optional AstroNvim helpers are not packaged in every Debian or Ubuntu release.
    local pkg
    for pkg in lazygit gdu bottom; do
        if apt-cache show "$pkg" >/dev/null 2>&1; then
            "${apt[@]}" install -y "$pkg"
        else
            echo "Skipping $pkg: not available in this release's repositories." >&2
        fi
    done

    if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
        ln -s "$(command -v fdfind)" "$HOME/.local/bin/fd"
    fi

    # Release downloads name the architecture differently: Neovim uses x86_64/arm64, cloudflared amd64/arm64.
    local nvim_arch deb_arch nvim_dir
    case "$(uname -m)" in
        x86_64 | amd64) nvim_arch=x86_64 deb_arch=amd64 ;;
        aarch64 | arm64) nvim_arch=arm64 deb_arch=arm64 ;;
        *)
            echo "Unsupported architecture: $(uname -m) (amd64 or arm64 required)." >&2
            exit 1
            ;;
    esac

    # Tailscale's script adds its apt repository, which serves the package for this architecture
    # and sets up the tailscaled service (a bare binary would not).
    curl -fsSL https://tailscale.com/install.sh | sh

    # cloudflared: the official single binary for this architecture.
    curl -fsSL -o "$HOME/.local/bin/cloudflared.tmp" \
        "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$deb_arch"
    chmod 0755 "$HOME/.local/bin/cloudflared.tmp"
    mv "$HOME/.local/bin/cloudflared.tmp" "$HOME/.local/bin/cloudflared"

    # uv: the official installer picks the build for this architecture and installs uv and uvx in ~/.local/bin,
    # which the Fish configuration already adds to PATH.
    curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh

    # AstroNvim needs Neovim 0.11+, which is newer than the Debian and Ubuntu packages, so use the official release build.
    nvim_dir="$HOME/.local/opt/nvim"
    rm -rf "$nvim_dir"
    mkdir -p "$nvim_dir"
    curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-$nvim_arch.tar.gz" \
        | tar -xzf - --strip-components=1 -C "$nvim_dir"
    ln -sf "$nvim_dir/bin/nvim" "$HOME/.local/bin/nvim"
}

case "$(uname -s)" in
    Darwin) install_macos ;;
    Linux) install_linux ;;
    *)
        echo "Unsupported operating system: $(uname -s)." >&2
        exit 1
        ;;
esac
