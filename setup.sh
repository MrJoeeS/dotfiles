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

install_docker_engine() {
  local storage_dir="/mnt/harddrive/docker"
  local daemon_json="/etc/docker/daemon.json"

  if command_exists apt-get; then
    log "Installing Docker Engine..."
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
    sudo apt-get update
    sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  elif command_exists dnf; then
    sudo dnf -y install dnf-plugins-core
    sudo dnf-3 config-manager --add-repo https://download.docker.com/linux/fedora/docker-ce.repo
    sudo dnf install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  else
    log "Skipping Docker Engine (unsupported OS/package manager)"
    return
  fi

  # Add current user to docker group so sudo is not required
  sudo groupadd -f docker
  if ! id -nG "$USER" | grep -qw "docker"; then
    log "Adding $USER to the docker group"
    sudo usermod -aG docker "$USER"
  fi

  # Configure Docker Engine data-root on /mnt/harddrive/docker
  if mountpoint -q "/mnt/harddrive" || [[ -d "/mnt/harddrive" ]]; then
    log "Configuring Docker data-root at $storage_dir"
    sudo mkdir -p /etc/docker "$storage_dir"

    if [[ -f "$daemon_json" ]]; then
      sudo jq --arg path "$storage_dir" '.["data-root"] = $path' "$daemon_json" > /tmp/daemon.json && sudo mv /tmp/daemon.json "$daemon_json"
    else
      printf '{\n  "data-root": "%s"\n}\n' "$storage_dir" | sudo tee "$daemon_json" >/dev/null
    fi
  else
    log "Warning: /mnt/harddrive not found; keeping default /var/lib/docker"
  fi

  sudo systemctl enable --now docker
  sudo systemctl restart docker

  # Switch CLI context back to default (/var/run/docker.sock) if desktop-linux was previously active
  if command_exists docker; then
    docker context use default >/dev/null 2>&1 || true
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

ensure_zsh_config() {
  local zshenv="$HOME/.zshenv"
  local zdotdir_setting="export ZDOTDIR=\"\$HOME/.config/zsh\""
  local zshrc="$HOME/.config/zsh/.zshrc"
  local ls_colors_setting='export LS_COLORS="${LS_COLORS}:ow=01;34:tw=01;34:"'
  local path_setting='export PATH="$HOME/.local/share/nvim/mason/bin:$HOME/.local/bin:$PATH"'

  touch "$zshenv"
  if ! grep -Fqx "$zdotdir_setting" "$zshenv"; then
    printf '\n%s\n' "$zdotdir_setting" >> "$zshenv"
  fi

  mkdir -p "$(dirname "$zshrc")"
  touch "$zshrc"

  if ! grep -Fq "ow=01;34:tw=01;34:" "$zshrc"; then
    printf '\n# Make world-writable directories readable (bold blue instead of green background)\n%s\n' "$ls_colors_setting" >> "$zshrc"
  fi

  if ! grep -Fq "nvim/mason/bin" "$zshrc"; then
    printf '\n# Include local user binaries and Mason LSP binaries\n%s\n' "$path_setting" >> "$zshrc"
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

ensure_zsh_config
install_system_packages
install_terraform
install_docker_engine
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

log "Setup complete! Log out and back in (or run '/usr/bin/newgrp docker') so your docker group membership takes effect."
