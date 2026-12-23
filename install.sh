#!/usr/bin/env bash
# Unified, idempotent installer for https://github.com/XezXey/vim
# Designed for reproducible deployment across many Linux machines (with or without sudo).
#
# Clone & install:
#   git clone https://github.com/XezXey/vim.git ~/.vim && ~/.vim/install.sh
#
# Fleet update:
#   ~/.vim/install.sh --update

set -eu
if [ -n "${BASH_VERSION:-}" ]; then
  # shellcheck disable=SC3040
  set -o pipefail
fi

REPO_URL="${VIM_REPO_URL:-https://github.com/XezXey/vim.git}"
REPO_BRANCH="${VIM_REPO_BRANCH:-}"
VIM_DIR="${VIM_DIR:-$HOME/.vim}"
NVIM_MIN="0.10"
FZF_MIN="0.48"
NODE_MIN_MAJOR="18"
BACKUP_TS="$(date +%Y%m%d_%H%M%S)"
BACKUPS_CREATED=""

# Detect whether running from inside a cloned repo
SCRIPT_PATH="$0"
if [ -n "${BASH_SOURCE:-}" ]; then
  SCRIPT_PATH="${BASH_SOURCE[0]}"
fi
RUNNING_FROM_REPO=0
if [ -f "$SCRIPT_PATH" ]; then
  SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd || true)"
  if [ -n "$SCRIPT_DIR" ] && [ -d "$SCRIPT_DIR/install/config/nvim-config" ]; then
    VIM_DIR="$SCRIPT_DIR"
    RUNNING_FROM_REPO=1
  fi
fi

# Default options
MODE_UPDATE=0
FORCE_USER_ONLY=0
UPGRADE_NVIM=0
DO_APT=1
DO_NVIM=1
DO_FZF=1
DO_RG=1
DO_LF=1
DO_UV=1
DO_NODE=1
DO_EXTRAS=0
DO_OMZ=1
DO_ZSH_PLUGINS=1
DO_GITCONFIG=1
DO_NPM=1
DO_PLUGINS=1
DO_CHSH=1
DO_EXEC_ZSH=0
LINK_MODE="symlink"
DRY_RUN=0

# Privilege state (resolved automatically)
HAS_PRIV=0
SUDO_CMD=""
BIN_PREFIX="$HOME/.local"

log()  { printf '==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run]'
    for arg in "$@"; do
      printf ' %s' "$arg"
    done
    printf '\n'
    return 0
  fi
  "$@"
}

run_priv() {
  if [ -n "$SUDO_CMD" ]; then
    run "$SUDO_CMD" "$@"
  else
    run "$@"
  fi
}

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Reproducible, idempotent setup for Neovim, Zsh, Oh-My-Zsh, Tmux, fzf, lf, uv, and LSP tools.
Auto-detects root / sudo / non-root and installs binaries into /usr/local or ~/.local.

