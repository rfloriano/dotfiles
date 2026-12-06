# Moving to a new Mac

Goal: the new Mac works like the old one. `bootstrap.sh` sets up the new Mac; the `migrate-*` scripts carry what isn't in this repo, copied straight between the Macs with rsync over a Thunderbolt cable. **The order is in "The run" below**; the sections after it hold the details.
## Ground rules

- **The user runs `migrate-out.sh`, `bootstrap.sh`, `migrate-in.sh` and anything with `sudo` in Terminal or iTerm2.** Claude Code's `!` prefix and Bash tool have no terminal, so `sudo`, password and passphrase prompts, `mas install` and Homebrew's installer fail there ("a terminal is required to read the password"). Give the user the command, then run the check yourself.
- **The user types secret values** (passphrases, tokens, keys). Never send them, or the browsers' Safe Storage keys, through chat.
- The repo lives at `~/workspace/dotfiles`; the symlinks, iTerm2 and `git/identity-*.gitconfig` point there.
- `doctor.sh` checks everything this guide sets up. Run it whenever you need to know where things stand.

## The run, in order

Measured on 2026-12-06 for the same data: Wi-Fi to Wi-Fi 10–25 MB/s; old Mac Wi-Fi to new Mac's cable 46 MB/s; **Thunderbolt 4 cable between the Macs ~607 MB/s**. Use the cable (Thunderbolt or USB4; a plain USB-C charging cable doesn't link two Macs). With it, the whole copy below takes minutes, not a night.

**1. New Mac: bootstrap.** Section B.1. Then System Settings › General › Sharing › **Remote Login** on (allow your user only; leave "full disk access for remote users" off).

**2. Old Mac: prepare.**
- Browser sync on (Brave Sync, Chrome Sync): a copied Chromium profile loses its extensions. Export Chrome's passwords (Password Manager › Settings › Export) if a profile isn't synced.
- WireGuard: Manage Tunnels › ⋯ › Export Tunnels to Zip, into `~/Migration` (not the Desktop: it may sync to iCloud).
- Quit Claude Code, Brave and Chrome; give Terminal Full Disk Access.
- `git -C ~/workspace/dotfiles pull && brew install rsync`

**3. Connect the Macs** with the Thunderbolt cable, both on power. Each gets a Thunderbolt Bridge address: `ipconfig getifaddr bridge0` (`169.254.x.x`). On the old Mac, create a temporary key (`ssh-keygen -t ed25519 -N "" -C migration-rsync -f ~/.ssh/migration_rsync`); on the new Mac, add its public half to `~/.ssh/authorized_keys` as `from="<old Mac LAN IP>,169.254.*",restrict ssh-ed25519 …`. On the old Mac, add the new Mac's host key to `known_hosts` after comparing its fingerprint with `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the new Mac. Below, `NEW=rfloriano@<new Mac bridge0 IP>` and `SSH="ssh -i ~/.ssh/migration_rsync -o IdentitiesOnly=yes -o BatchMode=yes -c aes128-gcm@openssh.com"`. Keep both Macs awake (`caffeinate -i -s`). The key and Remote Login stay until the user says to clean up.

**4. Old Mac: `migrate-out.sh`.** Packs the private files (credentials, `~/.zshrc.secrets`, SSH keys, Claude Code history, browser sessions, the WireGuard zip) into an encrypted bundle in `~/Migration`, and writes the **report**: apps outside Homebrew, macOS settings that differ from `osx/install.sh`, the Dock, and **everything in `~/workspace` that isn't in a git repo**. Read the report; it's where a migration finds what nobody remembers. Send the bundle over the cable: `rsync -e "$SSH" --rsync-path=/opt/homebrew/bin/rsync ~/Migration/migration-*.enc $NEW:Downloads/`. Save the passphrase in Proton Pass.

**5. Old Mac: every repo.** `MIGRATION_VIA=rsync MIGRATION_RSYNC_DEST=$NEW:workspace MIGRATION_RSYNC_KEY=~/.ssh/migration_rsync ./migrate-repos-out.sh` (section A.2). Each repo as it is, with every branch, stash and uncommitted file; never touches a repo already on the new Mac.

**6. Old Mac: the rest of `~/workspace`** (non-repo folders, plus files git ignores such as `.env`):
```sh
/opt/homebrew/bin/rsync -a --ignore-existing --stats --exclude=/dotfiles/ --exclude=.git \
  --exclude=/go/pkg/ --exclude=/go/bin/ --exclude=".migration-*" --exclude=.DS_Store \
  --rsync-path=/opt/homebrew/bin/rsync -e "$SSH" ~/workspace/ $NEW:workspace/
```
Then the same command with `-n --itemize-changes` and without `--ignore-existing` is a full comparison: no `>f+++` (missing) lines means nothing is missing.

