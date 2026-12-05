# Moving to a new Mac

Goal: the new Mac works like the old one. `bootstrap.sh` does almost everything; this guide covers what it can't: what to do on the old Mac first, the steps only the user can do, and how to check the result. Go in order.

## Ground rules

- **The user runs `bootstrap.sh` and anything with `sudo` in Terminal or iTerm2.** Claude Code's `!` prefix and Bash tool have no terminal, so `sudo`, password prompts, `mas install` and Homebrew's installer fail there ("a terminal is required to read the password"). Give the user the command, then run the check yourself.
- **The user types secret values.** Create files with empty placeholders; the user fills them in. Never send tokens, keys or the browsers' Safe Storage keys through chat.
- The repo lives at `~/workspace/dotfiles`; the symlinks, iTerm2 and `git/identity-*.gitconfig` point there.
- `doctor.sh` checks everything this guide sets up. Run it whenever you need to know where things stand.

## A. On the old Mac, before switching

1. **Push unfinished work.** `sh ~/workspace/dotfiles/git/list-recent-repos.sh > ~/Desktop/repos.tsv` lists every repo active in the last 6 months with unpushed commits, uncommitted files and stashes. A fresh clone gets only what's on a remote: push what matters (a `wip/` branch is fine). Branches that exist only locally are left behind otherwise.
2. **Browser sync on** (Brave Sync, Chrome Sync). Copying a Chromium profile to another Mac loses its extensions: the extension list is signed with a key tied to the machine. Sync brings extensions, bookmarks, history and passwords; open tabs appear under History › Tabs from other devices.
3. **WireGuard:** Manage Tunnels › ⋯ › Export Tunnels to Zip. The zip holds private keys: move it by hand, delete it after.
4. **Claude Code history** (settings are in the repo; conversations aren't). With Claude Code quit:
   ```sh
   cd ~ && tar -czf ~/Desktop/claude-profiles.tgz --exclude='.claude*/cache' --exclude='.claude*/telemetry' \
     --exclude='.claude*/shell-snapshots' --exclude='.claude*/session-env' --exclude='.claude*/statsig' \
     .claude .claude-work .claude.json
   ```
5. Credential files: SSH keys (table in B.2), `~/.aws`, `~/.aws-personal`, `~/.netrc`, `~/.pgpass`, `~/.npmrc`, and the values in `~/.zshrc.secrets`.
6. Move `repos.tsv`, the WireGuard zip and `claude-profiles.tgz` to the new Mac (AirDrop). They're private: never commit them; delete them on both Macs when done.

## B. On the new Mac

### 1. Bootstrap (user, in Terminal)

```sh
xcode-select --install
mkdir -p ~/workspace && git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
~/workspace/dotfiles/bootstrap.sh
```

It asks for the password once, checks Full Disk Access (Safari's settings and browser data need it; it opens the settings page), waits for the App Store sign-in (for the `mas` entries), then installs Homebrew, trusts the Brewfile's taps, links the dotfiles, runs `brew bundle` and every `*/install.sh` (oh-my-zsh, fonts, macOS settings, iTerm2's settings folder, latest Python and Node, Go tools, Claude Code settings), rebuilds the Dock, lists the manual steps below, runs `doctor.sh` and offers to restart.

When a Brewfile entry fails because Homebrew renamed or removed it, find the replacement with `brew search --cask <name>`, update the Brewfile and commit. Disabled formulae stay commented out with the reason.

### 2. SSH keys (user brings them)

| Key | Used for |
|---|---|
| `id_ed25519_rfloriano` | personal GitHub `rfloriano` (host alias `github-rfloriano`) |
| `id_rsilva_wavelo` | work GitHub `rfloriano-tc` (`github.com`) |
| `tucows_id_rsa` | work servers (`*.tucows.systems`) |
| `id_ed25519` | default key |

Write `~/.ssh/config`:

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

Then `chmod 700 ~/.ssh && chmod 600 ~/.ssh/config ~/.ssh/id_ed25519 ~/.ssh/id_ed25519_rfloriano ~/.ssh/id_rsilva_wavelo ~/.ssh/tucows_id_rsa`. The GitHub keys have passphrases: the user stores them in the keychain once, in Terminal: `ssh-add --apple-use-keychain ~/.ssh/id_ed25519_rfloriano ~/.ssh/id_rsilva_wavelo`.

### 3. GitHub CLI (user, in Terminal, browser login)

```sh
gh auth login -h github.com -p ssh --skip-ssh-key -w   # rfloriano
gh auth login -h github.com -p ssh --skip-ssh-key -w   # rfloriano-tc, last so it's active
```

The code to type in the browser is the `XXXX-XXXX` one `gh` prints, not a 2FA code. Tokens can't be copied from the old Mac: they live in its keychain, and old ones may be revoked.

### 4. Claude Code

- Sign in: `claude`, then `claude-work` (`CLAUDE_CONFIG_DIR=~/.claude-work`); `/login` in each.
- History from `claude-profiles.tgz` — with every Claude Code session quit, in Terminal:
  ```sh
  S=$(mktemp -d ~/claude-restore.XXXX) && tar -xzf ~/Downloads/claude-profiles.tgz -C "$S"
  [ -e ~/.claude-work ] || mv "$S/.claude-work" ~/.claude-work
  rsync -a --ignore-existing --exclude 'sessions/' --exclude 'settings.json' "$S/.claude/" ~/.claude/
  cat "$S/.claude/history.jsonl" ~/.claude/history.jsonl > ~/.claude/h && mv ~/.claude/h ~/.claude/history.jsonl
  cp "$S/.claude/plugins/known_marketplaces.json" ~/.claude/plugins/
  jq -s '.[1] + {mcpServers: ((.[0].mcpServers//{}) + (.[1].mcpServers//{})), projects: ((.[0].projects//{}) + (.[1].projects//{}))}' \
    "$S/.claude.json" ~/.claude.json > ~/.claude.json.new && mv ~/.claude.json.new ~/.claude.json
  rm -rf "$S"
  ```
- iTerm2 › **Install Claude Code Integration** (Python API + the status hooks in `claude/settings.json`).
- Secrets the settings need (`MOCHI_API_KEY`) are exported from `~/.zshrc.secrets`.

### 5. Repos

```sh
sh ~/workspace/dotfiles/git/clone-repos.sh ~/Downloads/repos.tsv          # the plan
sh ~/workspace/dotfiles/git/clone-repos.sh ~/Downloads/repos.tsv --run    # clone
```

Ask the user about duplicate checkouts of the same repo (clone the most recent one) and odd per-repo emails before running. Identities come from `gitconfig` rules: personal remotes get `rflorianobr@gmail.com`, work ones (tucowsinc, or anything under `~/workspace/tucows/`) `rsilva@wavelo.com`. A branch the script reports as "only on the old Mac" needs pushing there first.

Work tools: `zshrc` sources `~/workspace/tucows/monos-architecture/toolbelt/tucows/envs.sh` when that file exists (Vault/Nomad helpers), so cloning that repo brings them.

### 6. Apps and sign-ins (user)

- Proton Pass (personal passwords), 1Password (work; Settings › Developer › Integrate with 1Password CLI, for `zshrc`'s VPN helper).
- Brave, Chrome: sign in to sync.
- Rectangle Pro: licence (Paddle receipt "Your Rectangle Pro order" in Gmail), then import `rectangle/RectangleProConfig.json`.
- WireGuard: Import Tunnel(s) from File, pick the zip, allow the VPN configuration.
- Accessibility and other permission prompts as apps ask.
- Apps not in the Brewfile: ask the user; add each one Homebrew has (`brew search --cask`) under `# --- Apps ---`, App Store ones as `mas` entries (`mas search <name>` gives the id).

### 7. Check and restart

Run `~/workspace/dotfiles/doctor.sh` and fix every `FAIL`, or get the user's OK to leave it. Then restart: natural scrolling, trackpad, mouse and keyboard settings only apply after logging in again. Delete the archives and the WireGuard zip on both Macs.
