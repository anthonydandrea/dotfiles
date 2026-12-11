#!/bin/bash
set -e

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OS="$(uname -s)"

echo "==> Setting up $OS from $DOTFILES"

# ─── Packages ────────────────────────────────────────────────────────────────

if [ "$OS" = "Darwin" ]; then
    if ! command -v brew &>/dev/null; then
        echo "==> Installing Homebrew..."
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    fi
    export PATH="/opt/homebrew/bin:$PATH"

    echo "==> Installing brew packages..."
    brew install neovim node git python3 tmux ripgrep gh fzf zoxide just luarocks jq
    brew install --cask font-jetbrains-mono-nerd-font
    brew install --cask font-fontawesome
    brew install --cask 1password-cli
    # clangd ships with the Xcode command line tools.
    xcode-select -p &>/dev/null || xcode-select --install
else
    echo "==> Installing apt packages..."
    sudo apt-get update
    sudo apt-get install -y curl git python3 tmux ripgrep gh fzf zoxide just luarocks jq clangd
    # Skip if node came from elsewhere (e.g. NodeSource), whose nodejs conflicts with apt's npm.
    command -v npm &>/dev/null || sudo apt-get install -y nodejs npm

    # apt's neovim lags too far behind for the plugins, so use the release build.
    echo "==> Installing Neovim..."
    case "$(uname -m)" in
        x86_64)        NVIM_ARCH=x86_64 ;;
        aarch64|arm64) NVIM_ARCH=arm64 ;;
    esac
    curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-$NVIM_ARCH.tar.gz" \
        | sudo tar -xz -C /opt
    sudo ln -sf "/opt/nvim-linux-$NVIM_ARCH/bin/nvim" /usr/local/bin/nvim
fi

# ─── Rust ────────────────────────────────────────────────────────────────────

if ! command -v rustup &>/dev/null; then
    echo "==> Installing Rust..."
    curl https://sh.rustup.rs -sSf | sh -s -- -y
fi
. "$HOME/.cargo/env"
rustup component add rust-analyzer
command -v tokei &>/dev/null || cargo install tokei

# ─── Language servers ────────────────────────────────────────────────────────

echo "==> Installing language servers..."
NPM_SUDO=""
[ -w "$(npm config get prefix)/lib" ] || NPM_SUDO="sudo"
$NPM_SUDO npm install -g pyright typescript typescript-language-server

# ─── Oh My Zsh ───────────────────────────────────────────────────────────────

if [ ! -d "$HOME/.oh-my-zsh" ]; then
    echo "==> Installing Oh My Zsh..."
    RUNZSH=no KEEP_ZSHRC=yes \
        sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
fi

ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

if [ ! -d "$ZSH_CUSTOM/plugins/zsh-autosuggestions" ]; then
    git clone https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
fi

if [ ! -d "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting" ]; then
    git clone https://github.com/zsh-users/zsh-syntax-highlighting "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
fi

# ─── Symlinks ────────────────────────────────────────────────────────────────

echo "==> Creating symlinks..."

link() {
    local src="$1" dest="$2"
    if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then
        echo "  Already linked: $dest"
    elif [ -L "$dest" ]; then
        ln -sfn "$src" "$dest"
        echo "  Relinked:       $dest -> $src"
    elif [ -e "$dest" ]; then
        echo "  Backing up:     $dest -> ${dest}.bak"
        mv "$dest" "${dest}.bak"
        ln -s "$src" "$dest"
    else
        mkdir -p "$(dirname "$dest")"
        ln -s "$src" "$dest"
        echo "  Linked:         $dest -> $src"
    fi
}