**7. Old Mac: home folders outside iCloud** that the user wants (Downloads without installers, Movies, Music, a Parallels VM, tool configs like `~/.codex`, shell histories; ask, and look at `du -sh ~/*` and the dot-folders). Record Downloads' dates first, so Finder's sort by Date Added survives: `/usr/bin/python3 -I migrate-dates.py record ~/Downloads ~/Migration/downloads-dates.tsv`. Copy into a staging folder, so nothing lands on the new Mac's live files: `cd ~ && rsync -aR --ignore-existing --files-from=<list> -e "$SSH" --rsync-path=/opt/homebrew/bin/rsync ~/ $NEW:from-old-mac/`, plus the dates file.

**8. New Mac: restore.**
- `~/workspace/dotfiles/migrate-in.sh` (the bundle in `~/Downloads`; section B.2), in Terminal.
- `migrate-in.sh --after-rsync`: identity rules and the summary of unpushed work for the copied repos.
- Move `~/from-old-mac/*` into place without overwriting (merge `.zsh_history`; folders that clash: merge their contents), then `python3 -I migrate-dates.py apply ~/Downloads <dates.tsv>`.
- Make credential files private (`chmod -R go-rwx`).

**9. New Mac: check and finish.** `doctor.sh`; sections B.3–B.8; restart. When the user says so: Remote Login off, the temporary key out of `authorized_keys` on the new Mac and deleted on the old one, the bundle deleted on both.

The bundle and staging copies are private: never commit them.

## A. Details for the old Mac

### A.1 migrate-out.sh

It lists repos with unpushed commits, changed files or stashes and packs them as they are (whole `.git`, plus tracked and untracked files; ignored files like `node_modules` stay behind), so nothing needs pushing first. With step 5 copying every repo, that's a backup. `MIGRATION_LEAVE_OUT="go/a-copy ai/old" migrate-out.sh` leaves repos out (paths relative to `~/workspace`). It ends with a summary of the unpushed work. Without a terminal (e.g. run by Claude Code), give the passphrase in a file: `MIGRATION_PASSPHRASE_FILE`. Without a cable it can hand the bundle over by AirDrop (Finder's AirDrop window opens) or iCloud Drive.

### A.2 migrate-repos-out.sh

Copies every repo under `~/workspace`, however old. `MIGRATION_VIA=rsync` copies each repo straight into the new Mac's `~/workspace` over SSH, resumable (a marker file in each repo until it's complete) and never merging into a repo already there. `MIGRATION_SKIP_LIST` is a file of repo paths to leave out. Without a cable or SSH, it packs encrypted parts of up to 10 GB for AirDrop or iCloud instead (`MIGRATION_VIA=airdrop|icloud`), which `migrate-in.sh` restores. Over the network, use the new Mac's **wired or Thunderbolt** address, never its Wi-Fi address: that makes the data cross Wi-Fi at both ends (`route -n get <old Mac IP>` on the new Mac shows which interface answers).

## B. On the new Mac

### 1. Bootstrap (user, in Terminal)

```sh
xcode-select --install
mkdir -p ~/workspace && git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
~/workspace/dotfiles/bootstrap.sh
```

It asks for the password once, checks Full Disk Access (opens the settings page), waits for the App Store sign-in (for the `mas` entries), installs Homebrew, trusts the Brewfile's taps, links the dotfiles, runs `brew bundle` and every `*/install.sh` (oh-my-zsh, fonts, macOS settings, iTerm2's settings folder, latest Python and Node, Go tools, Claude Code settings, SSH config and public keys), rebuilds the Dock, **offers to run `migrate-in.sh`** when it finds a bundle, lists the manual steps below, runs `doctor.sh` and offers to restart.

When a Brewfile entry fails because Homebrew renamed or removed it, find the replacement with `brew search --cask <name>`, update the Brewfile and commit. Disabled formulae stay commented out with the reason. The weekly GitHub Action (`.github/workflows/brewfile.yml`) opens an issue when that happens, so it's usually fixed before a new Mac needs it.

### 2. Restore the bundle

`migrate-in.sh` (from bootstrap, or run it alone) finds the bundle in `~/Downloads` or iCloud Drive, asks for the passphrase and restores only what's missing, never overwriting: credential files, SSH keys (then stores the GitHub keys' passphrases in the keychain), Claude Code history (merged with anything already here; quit Claude Code first), browser sessions (quit the browsers first; if tabs don't reopen, set "Continue where you left off"), the WireGuard zip into `~/Downloads`, the carried repos at their old paths (replacing a fresh clone that has nothing of its own; keeping anything else). It prints the report, offers to clone the other repos, and ends with a summary of the work that isn't on any remote yet, saved as `~/Downloads/migration-unpushed.txt`: go through it with the user. `sh git/unpushed-summary.sh <repo>...` shows the same for any repo.

### 3. SSH

`ssh/install.sh` links `~/.ssh/config` and the public keys to `ssh/` in this repo, and runs Proton Pass's SSH agent at login (launchd service `me.rfloriano.proton-pass-ssh-agent`, socket `~/.ssh/proton-pass-agent.sock`). The private keys live in the Proton Pass vault **Personal**; ssh matches them through the `.pub` files. So on a new Mac SSH works once the user runs `~/workspace/dotfiles/ssh/pass-login.sh` in Terminal (browser sign-in). Don't use a bare `pass-cli login` while the agent service is installed: its retries every 30 seconds can break saving the session ("Error persisting session store"); `pass-login.sh` pauses the agent first. Check: `ssh -v -T git@github-rfloriano` shows "Server accepts key ... explicit agent".

The key files from the bundle are the fallback: when the agent isn't running, ssh uses them with the keychain. To add a key to Proton Pass (asks for the key's existing passphrase, twice):
```sh
pass-cli item create ssh-key import --from-private-key ~/.ssh/<key> --title <key> --password --vault-name Personal
```
Compare fingerprints afterwards (`pass-cli ssh-agent debug --vault-name Personal` against `ssh-keygen -lf ~/.ssh/<key>.pub`): they must match. Without the key files, a signed-out `pass-cli` means no SSH; `ssh/agent-hint.sh` (run by `ssh/config`) then prints "Proton Pass SSH agent isn't serving keys ... Run: ~/workspace/dotfiles/ssh/pass-login.sh" above GitHub's "Permission denied (publickey)".

