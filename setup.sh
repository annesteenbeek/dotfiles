#!/bin/bash
set -Eeuo pipefail

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null 2>&1 && pwd )"
OLDDIR="$DIR/backup/"             # old dotfiles backup directory
FILE_DIR="$DIR/files"

LOCALES="en_US.UTF-8 nl_NL.UTF-8"

# packages to be installed
apt_packages="zsh tmux source-highlight vim python3-pip build-essential curl htop xclip direnv shellcheck bat pipx unzip"
brew_packages="tmux source-highlight vim htop xclip cmake shellcheck direnv herdr"
pip_packages="ranger-fm Pygments"

# Set Colors and print statemetns
if [[ -t 2 ]] && [[ -z "${NO_COLOR-}" ]] && [[ "${TERM-}" != "dumb" ]]; then
  NO_COLOR='\033[0m' RED='\033[0;31m' GREEN='\033[0;32m' ORANGE='\033[0;33m' BLUE='\033[0;34m' PURPLE='\033[0;35m' CYAN='\033[0;36m' YELLOW='\033[1;33m'
else
  NO_COLOR='' RED='' GREEN='' ORANGE='' BLUE='' PURPLE='' CYAN='' YELLOW=''
fi
function info () { echo -e "${GREEN}INFO: $1${NO_COLOR}";}
function warn () { echo -e "${YELLOW}WARN: $1${NO_COLOR}";}
function error () { echo -e "${RED}ERROR: $1${NO_COLOR}"; if [ "$2" != "false" ]; then exit 1;fi; }

# Scripts
if [[ "$OSTYPE" == "linux-gnu"* ]]; then
  MACHINE="debian"
elif [[ "$OSTYPE" == "darwin"* ]]; then
  MACHINE="osx"
fi
UNAME=$(uname -m);
info "Machine type: $MACHINE"
info "Architecture: $UNAME"

install_packages () {
    if [ "$MACHINE" == "debian" ]; then
       info "Installing packages: ${PURPLE}$apt_packages"
      sudo apt-get update
      sudo apt install -y -q $apt_packages
    elif [ "$MACHINE" == "osx" ]; then 
      for formula in $brew_packages; do
        if brew ls --versions "$formula" > /dev/null; then
           info "Formula $formula is already installed."
        else
          brew install $formula
        fi
      done;
    fi
}