link "$DOTFILES/.zshrc"          "$HOME/.zshrc"
link "$DOTFILES/.vimrc"          "$HOME/.vimrc"
link "$DOTFILES/.tmux.conf"      "$HOME/.tmux.conf"
link "$DOTFILES/.tmux"           "$HOME/.tmux"
link "$DOTFILES/.gitignore"      "$HOME/.gitignore"
link "$DOTFILES/.config/nvim"    "$HOME/.config/nvim"
link "$DOTFILES/bin"             "$HOME/bin"
link "$DOTFILES/.claude/statusline.sh" "$HOME/.claude/statusline.sh"
# Personal Claude Code config: scripts, skills (slash commands) and hooks.
# Each entry is linked on its own, since Claude Code keeps its own files
# beside them in ~/.claude/skills (synced/, .trash/).
for kind in bin skills hooks; do
    for f in "$DOTFILES/.claude/$kind"/*; do
        # __pycache__ is Python's cache, and hark-dotfiles has one too.
        [ "$(basename "$f")" = __pycache__ ] && continue
        [ -e "$f" ] && link "$f" "$HOME/.claude/$kind/$(basename "$f")"
    done
done
if [ "$(uname)" = "Darwin" ]; then
    link "$DOTFILES/iterm/tmux-profile.json" "$HOME/Library/Application Support/iTerm2/DynamicProfiles/tmux-profile.json"
    # One-time snapshot of iTerm2 settings; iTerm2 must be quit for the import to stick.
    defaults import com.googlecode.iterm2 "$DOTFILES/iterm/com.googlecode.iterm2.plist"

    # Screenshots and screen recordings (Cmd+Shift+3/4/5, and QuickTime's
    # "New Screen Recording", which uses the same tool) go to ~/Desktop/Screenshots.
    SHOTS="$HOME/Desktop/Screenshots"
    mkdir -p "$SHOTS"
    defaults write com.apple.screencapture location -string "$SHOTS"
    # QuickTime has no save-location setting; its save dialog opens in the last
    # folder used, stored as a bookmark. Seed that bookmark with $SHOTS.
    if command -v swift >/dev/null; then
        QT_BM="$(swift -e 'import Foundation
let u = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
print(try! u.bookmarkData().base64EncodedString())' "$SHOTS" 2>/dev/null)" \
          && defaults write com.apple.QuickTimePlayerX NSOSPLastRootDirectory \
               -data "$(echo "$QT_BM" | base64 -d | xxd -p | tr -d '\n')" \
          || echo "  Could not set QuickTime save folder"
    else
        echo "  Skipping QuickTime save folder: swift not installed (xcode-select --install)"
    fi
fi

# ─── Claude Code status line ────────────────────────────────────────────────

# Only the script is symlinked above. settings.json stays a real file because
# Claude Code rewrites it itself (/config, plugin toggles), so the statusLine
# block is merged in instead — preserving whatever else is already there.
echo "==> Registering Claude Code status line..."
CLAUDE_SETTINGS="$HOME/.claude/settings.json"
mkdir -p "$(dirname "$CLAUDE_SETTINGS")"
[ -f "$CLAUDE_SETTINGS" ] || echo '{}' > "$CLAUDE_SETTINGS"
jq '.statusLine = {
      "type": "command",
      "command": "~/.claude/statusline.sh",
      "refreshInterval": 30
    }' "$CLAUDE_SETTINGS" > "$CLAUDE_SETTINGS.tmp" \
  && mv "$CLAUDE_SETTINGS.tmp" "$CLAUDE_SETTINGS"

# Hooks that flag this session's tmux window yellow while Claude waits for input.
echo "==> Registering Claude Code tmux-waiting hooks..."
jq '.hooks.Stop = [{"hooks": [{"type": "command", "command": "~/.claude/bin/tmux-waiting.sh set"}]}]
  | .hooks.Notification = [{"matcher": "permission_prompt|elicitation_dialog|elicitation_url_dialog|idle_prompt", "hooks": [{"type": "command", "command": "~/.claude/bin/tmux-waiting.sh set"}]}]
  | .hooks.UserPromptSubmit = [{"hooks": [{"type": "command", "command": "~/.claude/bin/tmux-waiting.sh clear"}, {"type": "command", "command": "~/.claude/bin/stamp-worktree-activity.sh"}]}]' \
    "$CLAUDE_SETTINGS" > "$CLAUDE_SETTINGS.tmp" \
  && mv "$CLAUDE_SETTINGS.tmp" "$CLAUDE_SETTINGS"

# ─── Git config ──────────────────────────────────────────────────────────────

git config --global core.excludesFile "$HOME/.gitignore"

# ─── Tmux Plugin Manager ────────────────────────────────────────────────────

if [ ! -d "$DOTFILES/.tmux/plugins/tpm" ]; then
    echo "==> Installing tmux plugin manager..."
    git clone https://github.com/tmux-plugins/tpm "$DOTFILES/.tmux/plugins/tpm"
fi

# ─── Neovim plugins ─────────────────────────────────────────────────────────

echo "==> Installing Neovim plugins..."
nvim --headless "+Lazy! restore" +qa

# ─── Secrets template ───────────────────────────────────────────────────────

if [ ! -f "$HOME/.zshrc_secret" ]; then
    cp "$DOTFILES/.zshrc_secret_template" "$HOME/.zshrc_secret"
    echo "==> Created ~/.zshrc_secret from template — edit it with your secrets"
fi

# ─── Hourly dotfiles sync ────────────────────────────────────────────────────

# bin/dotfiles-sync commits, pulls and pushes this repo every hour. macOS runs
# it from a LaunchAgent, since cron there cannot reach the keychain; Linux
# installs cron-jobs.txt as the crontab.
echo "==> Scheduling hourly dotfiles sync..."
if [ "$OS" = "Darwin" ]; then
    SYNC_PLIST="$HOME/Library/LaunchAgents/com.anthonydandrea.dotfiles-sync.plist"
    mkdir -p "$(dirname "$SYNC_PLIST")"
    # Written rather than symlinked so the paths follow this machine's $HOME.
    cat > "$SYNC_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.anthonydandrea.dotfiles-sync</string>
  <key>ProgramArguments</key>
  <array>
    <string>$DOTFILES/bin/dotfiles-sync</string>
  </array>
  <!-- Every hour, and once more at login. A run missed while asleep fires on wake. -->
  <key>StartInterval</key>
  <integer>3600</integer>
  <key>RunAtLoad</key>
  <true/>
  <key>ProcessType</key>
  <string>Background</string>
  <key>LowPriorityIO</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$HOME/Library/Logs/dotfiles-sync.stdout.log</string>
  <key>StandardErrorPath</key>
  <string>$HOME/Library/Logs/dotfiles-sync.stderr.log</string>
</dict>
</plist>
EOF
    launchctl unload "$SYNC_PLIST" 2>/dev/null || true
    launchctl load -w "$SYNC_PLIST"
else
    crontab "$DOTFILES/cron-jobs.txt"
fi

# ─── BetterTouchTool license ────────────────────────────────────────────────

# The license lives in 1Password as a document; opening it with BTT registers it.
if [ "$OS" = "Darwin" ]; then
    BTT_APP=""
    for d in /Applications "$HOME/Applications"; do
        [ -d "$d/BetterTouchTool.app" ] && BTT_APP="$d/BetterTouchTool.app"
    done
    if [ -z "$BTT_APP" ]; then
        echo "==> Skipping BetterTouchTool license: app not installed"
    elif ! op whoami &>/dev/null; then
        echo "==> Skipping BetterTouchTool license: 1Password CLI not signed in (run: eval \$(op signin))"
    else
        echo "==> Registering BetterTouchTool license..."
        BTT_TMP="$(mktemp -d)"
        if op document get "BetterTouchTool license" --out-file "$BTT_TMP/bettertouchtool.bttlicense" >/dev/null; then
            open -a "$BTT_APP" "$BTT_TMP/bettertouchtool.bttlicense"
            # Give BTT time to read the file before removing it.
            sleep 5
        else
            echo "  Could not fetch 'BetterTouchTool license' from 1Password"
        fi
        rm -rf "$BTT_TMP"
    fi
fi

# ─── Done ────────────────────────────────────────────────────────────────────

echo ""
echo "==> Done! Remaining manual steps:"
echo "  1. Restart your terminal (or: source ~/.zshrc)"
echo "  2. In tmux, press prefix + I to install tmux plugins"
echo "  3. Run: gh auth login"