Options:
  --update           Pull latest repo and refresh configs, zsh plugins, npm tools, and nvim plugins (skips apt/chsh)
  --user-only        Never use sudo; install missing binaries into ~/.local and ~/.nvm
  --no-sudo          Alias for --user-only
  --extras           Also install extra CLI tools (dust, delta, lazygit, btop, nvitop)
  --upgrade-nvim     Force-install latest official Neovim GitHub release
  --no-apt           Skip apt package installation
  --no-nvim          Skip Neovim installation/check
  --no-fzf           Skip fzf installation/check
  --no-lf            Skip lf file manager installation
  --no-uv            Skip uv Python package manager installation
  --no-node          Skip Node.js / nvm installation
  --no-omz           Skip Oh-My-Zsh installation
  --no-zsh-plugins   Skip pre-cloning ~/.zsh/* plugins
  --no-gitconfig     Skip adding shared gitconfig include
  --no-npm           Skip global npm packages (pyright, vscode-langservers-extracted, tree-sitter-cli)
  --no-plugins       Skip headless Neovim plugin sync (+Lazy! sync)
  --no-chsh          Skip changing default login shell to zsh
  --copy             Copy nvim-config and dotfiles instead of symlinking
  --exec             Start zsh via 'exec zsh' at the end (interactive TTY only)
  --repo <url>       Git repo URL when bootstrapping remotely (default: $REPO_URL)
  --branch <name>    Git branch to clone
  --dir <path>       Target directory (default: $VIM_DIR)
  --dry-run          Preview actions without modifying the system
  -h, --help         Show this help message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --update)
      MODE_UPDATE=1
      DO_APT=0
      DO_CHSH=0
      ;;
    --user-only|--no-sudo)
      FORCE_USER_ONLY=1
      DO_APT=0
      ;;
    --extras)          DO_EXTRAS=1 ;;
    --upgrade-nvim)    UPGRADE_NVIM=1 ;;
    --no-apt)          DO_APT=0 ;;
    --no-nvim)         DO_NVIM=0 ;;
    --no-fzf)          DO_FZF=0 ;;
    --no-lf)           DO_LF=0 ;;
    --no-uv)           DO_UV=0 ;;
    --no-node)         DO_NODE=0 ;;
    --no-omz)          DO_OMZ=0 ;;
    --no-zsh-plugins)  DO_ZSH_PLUGINS=0 ;;
    --no-gitconfig)    DO_GITCONFIG=0 ;;
    --no-npm)          DO_NPM=0 ;;
    --no-plugins)      DO_PLUGINS=0 ;;
    --no-chsh)         DO_CHSH=0 ;;
    --copy)            LINK_MODE="copy" ;;
    --exec)            DO_EXEC_ZSH=1 ;;
    --repo)
      [ $# -ge 2 ] || die "--repo requires a value"
      REPO_URL="$2"
      shift
      ;;
    --branch)
      [ $# -ge 2 ] || die "--branch requires a value"
      REPO_BRANCH="$2"
      shift
      ;;
    --dir)
      [ $# -ge 2 ] || die "--dir requires a value"
      VIM_DIR="$2"
      shift
      ;;
    --dry-run)         DRY_RUN=1 ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --help for usage)"
      ;;
  esac
  shift
done

# Ensure user-local bins are visible throughout the run
export PATH="$HOME/.local/bin:$HOME/.fzf/bin:$PATH"

# ------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------
version_lt() {
  [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ] && \
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$1" ]
}

extract_semver() {
  printf '%s\n' "$1" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true
}

# Fetch latest GitHub release tag via HTTP redirect (avoids 60 req/hr API rate limit)
github_latest_tag() {
  repo="$1"
  url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' --max-time 15 "https://github.com/${repo}/releases/latest" 2>/dev/null || true)"
  tag="${url##*/}"
  if [ -n "$tag" ] && [ "$tag" != "latest" ]; then
    printf '%s\n' "$tag"
  fi
}

install_bin_file() {
  src="$1"
  name="$2"
  if [ "$HAS_PRIV" -eq 1 ]; then
    run_priv mkdir -p "$BIN_PREFIX/bin"
    run_priv install -m 0755 "$src" "$BIN_PREFIX/bin/$name"
  else
    run mkdir -p "$BIN_PREFIX/bin"
    run install -m 0755 "$src" "$BIN_PREFIX/bin/$name"
  fi
}

symlink_bin_file() {
  src="$1"
  name="$2"
  if [ "$HAS_PRIV" -eq 1 ]; then
    run_priv mkdir -p "$BIN_PREFIX/bin"
    run_priv ln -sf "$src" "$BIN_PREFIX/bin/$name"
  else
    run mkdir -p "$BIN_PREFIX/bin"
    run ln -sf "$src" "$BIN_PREFIX/bin/$name"
  fi
}

# Download a .tar.gz archive, extract a single binary named $3, and install into $BIN_PREFIX/bin
install_tarball_bin() {
  label="$1"
  url="$2"
  bin_name="$3"

  log "Installing $label into $BIN_PREFIX/bin..."
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[dry-run] download $url -> $BIN_PREFIX/bin/$bin_name"
    return 0
  fi

  tmpdir="$(mktemp -d)"
  if ! curl -fsSL --max-time 60 "$url" -o "$tmpdir/pkg.tar.gz"; then
    warn "Failed to download $label from $url"
    rm -rf "$tmpdir"
    return 0
  fi
  if ! tar -C "$tmpdir" -xzf "$tmpdir/pkg.tar.gz"; then
    warn "Failed to extract $label archive"
    rm -rf "$tmpdir"
    return 0
  fi
  found_bin="$(find "$tmpdir" -maxdepth 3 -type f -name "$bin_name" | head -n1)"
  if [ -n "$found_bin" ]; then
    install_bin_file "$found_bin" "$bin_name"
  else
    warn "Binary '$bin_name' not found in $label archive"
  fi
  rm -rf "$tmpdir"
}

