# Setting up a new Mac

Goal: the new Mac works like the old one, as described in each step. Go in order. Every step ends with a **Check**; the step is done when its check passes. If a check fails, fix it before moving on, or get the user's explicit OK to skip it.

## Ground rules

- **The user runs anything that needs a password or a window**: `sudo`, installers, sign-ins, System Settings. Give them the exact command to run in their terminal (or as `! <command>` in Claude Code), then run the check yourself. Your Bash tool can't answer password prompts.
- **The user types secret values.** You create files with empty placeholders; the user fills them from 1Password.
- The repo lives at `~/workspace/dotfiles`; the symlinks and iTerm2 point there.
- `make setup` does steps 3–6 in one go. Doing them one at a time here lets each be checked and hands the `sudo` parts to the user.
- The old Mac was an Apple Silicon Mac (arm64), so Homebrew is at `/opt/homebrew`.

## 1. Command Line Tools and Homebrew (user)

```sh
xcode-select --install
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

**Check:** `/opt/homebrew/bin/brew --version` prints a version. In your own shells, run `eval "$(/opt/homebrew/bin/brew shellenv)"` first until step 4 puts brew on `PATH`.

## 2. Clone the repo

```sh
mkdir -p ~/workspace && git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
```

HTTPS works without SSH keys; step 7 switches the remote to SSH.

**Check:** `git -C ~/workspace/dotfiles log -1` shows the latest commit.

## 3. Homebrew packages (user)

```sh
brew bundle --file=~/workspace/dotfiles/Brewfile
```

This takes a long time, and some casks ask for a password, which is why the user runs it. When a cask fails because it was renamed or discontinued, find the replacement with `brew search --cask <name>`, update the `Brewfile`, and commit it (see `CLAUDE.md` for how to push).

**Check:** `brew bundle check --file=~/workspace/dotfiles/Brewfile --verbose` reports nothing missing, apart from entries the user agreed to drop.

## 4. Symlinks and shell

```sh
rm -f ~/.profile ~/.bashrc ~/.zprofile   # same as bootstrap.sh; installers re-add what they need
cd ~/workspace/dotfiles && ./dotfiles.sh # links ~/.zshrc, ~/.zshrc.bkp, ~/.gitconfig, ~/.gitignore_global
sh zsh/install.sh                        # oh-my-zsh + zsh-completions + zsh-syntax-highlighting
sh fonts/install.sh                      # powerline fonts
```

Create the secrets file, then ask the user to fill in or delete the placeholder:

```sh
umask 077; [ -f ~/.zshrc.secrets ] || printf '%s\n' \
  '# Secrets: never committed. Sourced last by ~/.zshrc.' \
  '# export RUBYGEMS_GITHUB_TOKEN=""  # GitHub token (read:packages), only if private gems are needed' \
  > ~/.zshrc.secrets
```

Work setup (ask the user): `zshrc` sources `~/workspace/tucows/monos-architecture/toolbelt/tucows/envs.sh` when that file exists, which brings the Tucows Vault/Nomad helpers. Clone that repo only if the user wants the work tools.

**Check:**
- `readlink ~/.zshrc ~/.gitconfig ~/.gitignore_global ~/.zshrc.bkp` all point into `~/workspace/dotfiles`.
- `stat -f %Lp ~/.zshrc.secrets` prints `600`.
- `zsh -i -c exit` prints nothing. Any output is an error to fix, usually a tool from step 3 or 8 that's still missing.

## 5. macOS defaults (user)

`osx/install.sh` sets keyboard repeat, Finder, Safari and Dock defaults and the login shell. It also renames the Mac to `rfloriano-mac`; the old Mac was named `KQ37QW9DYQ-MacBook-Pro`, a name its employer's IT assigned. Ask whether to rename, then have the user run one of:

```sh
sh ~/workspace/dotfiles/osx/install.sh                                     # with rename
grep -v 'scutil --set HostName' ~/workspace/dotfiles/osx/install.sh | sh  # keep the current name
```

Then rebuild the Dock (after step 3, which installs `dockutil` and the apps; anything not installed is skipped):

```sh
sh ~/workspace/dotfiles/osx/dock.sh
```

**Check:** `defaults read -g KeyRepeat` prints `1`, `dscl . -read ~ UserShell` shows `/bin/zsh`, and `dockutil --list` ends with Firefox, Claude and Downloads.

## 6. iTerm2

iTerm2 loads its settings from `iterm2/` in this repo and saves changes back there. With iTerm2 **not running**:

```sh
defaults write com.googlecode.iterm2 LoadPrefsFromCustomFolder -bool true
defaults write com.googlecode.iterm2 PrefsCustomFolder -string "$HOME/workspace/dotfiles/iterm2"
defaults write com.googlecode.iterm2 NoSyncNeverRemindPrefsChangesLostForFile -bool true
defaults write com.googlecode.iterm2 NoSyncNeverRemindPrefsChangesLostForFile_selection -int 0
```

**Check:** those four keys read back with the values above, and the user opens iTerm2 and confirms the profile looks familiar.

## 7. SSH keys and GitHub (user brings the keys)

Keys on the old Mac (copy them from the old Mac or 1Password into `~/.ssh/`):

| Key | Used for |
|---|---|
| `id_ed25519_rfloriano` | personal GitHub `rfloriano`; its `.pub` signs personal commits |
| `id_rsilva_wavelo` | work GitHub `rfloriano-tc`; its `.pub` signs work commits |
| `tucows_id_rsa` | work; `zshrc` sets `GIT_SSH_COMMAND` to use it |
| `id_ed25519` | default key |

Write `~/.ssh/config` exactly as on the old Mac:

```
Host github-rfloriano
  HostName github.com
  AddKeysToAgent yes
  UseKeychain yes
  IdentityFile ~/.ssh/id_ed25519_rfloriano
  IdentitiesOnly yes

