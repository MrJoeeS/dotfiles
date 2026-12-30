#!/usr/bin/env bash
set -Eeuo pipefail

CONFIG_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
OMZ_DIR="$CONFIG_DIR/oh-my-zsh"
ZSH_CUSTOM="$OMZ_DIR/custom"

log() {
  printf '[setup] %s\n' "$*"
}

die() {
  printf '[setup] error: %s\n' "$*" >&2
  exit 1
}

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

install_system_packages() {
  local base_packages=(git curl unzip tar gzip zsh tmux neovim emacs alacritty bat ripgrep fd-find)

  if command_exists apt-get; then
    sudo apt-get update
    sudo apt-get install -y "${base_packages[@]}" build-essential python3 python3-venv python3-pip golang-go cargo rustc
    mkdir -p "$HOME/.local/bin"

    if command_exists batcat && ! command_exists bat; then
      ln -sf "$(command -v batcat)" "$HOME/.local/bin/bat"
    fi
    if command_exists fdfind && ! command_exists fd; then
      ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
    fi
  elif command_exists dnf; then
    sudo dnf install -y git curl unzip tar gzip zsh tmux neovim emacs alacritty bat ripgrep fd-find gcc gcc-c++ make python3 python3-pip golang cargo rust
  elif command_exists brew; then
    brew install git curl unzip gnu-tar gzip zsh tmux neovim emacs alacritty bat ripgrep fd gcc python go rust
  else
    log "No supported package manager found; install tools manually: ${base_packages[*]} gcc make python3 go cargo"
  fi
}

install_nvm_and_node() {
  export NVM_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/nvm"
  mkdir -p "$NVM_DIR"

  export ZDOTDIR="$HOME/.config/zsh"
  mkdir -p "$ZDOTDIR"
  touch "$ZDOTDIR/.zshrc"

  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    curl -fsSL https://githubusercontent.com | bash
  else
    log "Keeping existing nvm installation"
  fi

  # Source nvm and set default Node version so Mason finds npm/node immediately
  # shellcheck source=/dev/null
  \. "$NVM_DIR/nvm.sh"
  nvm install 26
  nvm alias default 26
  nvm use default
}

clone_if_missing() {
  local url="$1"
  local destination="$2"

  if [[ -d "$destination" ]]; then
    log "Keeping existing $(basename "$destination")"
    return
  fi

  mkdir -p "$(dirname "$destination")"
  git clone --depth=1 "$url" "$destination"
}

ensure_zdotdir() {
  local zshenv="$HOME/.zshenv"
  local setting="export ZDOTDIR=\"\$HOME/.config/zsh\""

  touch "$zshenv"
  if ! grep -Fqx "$setting" "$zshenv"; then
    printf '\n%s\n' "$setting" >> "$zshenv"
  fi
}

setup_neovim_headless() {
  if ! command_exists nvim || [[ ! -f "$HOME/.config/nvim/init.lua" ]]; then
    log "Skipping headless Neovim setup (nvim or init.lua not found)"
    return
  fi

  log "Bootstrapping Neovim plugins (lazy.nvim)..."
  nvim --headless "+Lazy! sync" +qa

  log "Compiling Tree-sitter parsers..."
  nvim --headless "+TSUpdateSync" +qa

  log "Installing Mason language servers..."
  nvim --headless \
    "+MasonInstall typescript-language-server html-lsp tailwindcss-language-server htmx-lsp gopls pyright" \
    "+sleep 60" \
    +qa
}

set_default_shell() {
  local zsh_path
  zsh_path="$(command -v zsh || true)"

  if [[ -n "$zsh_path" && "$SHELL" != "$zsh_path" ]]; then
    log "Changing default shell to $zsh_path"
    chsh -s "$zsh_path"
  fi
}

[[ "$(id -u)" -ne 0 ]] || die "run this script as a regular user, not root"

ensure_zdotdir
install_system_packages
install_nvm_and_node

# Oh My Zsh & Zsh plugins/theme
clone_if_missing \
  "https://github.com" \
  "$OMZ_DIR"
clone_if_missing \
  "https://github.com" \
  "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
clone_if_missing \
  "https://github.com" \
  "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
clone_if_missing \
  "https://github.com" \
  "$ZSH_CUSTOM/plugins/you-should-use"
clone_if_missing \
  "https://github.com" \
  "$ZSH_CUSTOM/plugins/zsh-bat"
clone_if_missing \
  "https://github.com" \
  "$ZSH_CUSTOM/themes/powerlevel10k"

# Tmux Plugin Manager (TPM)
clone_if_missing \
  "https://github.com" \
  "$HOME/.tmux/plugins/tpm"

# Headlessly install tmux plugins if a tmux.conf already exists
if [[ -f "$HOME/.tmux.conf" || -f "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/tmux.conf" ]]; then
  "$HOME/.tmux/plugins/tpm/bin/install_plugins" || true
fi

# Alacritty themes
clone_if_missing \
  "https://github.com" \
  "$HOME/.config/alacritty/themes"

setup_neovim_headless
set_default_shell

log "Setup complete! Start a new shell to begin."