| Key | Used for |
|---|---|
| `id_ed25519_rfloriano` | personal GitHub `rfloriano` (host alias `github-rfloriano`) |
| `id_rsilva_wavelo` | work GitHub `rfloriano-tc` (`github.com`) |
| `tucows_id_rsa` | work servers (`*.tucows.systems`) |
| `id_ed25519` | default key |

Without a bundle, copy the private keys into `~/.ssh` by hand, `chmod 600` them, and run `ssh-add --apple-use-keychain ~/.ssh/id_ed25519_rfloriano ~/.ssh/id_rsilva_wavelo` in Terminal.

### 4. GitHub CLI (user, in Terminal, browser login)

```sh
gh auth login -h github.com -p ssh --skip-ssh-key -w   # rfloriano
gh auth login -h github.com -p ssh --skip-ssh-key -w   # rfloriano-tc, last so it's active
```

The code to type in the browser is the `XXXX-XXXX` one `gh` prints, not a 2FA code. Tokens can't be copied from the old Mac: they live in its keychain, and old ones may be revoked.

### 5. Claude Code

- Sign in: `claude`, then `claude-work` (`CLAUDE_CONFIG_DIR=~/.claude-work`); `/login` in each.
- iTerm2 › **Install Claude Code Integration** (Python API, and the status hooks in `claude/settings.json`).
- Secrets the settings need (`MOCHI_API_KEY`) are exported from `~/.zshrc.secrets`, which the bundle restores.

### 6. Repos

`migrate-in.sh` offers to clone them. By hand:

```sh
sh ~/workspace/dotfiles/git/clone-repos.sh ~/Downloads/repos.tsv          # the plan
sh ~/workspace/dotfiles/git/clone-repos.sh ~/Downloads/repos.tsv --run    # clone
```

Before cloning, ask the user about duplicate checkouts of the same repo (keep the most recent; delete the other lines from `repos.tsv`). Identities come from `gitconfig` rules: personal remotes get `rflorianobr@gmail.com`, work ones (tucowsinc, or anything under `~/workspace/tucows/`) `rsilva@wavelo.com`. Repos with unpushed work don't need this: the bundle carries them.

Work tools: `zshrc` sources `~/workspace/tucows/monos-architecture/toolbelt/tucows/envs.sh` when that file exists (Vault/Nomad helpers), so cloning that repo brings them.

### 7. Apps and sign-ins (user)

- Proton Pass (personal), 1Password (work; Settings › Developer › Integrate with 1Password CLI, for `zshrc`'s VPN helper).
- Brave, Chrome: sign in to sync.
- iCloud: System Settings › your name › iCloud › iCloud Drive › **Desktop & Documents Folders** on (the old Mac had it on; no command can turn it on). Empty this Mac's Desktop of anything private first: it all goes to iCloud. `doctor.sh` checks it.
- Rectangle Pro: licence (Paddle receipt "Your Rectangle Pro order" in Gmail), then import `rectangle/RectangleProConfig.json`.
- WireGuard: Import Tunnel(s) from File, pick the zip in `~/Downloads`, allow the VPN configuration, delete the zip.
- Accessibility and other permission prompts as apps ask.
- The bundle's report (`~/Downloads/migration-report.txt`) lists apps and settings the repo doesn't track: ask the user which to add. Add apps Homebrew has (`brew search --cask`) under `# --- Apps ---`, App Store ones as `mas` entries (`mas search <name>` gives the id), settings to `osx/install.sh`.
- A cask can exist yet not support a new macOS version: open each app once. Paragon NTFS: the cask ships v17 (macOS ≤ 26), so it is commented out in the Brewfile; install v18 from Paragon (`dl.paragon-software.com/demo/ntfsmac18_trial.dmg`). It's a kernel extension: on Apple Silicon it needs Recovery mode (hold the power button › Options › Startup Security Utility › Reduced Security, allow kernel extensions from identified developers), then approving Paragon in Privacy & Security and a restart. The user does this when convenient.

### 8. Check and restart

Run `~/workspace/dotfiles/doctor.sh` and fix every `FAIL`, or get the user's OK to leave it. Then restart: natural scrolling, trackpad, mouse and keyboard settings only apply after logging in again. Delete the bundle on both Macs.