load_nvm_if_present() {
  if [ -s "$HOME/.nvm/nvm.sh" ]; then
    export NVM_DIR="$HOME/.nvm"
    # shellcheck disable=SC1091
    . "$NVM_DIR/nvm.sh" >/dev/null 2>&1 || true
  fi
}

get_node_major() {
  if command -v node >/dev/null 2>&1; then
    node -v 2>/dev/null | sed -n 's/^v\([0-9][0-9]*\).*/\1/p'
  fi
}

detect_privileges() {
  if [ "$FORCE_USER_ONLY" -eq 1 ]; then
    HAS_PRIV=0
    SUDO_CMD=""
    BIN_PREFIX="$HOME/.local"
    info "Privilege mode: user-only (installing user binaries into $BIN_PREFIX)"
    return 0
  fi

  if [ "$(id -u)" -eq 0 ]; then
    HAS_PRIV=1
    SUDO_CMD=""
    BIN_PREFIX="/usr/local"
    info "Privilege mode: root (system prefix: $BIN_PREFIX)"
  elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    HAS_PRIV=1
    SUDO_CMD="sudo"
    BIN_PREFIX="/usr/local"
    info "Privilege mode: passwordless sudo (system prefix: $BIN_PREFIX)"
  elif [ "$DO_APT" -eq 1 ] && [ -t 0 ] && command -v sudo >/dev/null 2>&1; then
    if [ "$DRY_RUN" -eq 1 ]; then
      HAS_PRIV=1
      SUDO_CMD="sudo"
      BIN_PREFIX="/usr/local"
      info "Privilege mode: interactive sudo (dry-run, system prefix: $BIN_PREFIX)"
    else
      log "Requesting sudo for system packages (press Ctrl+C or re-run with --user-only to skip)..."
      if sudo -v; then
        HAS_PRIV=1
        SUDO_CMD="sudo"
        BIN_PREFIX="/usr/local"
        info "Privilege mode: sudo (system prefix: $BIN_PREFIX)"
      else
        warn "sudo unavailable — falling back to user-only mode ($HOME/.local)."
        HAS_PRIV=0
        SUDO_CMD=""
        BIN_PREFIX="$HOME/.local"
        DO_APT=0
      fi
    fi
  else
    HAS_PRIV=0
    SUDO_CMD=""
    BIN_PREFIX="$HOME/.local"
    DO_APT=0
    info "Privilege mode: non-root/non-interactive (installing user binaries into $BIN_PREFIX)"
  fi
}

backup_path() {
  dst="$1"
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    bak="${dst}.bak.${BACKUP_TS}"
    i=1
    while [ -e "$bak" ] || [ -L "$bak" ]; do
      bak="${dst}.bak.${BACKUP_TS}.${i}"
      i=$((i + 1))
    done
    info "Backing up $dst -> $bak"
    run mv "$dst" "$bak"
    if [ "$DRY_RUN" -eq 0 ]; then
      BACKUPS_CREATED="${BACKUPS_CREATED}${bak}\n"
    fi
  fi
}

link_path() {
  src="$1"
  dst="$2"
  [ -e "$src" ] || die "Source path does not exist: $src"

  run mkdir -p "$(dirname "$dst")"

  if [ -L "$dst" ]; then
    current_target="$(readlink "$dst" 2>/dev/null || true)"
    if [ "$current_target" = "$src" ]; then
      info "[ok]     $dst -> $src (already linked)"
      return 0
    fi
  fi

  backup_path "$dst"
  run ln -s "$src" "$dst"
  info "[linked] $dst -> $src"
}

copy_dir() {
  src="$1"
  dst="$2"
  [ -d "$src" ] || die "Source directory does not exist: $src"

  run mkdir -p "$(dirname "$dst")"
  backup_path "$dst"
  run cp -a "$src" "$dst"
  info "[copied] $src -> $dst"
}

# ------------------------------------------------------------------------------
# 0. Privilege detection
# ------------------------------------------------------------------------------
log "Starting XezXey/vim setup (repo dir: $VIM_DIR)"
detect_privileges

