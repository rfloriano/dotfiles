# Moving to a new Mac

Goal: the new Mac works like the old one. Two scripts do almost everything: `migrate-out.sh` on the old Mac, `bootstrap.sh` on the new one. This guide covers the order, the steps only the user can do, and how to check the result.

## Ground rules

- **The user runs `migrate-out.sh`, `bootstrap.sh`, `migrate-in.sh` and anything with `sudo` in Terminal or iTerm2.** Claude Code's `!` prefix and Bash tool have no terminal, so `sudo`, password and passphrase prompts, `mas install` and Homebrew's installer fail there ("a terminal is required to read the password"). Give the user the command, then run the check yourself.
- **The user types secret values** (passphrases, tokens, keys). Never send them, or the browsers' Safe Storage keys, through chat.
- The repo lives at `~/workspace/dotfiles`; the symlinks, iTerm2 and `git/identity-*.gitconfig` point there.
- `doctor.sh` checks everything this guide sets up. Run it whenever you need to know where things stand.

## A. On the old Mac, before switching

1. **Browser sync on** (Brave Sync, Chrome Sync). Copying a Chromium profile to another Mac loses its extensions: the extension list is signed with a key tied to the machine. Sync brings extensions, bookmarks, history and passwords; the bundle below brings the open windows.
2. **WireGuard:** Manage Tunnels › ⋯ › Export Tunnels to Zip, onto the Desktop. The bundle picks it up. (The Desktop syncs to iCloud: delete the zip from it once the bundle is made.)
3. **Quit Claude Code, Brave and Chrome.** Give Terminal Full Disk Access (System Settings › Privacy & Security), for the browser sessions.
4. **Run it**, in Terminal:
   ```sh
   git -C ~/workspace/dotfiles pull && ~/workspace/dotfiles/migrate-out.sh
   ```
   It asks AirDrop (fast, default) or iCloud Drive; lists repos with unpushed commits, changed files or stashes and packs them as they are (whole `.git`, plus tracked and untracked files; ignored files like `node_modules` stay behind), so nothing needs pushing first. It takes all of them without asking; to leave some out, such as duplicate checkouts, run it as `MIGRATION_LEAVE_OUT="go/a-copy ai/old" migrate-out.sh` (paths relative to `~/workspace`); reports what the repo doesn't track yet (apps outside Homebrew and the App Store, macOS settings that differ from `osx/install.sh`, the Dock); then packs Claude Code history, credential files (`~/.zshrc.secrets`, `~/.aws`, `~/.aws-personal`, `~/.netrc`, `~/.pgpass`, `~/.npmrc`), SSH private keys, browser sessions, the WireGuard zip, the repo list and the report into one bundle, encrypted with a passphrase. It ends with a summary of the unpushed work: what's in the bundle, and what was left out and so exists only on the old Mac.
5. **Save the passphrase in Proton Pass** (personal; not the work 1Password).
6. **Every other repo** (older than 6 months, or pushed): `migrate-repos-out.sh` packs all repos under `~/workspace`, however old, as they are, into encrypted parts of up to 10 GB; it asks nothing once started, so it can run overnight (passphrase from `MIGRATION_PASSPHRASE_FILE`; see its header). Give it `MIGRATION_SKIP_LIST`, a file of repo paths the new Mac already has, to save hours. At the end it opens the AirDrop picker once for all parts (`MIGRATION_VIA=icloud` needs no click, but uploads more slowly). On the new Mac, `migrate-in.sh` restores every part, adding only repos that aren't there yet. Fastest and click-free: `MIGRATION_VIA=rsync` copies each repo straight into the new Mac's `~/workspace` over SSH, resumable and never touching a repo already there. It needs Remote Login on the new Mac (System Settings › General › Sharing), a key from the old Mac in the new Mac's `~/.ssh/authorized_keys` (a dedicated one, removed afterwards), Homebrew rsync on both, and both Macs kept awake (`caffeinate`). Then on the new Mac: `migrate-in.sh --after-rsync`, and Remote Login off. Use the new Mac's **wired** address as the destination (`ipconfig getifaddr en7` or whichever port has the cable; `route -n get <old Mac IP>` shows which interface answers): its Wi-Fi address makes the data cross Wi-Fi at both ends. Measured on 2026-12-06: about 10–25 MB/s Wi-Fi to Wi-Fi, 46 MB/s old Mac Wi-Fi to new Mac cable through the same mesh node; a cable on both Macs gives about 110 MB/s (gigabit). Fastest by far, measured the same day: **a Thunderbolt 4 cable directly between the Macs, ~607 MB/s** (link 40 Gb/s, rsync over SSH with `-c aes128-gcm@openssh.com`). Plug the cable in (both Macs on power), and macOS gives each Mac a Thunderbolt Bridge address (`ipconfig getifaddr bridge0`, `169.254.x.x`): use the new Mac's as the destination, verify its host key, and allow `169.254.*` in the temporary key's `from=`. A plain USB-C charging cable doesn't work; it must be Thunderbolt or USB4.
7. **AirDrop the bundle** to the new Mac: the "dotfiles AirDrop" shortcut (`osx/shortcuts/install.sh` adds it) opens the AirDrop picker; pick the new Mac. Same Apple ID: the new Mac accepts by itself, into `~/Downloads`.

The bundle is private: never commit it; delete it on both Macs once restored.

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
