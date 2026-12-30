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
  local base_packages=(
    git curl unzip tar gzip zsh tmux neovim emacs alacritty
    bat ripgrep fd-find ansible ca-certificates gnupg jq
  )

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
    sudo dnf install -y git curl unzip tar gzip zsh tmux neovim emacs alacritty bat ripgrep fd-find ansible jq gcc gcc-c++ make python3 python3-pip golang cargo rust
  elif command_exists brew; then
    brew install git curl unzip gnu-tar gzip zsh tmux neovim emacs alacritty bat ripgrep fd ansible jq gcc python go rust
  else
    log "No supported package manager found; install tools manually: ${base_packages[*]} gcc make python3 go cargo"
  fi
}

install_terraform() {
  if command_exists terraform; then
    log "Keeping existing terraform"
    return
  fi

  if command_exists apt-get; then
    log "Installing Terraform..."
    sudo install -m 0755 -d /usr/share/keyrings
    curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor --yes -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(grep -oP '(?<=UBUNTU_CODENAME=).*' /etc/os-release || lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
    sudo apt-get update
    sudo apt-get install -y terraform
  elif command_exists dnf; then
    sudo dnf install -y dnf-plugins-core
    sudo dnf config-manager --add-repo https://rpm.releases.hashicorp.com/fedora/hashicorp.repo
    sudo dnf install -y terraform
  elif command_exists brew; then
    brew tap hashicorp/tap
    brew install hashicorp/tap/terraform
  fi
}

install_docker_desktop() {
  local storage_dir="/mnt/C420FDB920FDB312/docker-desktop"
  local dd_config_dir="$HOME/.docker/desktop"
  local dd_settings="$dd_config_dir/settings-store.json"

  if command_exists apt-get; then
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
    sudo apt-get update

    if ! dpkg -s docker-desktop >/dev/null 2>&1; then
      log "Downloading and installing Docker Desktop..."
      local arch deb_file
      arch="$(dpkg --print-architecture)"
      deb_file="/tmp/docker-desktop-${arch}.deb"
      curl -fSL "https://desktop.docker.com/linux/main/${arch}/docker-desktop-${arch}.deb" -o "$deb_file"
      sudo apt-get install -y "$deb_file"
      rm -f "$deb_file"
    else
      log "Keeping existing Docker Desktop installation"
    fi
  elif command_exists brew; then
    brew install --cask docker
  else
    log "Skipping Docker Desktop (unsupported OS/package manager)"
    return
  fi

  if mountpoint -q "/mnt/C420FDB920FDB312" || [[ -d "/mnt/C420FDB920FDB312" ]]; then
    log "Setting Docker Desktop diskImageLocation to $storage_dir"
    sudo mkdir -p "$storage_dir"
    sudo chown -R "$USER:$USER" "$storage_dir"
    mkdir -p "$dd_config_dir"

    if [[ -f "$dd_settings" ]]; then
      jq --arg path "$storage_dir" '.diskImageLocation = $path' "$dd_settings" > "${dd_settings}.tmp" && mv "${dd_settings}.tmp" "$dd_settings"
    else
      printf '{\n  "diskImageLocation": "%s"\n}\n' "$storage_dir" > "$dd_settings"
    fi
  else
    log "Warning: /mnt/C420FDB920FDB312 not found; skipping custom Docker storage path"
  fi
}

install_nvm_and_node() {
  export NVM_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/nvm"
  mkdir -p "$NVM_DIR"

  export ZDOTDIR="$HOME/.config/zsh"
  mkdir -p "$ZDOTDIR"
  touch "$ZDOTDIR/.zshrc"

  if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
    curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.42.0/install.sh | bash
  else
    log "Keeping existing nvm installation"
  fi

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
  nvim --headless "+Lazy! load nvim-treesitter" "+TSUpdateSync" +qa

  log "Installing Mason language servers..."
  nvim --headless \
    "+Lazy! load mason.nvim" \
    "+MasonInstall typescript-language-server html-lsp tailwindcss-language-server htmx-lsp gopls pyright dockerfile-language-server docker-compose-language-service terraform-ls ansible-language-server" \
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
install_terraform
install_docker_desktop
install_nvm_and_node

# Oh My Zsh & Zsh plugins/theme
clone_if_missing \
  "https://github.com/ohmyzsh/ohmyzsh.git" \
  "$OMZ_DIR"
clone_if_missing \
  "https://github.com/zsh-users/zsh-autosuggestions.git" \
  "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
clone_if_missing \
  "https://github.com/zsh-users/zsh-syntax-highlighting.git" \
  "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
clone_if_missing \
  "https://github.com/MichaelAquilina/zsh-you-should-use.git" \
  "$ZSH_CUSTOM/plugins/you-should-use"
clone_if_missing \
  "https://github.com/fdellwing/zsh-bat.git" \
  "$ZSH_CUSTOM/plugins/zsh-bat"
clone_if_missing \
  "https://github.com/romkatv/powerlevel10k.git" \
  "$ZSH_CUSTOM/themes/powerlevel10k"

# Tmux Plugin Manager (TPM)
clone_if_missing \
  "https://github.com/tmux-plugins/tpm.git" \
  "$HOME/.tmux/plugins/tpm"

# Headlessly install tmux plugins if a tmux.conf already exists
if [[ -f "$HOME/.tmux.conf" || -f "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/tmux.conf" ]]; then
  "$HOME/.tmux/plugins/tpm/bin/install_plugins" || true
fi

# Alacritty themes
clone_if_missing \
  "https://github.com/alacritty/alacritty-theme.git" \
  "$HOME/.config/alacritty/themes"

setup_neovim_headless
set_default_shell

log "Setup complete! Start a new shell and launch Docker Desktop to initialize the VM."