# ------------------------------------------------------------------------------
# 1. System packages (Debian/Ubuntu apt when privileged)
# ------------------------------------------------------------------------------
if [ "$DO_APT" -eq 1 ]; then
  if ! command -v apt-get >/dev/null 2>&1; then
    info "apt-get not found; skipping apt packages (will use direct binary fallbacks where possible)."
  elif [ "$HAS_PRIV" -eq 1 ]; then
    ctags_pkg="exuberant-ctags"
    if apt-cache show universal-ctags >/dev/null 2>&1; then
      ctags_pkg="universal-ctags"
    fi

    wanted_pkgs="zsh tmux curl ripgrep git unzip build-essential fd-find bat xclip rsync htop tree ncdu $ctags_pkg"
    if [ "$DO_EXTRAS" -eq 1 ] && apt-cache show btop >/dev/null 2>&1; then
      wanted_pkgs="$wanted_pkgs btop"
    fi

    missing_pkgs=""
    for pkg in $wanted_pkgs; do
      if ! dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
        missing_pkgs="$missing_pkgs $pkg"
      fi
    done

    if [ -n "$missing_pkgs" ]; then
      log "Installing missing apt packages:$missing_pkgs"
      run_priv env DEBIAN_FRONTEND=noninteractive apt-get update -qq
      # shellcheck disable=SC2086
      run_priv env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $missing_pkgs
    else
      info "All core apt packages already installed."
    fi
  fi
fi

# Provide `fd` and `bat` symlinks if Debian/Ubuntu installed `fdfind` / `batcat`
if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
  log "Symlinking /usr/bin/fdfind -> $BIN_PREFIX/bin/fd"
  symlink_bin_file /usr/bin/fdfind fd
fi
if command -v batcat >/dev/null 2>&1 && ! command -v bat >/dev/null 2>&1; then
  log "Symlinking /usr/bin/batcat -> $BIN_PREFIX/bin/bat"
  symlink_bin_file /usr/bin/batcat bat
fi

# ------------------------------------------------------------------------------
# 2. Neovim >= 0.10 (official GitHub release -> /usr/local or ~/.local)
# ------------------------------------------------------------------------------
install_nvim_release() {
  os="$(uname -s)"
  arch="$(uname -m)"
  [ "$os" = "Linux" ] || { warn "Automatic Neovim tarball install is Linux-only (detected $os)."; return 0; }
  case "$arch" in
    x86_64|amd64)  nvim_arch="x86_64" ;;
    aarch64|arm64) nvim_arch="arm64" ;;
    *)
      warn "Unsupported architecture for Neovim tarball: $arch"
      return 0
      ;;
  esac

  url="https://github.com/neovim/neovim/releases/latest/download/nvim-linux-${nvim_arch}.tar.gz"
  log "Installing latest Neovim release ($nvim_arch) into $BIN_PREFIX..."
  if [ "$DRY_RUN" -eq 1 ]; then
    info "[dry-run] curl -fsSL $url | tar -C $BIN_PREFIX --strip-components=1 -xzf -"
    return 0
  fi

  tmpdir="$(mktemp -d)"
  curl -fsSL "$url" -o "$tmpdir/nvim.tar.gz"
  if [ "$HAS_PRIV" -eq 1 ]; then
    run_priv mkdir -p "$BIN_PREFIX"
    run_priv tar -C "$BIN_PREFIX" --strip-components=1 -xzf "$tmpdir/nvim.tar.gz"
  else
    mkdir -p "$BIN_PREFIX"
    tar -C "$BIN_PREFIX" --strip-components=1 -xzf "$tmpdir/nvim.tar.gz"
  fi
  rm -rf "$tmpdir"
}

if [ "$DO_NVIM" -eq 1 ]; then
  nvim_ver=""
  if command -v nvim >/dev/null 2>&1; then
    nvim_ver="$(extract_semver "$(nvim --version 2>/dev/null | head -n1)")"
  fi
  if [ "$UPGRADE_NVIM" -eq 1 ]; then
    install_nvim_release
  elif [ -n "$nvim_ver" ] && ! version_lt "$nvim_ver" "$NVIM_MIN"; then
    info "Neovim $nvim_ver already installed (>= $NVIM_MIN), skipping."
  else
    install_nvim_release
  fi
fi

# ------------------------------------------------------------------------------
# 3. Core standalone binaries: fzf >= 0.48, rg (fallback), lf, uv
# ------------------------------------------------------------------------------
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"