place_dotfiles() {
    info "Linking dotfiles"
    files="$(find $FILE_DIR -type f)"
    for source_path in $files; do
      file_path=${source_path#"$DIR/files/"} # use # to chop off beginning, % chop of end
      dest=~/."$file_path"
      dir="$(dirname $dest)"
      if [ -L "${dest}" ]; then
        if [ -e "${dest}" ]; then
          # Good link
          :
        else
          # Broken link
          rm "${dest}"
          ln -s "$source_path" "$dest"
        fi
      elif [ -e "${dest}" ]; then
        # Not a link
        # Portable numbered backup (BSD mv on macOS has no --backup)
        backup="$OLDDIR$file_path"
        mkdir -p "$(dirname "$backup")"
        if [ -e "$backup" ]; then
          n=1
          while [ -e "$backup.~$n~" ]; do n=$((n + 1)); done
          backup="$backup.~$n~"
        fi
        warn "Backing up existing $dest to $backup"
        mv "$dest" "$backup"
        ln -s "$source_path" "$dest"
      else
        # Missing
        if [[ ! -d $dir ]]; then
          mkdir -p $dir
        fi
        ln -s "$source_path" "$dest"
      fi
    done
    prune_stale_links
}

prune_stale_links() {
  # Remove dangling symlinks left behind when a file is deleted from files/
  # (e.g. an old nvim config), but only those pointing into this repo.
  local link target
  find ~/.config -maxdepth 6 -type l 2>/dev/null | while read -r link; do
    [ -e "$link" ] && continue
    target="$(readlink "$link")"
    case "$target" in
      "$FILE_DIR"/*)
        warn "Removing stale link $link -> $target"
        rm "$link"
        ;;
    esac
  done || true  # find may exit non-zero on unreadable dirs (set -e + pipefail)
}

install_lsd () {
  if [[ ! -x "$(command -v lsd)" ]]; then
    info "Installing LSD"
    if [ "$MACHINE" == "debian" ]; then
      if [ "$UNAME" == "x86_64" ]; then
          wget https://github.com/lsd-rs/lsd/releases/download/v1.1.2/lsd-musl_1.1.2_amd64.deb -O /tmp/lsd.deb
      elif [ "$UNAME" == "aarch64" ]; then
          wget https://github.com/lsd-rs/lsd/releases/download/v1.1.2/lsd-musl_1.1.2_arm64.deb -O /tmp/lsd.deb
      fi
      sudo dpkg -i /tmp/lsd.deb
    elif [ $MACHINE == "osx" ]; then
      brew install lsd
    fi
  else
      info "LSD already installed"
  fi
}

install_pip_packages () {
  info "Installing pip packages: $pip_packages"
  pipx install $pip_packages
}

install_vim_plugins () {
  info "Installing VIM plugins"
  if [[ ! -f ~/.vim/autoload/plug.vim ]]; then
    curl -fLo ~/.vim/autoload/plug.vim --create-dirs \
      https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim
  fi
  # Headless: works without a TTY (e.g. from scripts or a non-interactive shell).
  # stdin must stay open: at EOF (</dev/null) vim quits before the clones finish, with exit code 0.
  # The time limit is done by hand because macOS has no `timeout`.
  local limit="${VIM_PLUGIN_TIMEOUT:-300}" waited=0 vim_pid plugin missing=""
  vim -Es -u ~/.vimrc -i NONE -c "PlugInstall --sync" -c "qa" \
    < <(exec sleep "$((limit + 10))" 2>/dev/null) >/dev/null 2>&1 &
  vim_pid=$!
  while kill -0 "$vim_pid" 2>/dev/null; do
    if [ "$waited" -ge "$limit" ]; then
      warn "vim PlugInstall not finished after ${limit}s, stopping it"
      kill -9 "$vim_pid" 2>/dev/null || true
      break
    fi
    sleep 1
    waited=$((waited + 1))
    if [ $((waited % 10)) -eq 0 ]; then info "Still installing VIM plugins (${waited}s)"; fi
  done
  wait "$vim_pid" 2>/dev/null || warn "vim PlugInstall reported errors"
  # vim's exit code doesn't show failed clones, so check the plugin directories
  for plugin in $(sed -nE "s/^[[:space:]]*Plug '([^']+)'.*/\1/p" ~/.vimrc); do
    plugin="$(basename "$plugin" .git)"
    [ -n "$(ls ~/.vim/plugged/"$plugin" 2>/dev/null)" ] || missing="$missing $plugin"
  done
  if [ -n "$missing" ]; then warn "VIM plugins not installed:$missing"; fi
  # TODO install vim plugins, mainly command T, which requires ruby make
  # TODO also install code formaters, pylint
}

install_ranger_plugins () {
  info "Installing ranger plugins"
  if [[ ! -d ~/.config/ranger/plugins/ranger_devicons ]]; then
    git clone https://github.com/alexanderjeurissen/ranger_devicons ~/.config/ranger/plugins/ranger_devicons
  fi
}

install_antigen () {
  if [ ! -f ~/.antigen/antigen.zsh ]; then
    info "Installing antigen"
    mkdir ~/.antigen
    curl -L git.io/antigen > ~/.antigen/antigen.zsh
  else 
    info "Antigen already installed"
  fi
}

install_fzf () {
  if [ ! -d ~/.fzf ]; then
      info "Installing FZF"
      git clone --depth 1 https://github.com/junegunn/fzf.git ~/.fzf
      ~/.fzf/install --bin
  else 
    info "FZF already installed"
  fi
}

install_tmux_plugins () {
  info "Installing TMUX plugins"
  if [ ! -d  ~/.tmux/plugins/tpm ]; then
    git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
  fi
  # tpm reads this from the tmux server's global environment (normally set by
  # tpm itself when tmux.conf is loaded), so it must be set in tmux, not the shell
  tmux start-server \; set-environment -g TMUX_PLUGIN_MANAGER_PATH ~/.tmux/plugins/
  bash ~/.tmux/plugins/tpm/scripts/install_plugins.sh
}

set_zsh_default () {
  ZSH="$(which zsh)"
  if [[ "$(basename $SHELL)" != "$(basename $ZSH)" ]]; then
    info "Setting zsh as default shell"
    sudo chsh -s "$(which zsh)" "$USER"
  fi
}

set_locale () {
  if [ $MACHINE == "debian" ]; then
    sudo locale-gen $LOCALES
    sudo update-locale
  fi;
}

install_pyenv () {
    if [[ ! -d "$HOME/.pyenv" ]]; then 
        curl https://pyenv.run | bash
        #git clone https://github.com/pyenv/pyenv-virtualenv.git ~/.pyenv/plugins/pyenv-virtualenv
    fi
}

install_neovim () {
  # Release builds: distro packages are too old for LazyVim (needs nvim 0.11.2+,
  # and nvim-treesitter needs a newer tree-sitter CLI than Debian ships)
  NVIM_VERSION="v0.12.6"
  TS_VERSION="v0.27.1"
  if [ "$MACHINE" == "debian" ]; then
    if [ "$UNAME" == "x86_64" ]; then
      nvim_tar="nvim-linux-x86_64"; nvim_sha="474430d53e6264f6d6dd18db42d6dc9df3a1b56ca9e88a325bbf860e1a811d87"
      ts_gz="tree-sitter-linux-x64.gz"; ts_sha="d01042f94ba3d6827ddc9788e235f75d8366431be42bdf90ade534d960c98b7d"
    elif [ "$UNAME" == "aarch64" ]; then
      nvim_tar="nvim-linux-arm64"; nvim_sha="8f1f64a0bdb97247034038c3823c6cbad5bdf9ecd5751b85494b71c3ee04c815"
      ts_gz="tree-sitter-linux-arm64.gz"; ts_sha="404be5d54a4955571c4067c21d4699660eab3a534cefb0659341b207f7139ec5"
    fi
    mkdir -p ~/.local/bin ~/.local/opt
    if [[ "$(~/.local/bin/nvim --version 2>/dev/null | head -1)" != "NVIM $NVIM_VERSION" ]]; then
      info "Installing neovim $NVIM_VERSION"
      wget -q "https://github.com/neovim/neovim/releases/download/$NVIM_VERSION/$nvim_tar.tar.gz" -O /tmp/nvim.tar.gz
      echo "$nvim_sha  /tmp/nvim.tar.gz" | sha256sum -c --quiet
      rm -rf ~/.local/opt/"$nvim_tar"
      tar -C ~/.local/opt -xzf /tmp/nvim.tar.gz
      ln -sfn ~/.local/opt/"$nvim_tar"/bin/nvim ~/.local/bin/nvim
    else
      info "Neovim $NVIM_VERSION already installed"
    fi
    if [[ "$(~/.local/bin/tree-sitter --version 2>/dev/null)" != "tree-sitter ${TS_VERSION#v}"* ]]; then
      info "Installing tree-sitter $TS_VERSION"
      wget -q "https://github.com/tree-sitter/tree-sitter/releases/download/$TS_VERSION/$ts_gz" -O /tmp/tree-sitter.gz
      echo "$ts_sha  /tmp/tree-sitter.gz" | sha256sum -c --quiet
      gunzip -c /tmp/tree-sitter.gz > /tmp/tree-sitter
      install -m 755 /tmp/tree-sitter ~/.local/bin/tree-sitter
    fi
  elif [ "$MACHINE" == "osx" ]; then
    brew install neovim tree-sitter-cli
  fi
}

install_neovim_plugins () {
  info "Installing neovim plugins"
  NVIM="$(command -v nvim || echo ~/.local/bin/nvim)"
  # Links left behind by an older config (e.g. tinyvim's lua/plugins/configs/*)
  find ~/.config/nvim -xtype l -delete 2>/dev/null
  # LazyVim: restore = the plugin versions pinned in lazy-lock.json.
  # Treesitter parsers and Mason tools are installed by LazyVim itself on first start.
  PATH=~/.local/bin:$PATH "$NVIM" --headless "+Lazy! restore" +qa
}

install_lazygit () {
  # Git TUI; LazyVim opens it with <leader>gg
  if [ "$MACHINE" == "debian" ]; then
    if apt-cache show lazygit &> /dev/null; then
      sudo apt install -y -q lazygit
    else
      warn "lazygit is not in this distro's repos (Debian < 13), skipping"
    fi
  elif [ "$MACHINE" == "osx" ]; then
    brew install lazygit
  fi
}

install_yazi () {
  # File manager (replaces ranger). Previews: images through the terminal's
  # graphics protocol (chafa as fallback), PDFs via pdftoppm (poppler),
  # other image formats via ImageMagick, SVG via resvg.
  YAZI_VERSION="v26.9.1"
  if [ "$MACHINE" == "osx" ]; then
    brew install yazi poppler chafa imagemagick resvg sevenzip jq fd ripgrep
  elif [ "$MACHINE" == "debian" ]; then
    # Optional preview helpers; skip those this distro doesn't package (7zip and resvg need Debian 13)
    for pkg in poppler-utils chafa imagemagick resvg 7zip jq fd-find ripgrep file; do
      if apt-cache show "$pkg" &> /dev/null; then
        sudo apt install -y -q "$pkg"
      else
        warn "$pkg is not in this distro's repos, skipping"
      fi
    done
    mkdir -p ~/.local/bin
    # Debian names fd "fdfind"; yazi looks for "fd"
    if command -v fdfind &> /dev/null && ! command -v fd &> /dev/null; then
      ln -sfn "$(command -v fdfind)" ~/.local/bin/fd
    fi
    if [[ "$(~/.local/bin/yazi --version 2>/dev/null | head -1)" != "Yazi ${YAZI_VERSION#v}"* ]]; then
      if [ "$UNAME" == "x86_64" ]; then
        yazi_zip="yazi-x86_64-unknown-linux-musl"; yazi_sha="9b9c39decccf8cb0ff53a7d637d38f8a79d93bbd0099f4ea9c619ef6bb392f5d"
      elif [ "$UNAME" == "aarch64" ]; then
        yazi_zip="yazi-aarch64-unknown-linux-musl"; yazi_sha="dd569daecaae914185f295634109295ccd25c1b42b02eb89a74f651970024f2e"
      fi
      info "Installing yazi $YAZI_VERSION"
      wget -q "https://github.com/sxyazi/yazi/releases/download/$YAZI_VERSION/$yazi_zip.zip" -O /tmp/yazi.zip
      echo "$yazi_sha  /tmp/yazi.zip" | sha256sum -c --quiet
      rm -rf /tmp/"$yazi_zip"
      unzip -q -o /tmp/yazi.zip -d /tmp
      install -m 755 /tmp/"$yazi_zip"/yazi /tmp/"$yazi_zip"/ya ~/.local/bin/
    else
      info "yazi $YAZI_VERSION already installed"
    fi
  fi
}

install_herdr () {
  # macOS gets herdr from brew_packages; Linux uses the official installer.
  if [ "$MACHINE" == "debian" ] && [[ ! -x "$(command -v herdr)" ]]; then
    info "Installing herdr"
    curl -fsSL https://herdr.dev/install.sh | sh
  fi
}

# Plugins pinned to the commits that were reviewed. To upgrade one, review the
# new code first, then bump its commit here.
herdr_plugins=(
  "jeffarese/herdr-bar@a88c7b06c7a0f354d6120d465b0caa56fbde3fbf"
  "alexarthurs/herdr-sidebar/plugins/herdr-sidebar@081ed133f3faa377438b51ce435fe8a87c439593"
  "FlorisKr/herdr-openspec@240a28e937283214e5317a0e89fbb714bae88629"
)

install_herdr_plugins () {
  HERDR="$(command -v herdr || echo ~/.local/bin/herdr)"
  if [[ ! -x "$HERDR" ]]; then
    warn "herdr not found, skipping herdr plugins"
    return
  fi
  installed="$("$HERDR" plugin list 2>/dev/null || true)"
  for plugin in "${herdr_plugins[@]}"; do
    repo="${plugin%@*}"
    ref="${plugin#*@}"
    if grep -q "github:$repo@$ref" <<< "$installed"; then
      info "herdr plugin $repo already installed"
    else
      info "Installing herdr plugin $repo"
      "$HERDR" plugin install --yes --ref "$ref" "$repo" || warn "Failed to install herdr plugin $repo"
    fi
  done

  # Local plugins that live in this repo
  for plugin_dir in "$DIR"/herdr-plugins/*/; do
    plugin_dir="${plugin_dir%/}"
    if grep -q "local:$plugin_dir\]" <<< "$installed"; then
      info "herdr plugin $(basename "$plugin_dir") already linked"
    else
      info "Linking herdr plugin $(basename "$plugin_dir")"
      "$HERDR" plugin link "$plugin_dir" > /dev/null || warn "Failed to link herdr plugin $plugin_dir"
    fi
  done
}

#TODO: git settings
#TODO: asdf?
#TODO: nvm

set_locale
install_packages
# install_pip_packages
install_pyenv
place_dotfiles
install_antigen
install_fzf
install_vim_plugins
install_neovim
install_neovim_plugins
install_lazygit
install_tmux_plugins
install_ranger_plugins
install_yazi
install_lsd
install_herdr
install_herdr_plugins
install_pyenv
set_zsh_default