Host github.com
  HostName github.com
  AddKeysToAgent yes
  UseKeychain yes
  IdentityFile ~/.ssh/id_rsilva_wavelo
  IdentitiesOnly yes

Host *
  AddKeysToAgent yes
  UseKeychain yes
```

Then: `chmod 700 ~/.ssh && chmod 600 ~/.ssh/config ~/.ssh/id_ed25519 ~/.ssh/id_ed25519_rfloriano ~/.ssh/id_rsilva_wavelo ~/.ssh/tucows_id_rsa`. The user runs `gh auth login` once for each account; the old Mac had the work account `rfloriano-tc` active. Finally, point the repo at SSH: `git -C ~/workspace/dotfiles remote set-url origin git@github.com:rfloriano/dotfiles.git`.

**Check:**
- `env -u GIT_SSH_COMMAND ssh -T git@github-rfloriano` says `Hi rfloriano!`
- `env -u GIT_SSH_COMMAND ssh -T git@github.com` says `Hi rfloriano-tc!`
- `gh auth status` lists both accounts.

## 8. Languages and dev tools

Run these inside `zsh -i -c '...'`: `zshrc` lazy-loads pyenv and nvm. Install the defaults below, then ask the user which of the older versions they still need.

| Tool | Old Mac | Install |
|---|---|---|
| Python | pyenv, global `3` (resolves to 3.14.4). Also had 3.13.0, 3.12.0, 2.7.18 | `pyenv install 3.14.4 && pyenv global 3` |
| Node | nvm, default alias `node` (v24.9.0). Also had 22.20.0, 20.5.0, 18.17.0, 14.x | `nvm install node && nvm alias default node` |
| npm globals | `@google/gemini-cli` `@smartthings/cli` `wscat` `tls-test` `yarn` | `npm install -g <those>` |
| Go | Homebrew `go`; 4 everyday tools in `go/tools.txt` (the old Mac had 61; the full list is in git history) | run the install command in that file's header |
| Rust | Homebrew `rustup` (keg-only; `zshrc` puts it on PATH), `stable` toolchain; cargo: `sqlx-cli`, `wps` | `rustup default stable && cargo install sqlx-cli wps` |
| uv tools | `poetry` `yt-dlp` `mlx-whisper` | `uv tool install <each>` |
| Ruby | shell used macOS's built-in Ruby; rbenv (3.2.2) and rvm (3.1.2) were installed but not activated | ask the user before installing anything |
| Java | `zshrc` adds `openjdk@11` to PATH, but it wasn't installed | skip unless asked |

**Check:** in a new `zsh -i`: `python --version` → 3.14.x, `node --version` → v24.x, `go version`, `cargo --version`, `poetry --version` and `gopls version` all succeed.

## 9. Apps and sign-ins (user)

- **Claude Code**: two profiles. `claude` uses `~/.claude` (personal); the `claude-work` alias uses `~/.claude-work`. Sign in to each.
- **1Password** app and `op` CLI (`op signin`); `zshrc`'s VPN helper reads from it.
- **Rectangle Pro**: import `rectangle/RectangleProConfig.json` in its settings.
- **VS Code**: turn on Settings Sync.
- **Apps the old Mac had outside Homebrew.** Go through the list with the user. For each app they want, install it with `brew install --cask` when `brew search --cask` finds it, and add it under `# --- Apps ---` in the `Brewfile` so it's tracked next time.
  - App Store: CloudMounter, GarageBand, GIPHY CAPTURE, iMovie, Keynote, MonitorControlLite, NFC Tools for Desktop, Numbers, Pages, Record It Pro, Scan Thing, Scratch 3, Surfshark, The Unarchiver, WireGuard, Xcode
  - Provided by the employer's IT (Self Service): Falcon, Self Service, XCreds, Ting Intranet
  - Other: Adobe Acrobat Reader, Anki, Antigravity, Araxis Merge, Assinador Serpro, Bazecor, Bridge, Charles, ChatGPT, ChatGPT Atlas, Claude, Claude Work, Cursor, DaisyDisk, DiffusionBee, DisplayLink Manager, Fellow, Figma, FileZilla, Folx, Gemini, Google Drive, IRPF, Itau, LastPass, Logi Options+, macOS InstantView, Microsoft Teams, Notion, Notion Calendar, NTFS for Mac, Nutror, Obsidian, Ollama, Onyx, OpenEmu, Parallels Desktop, PDFelement, Perssua, Postico 2, Postman, Proton Authenticator, Proton Pass, PSequel, qFlipper, Rive, SideQuest, Signal, SoapUI, TeamViewer, Tenorshare iAnyGo, Upscayl, Wondershare Filmora, WSO2 Integrator

**Check:** the user confirms each sign-in and app choice.

## 10. Final report

Run every **Check** from steps 1–8 again in one pass. Report to the user: what passed, what failed and why, and the manual items still open from step 9. Setup is done when every check passes or the user has accepted each remaining failure.