if [ "$DO_FZF" -eq 1 ]; then
  fzf_ver=""
  if command -v fzf >/dev/null 2>&1; then
    fzf_ver="$(extract_semver "$(fzf --version 2>/dev/null | head -n1)")"
  fi
  if [ -n "$fzf_ver" ] && ! version_lt "$fzf_ver" "$FZF_MIN"; then
    info "fzf $fzf_ver already installed (>= $FZF_MIN), skipping."
  elif [ "$OS_NAME" = "Linux" ]; then
    case "$ARCH_NAME" in
      x86_64|amd64)  fzf_arch="amd64" ;;
      aarch64|arm64) fzf_arch="arm64" ;;
      *)             fzf_arch="" ;;
    esac
    if [ -n "$fzf_arch" ]; then
      tag="$(github_latest_tag "junegunn/fzf")"
      if [ -n "$tag" ]; then
        ver="${tag#v}"
        install_tarball_bin "fzf ${ver}" \
          "https://github.com/junegunn/fzf/releases/download/${tag}/fzf-${ver}-linux_${fzf_arch}.tar.gz" \
          "fzf"
      fi
    fi
  fi
fi

if [ "$DO_RG" -eq 1 ] && ! command -v rg >/dev/null 2>&1 && [ "$OS_NAME" = "Linux" ]; then
  if [ "$ARCH_NAME" = "x86_64" ] || [ "$ARCH_NAME" = "amd64" ]; then
    tag="$(github_latest_tag "BurntSushi/ripgrep")"
    if [ -n "$tag" ]; then
      ver="${tag#v}"
      install_tarball_bin "ripgrep ${ver}" \
        "https://github.com/BurntSushi/ripgrep/releases/download/${tag}/ripgrep-${ver}-x86_64-unknown-linux-musl.tar.gz" \
        "rg"
    fi
  fi
fi

if [ "$DO_LF" -eq 1 ]; then
  if command -v lf >/dev/null 2>&1; then
    info "lf already installed, skipping."
  elif [ "$OS_NAME" = "Linux" ]; then
    case "$ARCH_NAME" in
      x86_64|amd64)  lf_arch="amd64" ;;
      aarch64|arm64) lf_arch="arm64" ;;
      *)             lf_arch="" ;;
    esac
    if [ -n "$lf_arch" ]; then
      install_tarball_bin "lf" \
        "https://github.com/gokcehan/lf/releases/latest/download/lf-linux-${lf_arch}.tar.gz" \
        "lf"
    fi
  fi
fi

