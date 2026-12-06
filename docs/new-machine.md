# Moving to a new Mac

Goal: the new Mac works like the old one. `bootstrap.sh` sets up the new Mac from this repo; **`migrate.sh`, one command on the old Mac, carries everything else** and restores it on the new Mac. This guide covers the order, the steps only the user can do, and how to check the result.

## Ground rules

- **The user runs `bootstrap.sh`, `migrate.sh` and anything with `sudo` in Terminal or iTerm2.** Claude Code's `!` prefix and Bash tool have no terminal, so `sudo`, password prompts, `mas install` and Homebrew's installer fail there ("a terminal is required to read the password"). Give the user the command, then run the check yourself. (`migrate.sh` also runs without questions with `MIGRATION_TO=user@host MIGRATION_YES=1`, once its key is installed.)
- **The user types secret values** (passwords, tokens, keys). Never send them, or the browsers' Safe Storage keys, through chat.
- The repo lives at `~/workspace/dotfiles`; the symlinks, iTerm2 and `git/identity-*.gitconfig` point there.
- `doctor.sh` checks everything this guide sets up. Run it whenever you need to know where things stand.
- The temporary migration key and Remote Login stay until the user says to clean up (`migrate.sh --cleanup`).

## The run, in order

1. **New Mac:** bootstrap (B.1). At its first question choose **2, move from another Mac**. It shows this Mac's name and addresses (Thunderbolt cable, Ethernet, Wi-Fi), sets everything up, turns on Remote Login, shows the addresses again and waits for the migration, continuing by itself when it's done.
2. **Old Mac, before the copy:**
   - Browser sync on (Brave Sync, Chrome Sync): a copied Chromium profile loses its extensions. If a Chrome profile isn't synced, export its passwords (Password Manager › Settings › Export) and import them on the new Mac.
   - WireGuard: Manage Tunnels › ⋯ › Export Tunnels to Zip, into `~/Migration` (not the Desktop: it may sync to iCloud).
   - Quit Claude Code, Brave and Chrome. Give Terminal Full Disk Access (browser sessions, Safari).
   - `git -C ~/workspace/dotfiles pull && brew install rsync` (the new Mac has both from bootstrap).