if [ "$DO_UV" -eq 1 ]; then
  if command -v uv >/dev/null 2>&1; then
    info "uv already installed ($(uv --version 2>/dev/null | head -n1)), skipping."
  else
    log "Installing uv into $BIN_PREFIX/bin..."
    if [ "$DRY_RUN" -eq 1 ]; then
      info "[dry-run] curl -LsSf https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 UV_INSTALL_DIR=$BIN_PREFIX/bin sh"
    elif [ "$HAS_PRIV" -eq 1 ]; then
      curl -LsSf https://astral.sh/uv/install.sh | run_priv env UV_NO_MODIFY_PATH=1 UV_INSTALL_DIR="$BIN_PREFIX/bin" sh
    else
      mkdir -p "$BIN_PREFIX/bin"
      curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 UV_INSTALL_DIR="$BIN_PREFIX/bin" sh
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 4. Optional extras (--extras): dust, delta, lazygit, btop, nvitop
# ------------------------------------------------------------------------------
if [ "$DO_EXTRAS" -eq 1 ]; then
  log "Installing optional --extras CLI tools..."

  if ! command -v dust >/dev/null 2>&1 && [ "$OS_NAME" = "Linux" ]; then
    case "$ARCH_NAME" in
      x86_64|amd64)  dust_arch="x86_64" ;;
      aarch64|arm64) dust_arch="aarch64" ;;
      *)             dust_arch="" ;;
    esac
    if [ -n "$dust_arch" ]; then
      tag="$(github_latest_tag "bootandy/dust")"
      [ -n "$tag" ] && install_tarball_bin "dust ${tag}" \
        "https://github.com/bootandy/dust/releases/download/${tag}/dust-${tag}-${dust_arch}-unknown-linux-musl.tar.gz" \
        "dust"
    fi
  else
    info "dust already installed, skipping."
  fi

  if ! command -v delta >/dev/null 2>&1 && [ "$OS_NAME" = "Linux" ]; then
    case "$ARCH_NAME" in
      x86_64|amd64)  delta_target="x86_64-unknown-linux-musl" ;;
      aarch64|arm64) delta_target="aarch64-unknown-linux-gnu" ;;
      *)             delta_target="" ;;
    esac
    if [ -n "$delta_target" ]; then
      tag="$(github_latest_tag "dandavison/delta")"
      [ -n "$tag" ] && install_tarball_bin "delta ${tag}" \
        "https://github.com/dandavison/delta/releases/download/${tag}/delta-${tag}-${delta_target}.tar.gz" \
        "delta"
    fi
  else
    info "delta already installed, skipping."
  fi

  if ! command -v lazygit >/dev/null 2>&1 && [ "$OS_NAME" = "Linux" ]; then
    case "$ARCH_NAME" in
      x86_64|amd64)  lg_arch="x86_64" ;;
      aarch64|arm64) lg_arch="arm64" ;;
      *)             lg_arch="" ;;
    esac
    if [ -n "$lg_arch" ]; then
      tag="$(github_latest_tag "jesseduffield/lazygit")"
      if [ -n "$tag" ]; then
        ver="${tag#v}"
        install_tarball_bin "lazygit ${ver}" \
          "https://github.com/jesseduffield/lazygit/releases/download/${tag}/lazygit_${ver}_linux_${lg_arch}.tar.gz" \
          "lazygit"
      fi
    fi
  else
    info "lazygit already installed, skipping."
  fi

  if command -v uv >/dev/null 2>&1; then
    if command -v nvitop >/dev/null 2>&1; then
      info "nvitop already installed, skipping."
    else
      log "Installing nvitop via uv tool..."
      run uv tool install nvitop || warn "nvitop install failed; skipping."
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 5. Node.js >= 18 (uses existing node/nvm, else installs nvm + Node LTS — no sudo)
# ------------------------------------------------------------------------------
if [ "$DO_NODE" -eq 1 ]; then
  load_nvm_if_present
  node_major="$(get_node_major || true)"
  if [ -n "$node_major" ] && [ "$node_major" -ge "$NODE_MIN_MAJOR" ] 2>/dev/null && command -v npm >/dev/null 2>&1; then
    info "Node.js $(node -v) already available (>= v${NODE_MIN_MAJOR}), skipping."
  else
    log "Installing nvm + Node.js LTS (no sudo required, survives OS upgrades)..."
    if [ "$DRY_RUN" -eq 1 ]; then
      info "[dry-run] install nvm and run 'nvm install --lts'"
    else
      if [ ! -s "$HOME/.nvm/nvm.sh" ]; then
        nvm_tag="$(github_latest_tag "nvm-sh/nvm")"
        nvm_tag="${nvm_tag:-v0.40.3}"
        PROFILE=/dev/null curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${nvm_tag}/install.sh" | bash
      fi
      load_nvm_if_present
      if command -v nvm >/dev/null 2>&1; then
        nvm install --lts
        nvm alias default 'lts/*' >/dev/null 2>&1 || true
      else
        warn "nvm failed to load; please install Node.js >= ${NODE_MIN_MAJOR} manually."
      fi
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 6. Clone or safely update repo
# ------------------------------------------------------------------------------
if [ "$RUNNING_FROM_REPO" -eq 0 ] || [ "$MODE_UPDATE" -eq 1 ]; then
  log "Syncing repository in $VIM_DIR..."
  if [ -d "$VIM_DIR/.git" ] && git -C "$VIM_DIR" remote get-url origin 2>/dev/null | grep -qi "XezXey/vim"; then
    if ! git -C "$VIM_DIR" diff --quiet 2>/dev/null || ! git -C "$VIM_DIR" diff --cached --quiet 2>/dev/null; then
      warn "$VIM_DIR has uncommitted changes in tracked files — skipping git pull to keep your edits safe."
    else
      info "Pulling latest changes in $VIM_DIR..."
      if ! run git -C "$VIM_DIR" pull --ff-only; then
        warn "git pull --ff-only failed; continuing with existing checkout."
      fi
    fi
  else
    backup_path "$VIM_DIR"
    if [ -n "$REPO_BRANCH" ]; then
      run git clone --branch "$REPO_BRANCH" "$REPO_URL" "$VIM_DIR"
    else
      run git clone "$REPO_URL" "$VIM_DIR"
    fi
  fi
else
  info "Using local repo at $VIM_DIR (pass --update to git pull)."
fi

CONFIG_DIR="$VIM_DIR/install/config"

# ------------------------------------------------------------------------------
# 7. Oh-My-Zsh & Zsh plugins (pre-cloned so first zsh start is instant & offline-safe)
# ------------------------------------------------------------------------------
if [ "$DO_OMZ" -eq 1 ]; then
  if [ -d "$HOME/.oh-my-zsh" ]; then
    info "Oh-My-Zsh already installed at ~/.oh-my-zsh, skipping."
  else
    log "Installing Oh-My-Zsh..."
    if [ "$DRY_RUN" -eq 1 ]; then
      info "[dry-run] install Oh-My-Zsh (--unattended --keep-zshrc)"
    else
      RUNZSH=no CHSH=no KEEP_ZSHRC=yes \
        sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" \
        "" --unattended --keep-zshrc
    fi
  fi
fi

if [ "$DO_ZSH_PLUGINS" -eq 1 ]; then
  log "Syncing Zsh plugins in ~/.zsh..."
  run mkdir -p "$HOME/.zsh"
  for plugin_url in \
    "https://github.com/XezXey/fzf-z.git" \
    "https://github.com/changyuheng/zsh-interactive-cd.git" \
    "https://github.com/zsh-users/zsh-autosuggestions.git" \
    "https://github.com/hchbaw/zce.zsh.git" \
    "https://github.com/urbainvaes/fzf-marks.git"
  do
    name="${plugin_url##*/}"
    name="${name%.git}"
    target="$HOME/.zsh/$name"
    if [ -d "$target/.git" ]; then
      if [ "$MODE_UPDATE" -eq 1 ]; then
        info "Updating $name..."
        run git -C "$target" pull --ff-only -q || warn "Could not update $name"
      else
        info "[ok]     ~/.zsh/$name (already installed)"
      fi
    else
      info "Cloning $name..."
      run git clone --depth 1 "$plugin_url" "$target"
    fi
  done
fi

# ------------------------------------------------------------------------------
# 8. Symlink (or copy) configs & configure shared gitconfig include
# ------------------------------------------------------------------------------
if [ -d "$CONFIG_DIR" ] || [ "$DRY_RUN" -eq 0 ]; then
  log "Configuring dotfiles from $VIM_DIR (mode: $LINK_MODE)..."

  link_path "$CONFIG_DIR/tmux-config/tmux.conf" "$HOME/.tmux.conf"
  link_path "$CONFIG_DIR/zshrc-config/zshrc"    "$HOME/.zshrc"
  link_path "$VIM_DIR/install/lfrc"             "$HOME/.config/lf/lfrc"
  link_path "$VIM_DIR/install/lfcd.sh"          "$HOME/.config/lf/lfcd.sh"

  if [ "$LINK_MODE" = "copy" ]; then
    copy_dir "$CONFIG_DIR/nvim-config" "$HOME/.config/nvim"
    copy_dir "$CONFIG_DIR/dotfiles"    "$HOME/dotfiles"
  else
    link_path "$CONFIG_DIR/nvim-config" "$HOME/.config/nvim"
    link_path "$CONFIG_DIR/dotfiles"    "$HOME/dotfiles"
  fi

  if [ "$DO_GITCONFIG" -eq 1 ] && [ -f "$CONFIG_DIR/gitconfig" ] && command -v git >/dev/null 2>&1; then
    existing_includes="$(git config --global --get-all include.path 2>/dev/null || true)"
    if printf '%s\n' "$existing_includes" | grep -Fxq "$CONFIG_DIR/gitconfig"; then
      info "[ok]     gitconfig include -> $CONFIG_DIR/gitconfig"
    else
      run git config --global --add include.path "$CONFIG_DIR/gitconfig"
      info "[linked] gitconfig include -> $CONFIG_DIR/gitconfig"
    fi
    if command -v delta >/dev/null 2>&1; then
      run git config --global core.pager delta
      run git config --global interactive.diffFilter "delta --color-only"
      info "[ok]     git pager configured to use delta"
    fi
  fi
else
  info "[dry-run] Would link ~/.tmux.conf, ~/.zshrc, ~/.config/nvim, ~/dotfiles, ~/.config/lf/*"
fi