3. **Connect the Macs** with a Thunderbolt or USB4 cable, both on power (a plain USB-C charging cable doesn't link two Macs). Or use the network; then give the new Mac's wired address if it has one.
4. **Old Mac:** `~/workspace/dotfiles/migrate.sh` (A.1). It lists the Macs with Remote Login on (the one on the Thunderbolt cable first): confirm the name bootstrap showed. It confirms the new Mac's host key and asks its password once, then picks the fastest link, Thunderbolt cable, then the new Mac's Ethernet, then Wi-Fi, and asks you to confirm the address matches bootstrap's. It shows what it will copy, copies everything and restores it on the new Mac. `migrate.sh --check` does everything up to the link and stops.
5. **New Mac:** read `~/Migration/report.txt` (what wasn't copied; apps and settings to add to the dotfiles) and `~/Migration/unpushed.txt`. Do B.2–B.6. If Claude Code or a browser was open there during the restore, quit it and run the command the script printed.
6. **New Mac:** `doctor.sh`, then log out or restart (keyboard, trackpad and some Finder settings apply at login).
7. **When the user says so:** on the old Mac `migrate.sh --cleanup` (removes the key on both Macs), and Remote Login off on the new Mac.

Measured on 2026-12-06 for this kind of copy: Wi-Fi to Wi-Fi 10–25 MB/s; old Mac Wi-Fi to new Mac on Ethernet 46 MB/s; **Thunderbolt 4 cable ~607 MB/s**. Never give the new Mac's Wi-Fi address when it's also cabled: the data then crosses Wi-Fi at both ends.

## A. The old Mac

### A.1 What migrate.sh carries

All with rsync over SSH, `--ignore-existing`: a file the new Mac already has is never overwritten. Re-running resumes.

- **macOS settings** in `migrate/settings.txt`: screenshots folder, Dock, Finder, trackpad, mouse, keyboard and shortcuts, input sources, menu bar clock, Control Center, Stage Manager, appearance and locale. They're merged key by key on the new Mac (`migrate/settings.py`); the old Mac's value wins. Add a domain or key there when a setting turns out to be missing.
- **`~/workspace` as it is:** every repo with all branches, stashes, uncommitted and ignored files (`.env`, `node_modules`), plus everything that isn't a repo. It skips `dotfiles`, `go/pkg`, `go/bin`, and repos the new Mac already has (decided on the first run, in `~/Migration/workspace-skip.txt`).
- **The home folder:** every top-level folder (Downloads, Movies, Music, `~/Parallels`…), except Library, Applications, Pictures (iCloud Photos) and, when iCloud Desktop & Documents is on, Desktop and Documents. Installers and disk images at the top of Downloads stay behind. Hidden items come from `migrate/home.txt` (credentials, tool settings). SSH private keys only with `MIGRATION_SSH_KEYS=1`: they come from Proton Pass.
- **Merged on the new Mac** (`migrate-in.sh`): Claude Code history and project settings, shell histories, `known_hosts`, browser sessions (only into a browser that has no open tabs yet).
- **Finder's dates:** "Date Added" and creation dates of the copied folders (`migrate-dates.py`), which copies would otherwise reset; Downloads sorts by Date Added.
- **The report**, kept on both Macs: hidden items not copied, what's in `~/workspace` outside a git repo, packages installed but not in the Brewfile, the login keychain's item count, `/etc/hosts` entries.

To leave something out, put paths relative to `~` (e.g. `/Downloads/some-huge-dump`) in a file and run with `MIGRATION_EXCLUDE=<file>`; the preview before copying lists the big items.

### A.2 Not carried; by hand if needed

- Login keychain items (private keys, internet passwords that aren't in iCloud Keychain): Keychain Access › File › Export.
- `/etc/hosts` entries (listed in the report): add them on the new Mac, or to the dotfiles.
- App data that doesn't sync: Signal Desktop history (Signal's own transfer), Docker volumes (`docker volume ls`), Ollama models, emulator saves, database tool connection lists (export them).

## B. The new Mac

### B.1 Bootstrap (user, in Terminal)

```sh
xcode-select --install
mkdir -p ~/workspace && git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
~/workspace/dotfiles/bootstrap.sh
```

It asks for the password once, checks Full Disk Access (opens the settings page), waits for the App Store sign-in (for the `mas` entries), installs Homebrew, trusts the Brewfile's taps, links the dotfiles, runs `brew bundle` and every `*/install.sh` (oh-my-zsh, fonts, macOS settings, iTerm2's settings folder, latest Python and Node, Go tools, Claude Code settings, SSH config and public keys), rebuilds the Dock, offers Remote Login for `migrate.sh`, lists the manual steps below, runs `doctor.sh` and offers to restart.

When a Brewfile entry fails because Homebrew renamed or removed it, find the replacement with `brew search --cask <name>`, update the Brewfile and commit. Disabled formulae stay commented out with the reason. The weekly GitHub Action (`.github/workflows/brewfile.yml`) opens an issue when that happens, so it's usually fixed before a new Mac needs it.

### B.2 SSH

`ssh/install.sh` links `~/.ssh/config` and the public keys to `ssh/` in this repo, and runs Proton Pass's SSH agent at login (launchd service `me.rfloriano.proton-pass-ssh-agent`, socket `~/.ssh/proton-pass-agent.sock`). The private keys live in the Proton Pass vault **Personal**; ssh matches them through the `.pub` files. So SSH works once the user runs `~/workspace/dotfiles/ssh/pass-login.sh` in Terminal (browser sign-in). Don't use a bare `pass-cli login` while the agent service is installed: its retries every 30 seconds can break saving the session ("Error persisting session store"); `pass-login.sh` pauses the agent first. Check: `ssh -v -T git@github-rfloriano` shows "Server accepts key ... explicit agent". When the agent isn't serving keys and no key file is there, `ssh/agent-hint.sh` (run by `ssh/config`) says so above GitHub's "Permission denied (publickey)".

To add a key to Proton Pass (asks for the key's existing passphrase, twice):
```sh
pass-cli item create ssh-key import --from-private-key ~/.ssh/<key> --title <key> --password --vault-name Personal
```
Compare fingerprints afterwards (`pass-cli ssh-agent debug --vault-name Personal` against `ssh-keygen -lf ~/.ssh/<key>.pub`): they must match.

| Key | Used for |
|---|---|
| `id_ed25519_rfloriano` | personal GitHub `rfloriano` (host alias `github-rfloriano`) |
| `id_rsilva_wavelo` | work GitHub `rfloriano-tc` (`github.com`) |
| `tucows_id_rsa` | work servers (`*.tucows.systems`) |
| `id_ed25519` | default key |

### B.3 GitHub CLI (user, in Terminal, browser login)

```sh
gh auth login -h github.com -p ssh --skip-ssh-key -w   # rfloriano
gh auth login -h github.com -p ssh --skip-ssh-key -w   # rfloriano-tc, last so it's active
```

The code to type in the browser is the `XXXX-XXXX` one `gh` prints, not a 2FA code. Tokens can't be copied from the old Mac: they live in its keychain, and old ones may be revoked.

### B.4 Claude Code

- Sign in: `claude`, then `claude-work` (`CLAUDE_CONFIG_DIR=~/.claude-work`); `/login` in each.
- iTerm2 › **Install Claude Code Integration** (Python API, and the status hooks in `claude/settings.json`).
- Secrets the settings need (`MOCHI_API_KEY`) are exported from `~/.zshrc.secrets`, which `migrate.sh` carries.

### B.5 Repos

`migrate.sh` copies `~/workspace` as it is, so every repo arrives with its branches, stashes and uncommitted work. Identities come from `gitconfig` rules (personal remotes get `rflorianobr@gmail.com`; work ones, tucowsinc or anything under `~/workspace/tucows/`, get `rsilva@wavelo.com`); `migrate-in.sh` drops a repo's own outdated email when a rule applies. `sh git/unpushed-summary.sh <repo>...` shows any repo's work that isn't on a remote.

Work tools: `zshrc` sources `~/workspace/tucows/monos-architecture/toolbelt/tucows/envs.sh` when that file exists (Vault/Nomad helpers).

### B.6 Apps and sign-ins (user)

- Proton Pass (personal), 1Password (work; Settings › Developer › Integrate with 1Password CLI, for `zshrc`'s VPN helper).
- Brave, Chrome: sign in to sync.
- iCloud: System Settings › your name › iCloud › iCloud Drive › **Desktop & Documents Folders** on (no command can turn it on). `doctor.sh` checks it.
- Rectangle Pro: licence (Paddle receipt "Your Rectangle Pro order" in Gmail), then import `rectangle/RectangleProConfig.json`.
- WireGuard: Import Tunnel(s) from File, pick the zip `migrate.sh` put in `~/Migration`, allow the VPN configuration, delete the zip.
- Accessibility and other permission prompts as apps ask.
- The report (`~/Migration/report.txt`) lists packages and hidden items the repo doesn't track: ask the user which to add. Add apps Homebrew has (`brew search --cask`) under `# --- Apps ---`, App Store ones as `mas` entries (`mas search <name>` gives the id), hidden items to `migrate/home.txt`, settings to `migrate/settings.txt` or `osx/install.sh`.
- A cask can exist yet not support a new macOS version: open each app once. Paragon NTFS: the cask ships v17 (macOS ≤ 26), so it is commented out in the Brewfile; install v18 from Paragon (`dl.paragon-software.com/demo/ntfsmac18_trial.dmg`). It's a kernel extension: on Apple Silicon it needs Recovery mode (hold the power button › Options › Startup Security Utility › Reduced Security, allow kernel extensions from identified developers), then approving Paragon in Privacy & Security and a restart. The user does this when convenient.

### B.7 Check and restart

Run `~/workspace/dotfiles/doctor.sh` and fix every `FAIL`, or get the user's OK to leave it. Then restart: natural scrolling, trackpad, mouse and keyboard settings only apply after logging in again.