# ------------------------------------------------------------------------------
# 9. Global npm LSP + tree-sitter packages
# ------------------------------------------------------------------------------
if [ "$DO_NPM" -eq 1 ]; then
  load_nvm_if_present
  if ! command -v npm >/dev/null 2>&1; then
    warn "npm not found; skipping pyright / vscode-langservers-extracted / tree-sitter-cli."
  else
    npm_pkgs="pyright vscode-langservers-extracted@latest tree-sitter-cli"
    npm_prefix="$(npm prefix -g 2>/dev/null || true)"
    log "Installing global npm packages ($npm_pkgs)..."
    if [ -n "$npm_prefix" ] && [ -w "$npm_prefix" ]; then
      info "Using user-writable npm prefix ($npm_prefix) — no sudo needed."
      # shellcheck disable=SC2086
      run npm install -g $npm_pkgs
    elif [ "$HAS_PRIV" -eq 1 ]; then
      info "Installing globally into $npm_prefix..."
      # shellcheck disable=SC2086
      run_priv npm install -g $npm_pkgs
    else
      info "Installing into ~/.local prefix (no sudo)..."
      run mkdir -p "$HOME/.local"
      # shellcheck disable=SC2086
      run env npm_config_prefix="$HOME/.local" npm install -g $npm_pkgs
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 10. Bootstrap / sync Neovim plugins via lazy.nvim
# ------------------------------------------------------------------------------
if [ "$DO_PLUGINS" -eq 1 ]; then
  load_nvm_if_present
  if ! command -v nvim >/dev/null 2>&1; then
    warn "nvim not found; skipping plugin sync."
  else
    nvim_ver="$(extract_semver "$(nvim --version 2>/dev/null | head -n1)")"
    if [ -n "$nvim_ver" ] && version_lt "$nvim_ver" "$NVIM_MIN"; then
      warn "Neovim $nvim_ver < $NVIM_MIN — skipping plugin sync (re-run with --upgrade-nvim)."
    else
      log "Syncing Neovim plugins via lazy.nvim..."
      if [ "$DRY_RUN" -eq 1 ]; then
        info '[dry-run] nvim --headless "+Lazy! sync" +qa'
      else
        nvim --headless "+Lazy! sync" +qa || warn "Neovim plugin sync reported warnings; open nvim to inspect."
      fi
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 11. Default login shell (zsh) — never hangs in non-interactive/fleet runs
# ------------------------------------------------------------------------------
if [ "$DO_CHSH" -eq 1 ]; then
  zsh_bin="$(command -v zsh || true)"
  current_shell="$(getent passwd "$USER" 2>/dev/null | cut -d: -f7 || printf '%s' "${SHELL:-}")"
  if [ -z "$zsh_bin" ]; then
    warn "zsh not found; skipping default shell change."
  elif [ "${current_shell##*/}" = "zsh" ]; then
    info "Default shell is already $current_shell, skipping chsh."
  elif [ "$HAS_PRIV" -eq 1 ]; then
    log "Setting default shell to $zsh_bin for $USER..."
    run_priv chsh -s "$zsh_bin" "$USER" || warn "chsh failed; run manually: chsh -s $zsh_bin"
  elif [ -t 0 ]; then
    log "Changing default shell to $zsh_bin..."
    run chsh -s "$zsh_bin" || warn "chsh failed; run manually: chsh -s $zsh_bin"
  else
    info "Non-interactive run without root — run manually if needed: chsh -s $zsh_bin"
  fi
fi

# ------------------------------------------------------------------------------
# 12. Summary & health check
# ------------------------------------------------------------------------------
log "Environment check:"
load_nvm_if_present
check_tools="nvim zsh tmux rg fzf fd bat lf uv node npm pyright tree-sitter"
if [ "$DO_EXTRAS" -eq 1 ]; then
  check_tools="$check_tools dust delta lazygit btop nvitop"
fi
for tool in $check_tools; do
  if command -v "$tool" >/dev/null 2>&1; then
    info "[ok]      $tool ($(command -v "$tool"))"
  else
    info "[missing] $tool"
  fi
done

if [ -n "$BACKUPS_CREATED" ]; then
  log "Backups created:"
  printf '%b' "$BACKUPS_CREATED" | while IFS= read -r b; do
    [ -n "$b" ] && info "$b"
  done
fi

info "Tip: Put host-specific overrides (WSL DISPLAY, local aliases) in ~/.zshrc.local"
log "Done!"

if [ "$DRY_RUN" -eq 0 ] && [ "$DO_EXEC_ZSH" -eq 1 ] && [ -t 0 ] && [ -t 1 ] && command -v zsh >/dev/null 2>&1; then
  exec zsh
fi
