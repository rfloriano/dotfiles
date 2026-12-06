# dotfiles

Personal macOS setup: zsh, git, Homebrew, iTerm2, macOS settings, Claude Code. **This repo is public.**

**Setting up or migrating to a new Mac: follow [`docs/new-machine.md`](docs/new-machine.md).** `bootstrap.sh` does most of it; the user runs it in Terminal. `doctor.sh` checks the result.

## Layout

- `<topic>/<name>.symlink` is linked to `~/.<name>` by `dotfiles.sh`, which only looks two levels deep. The links today are `~/.zshrc`, `~/.zshrc.bkp`, `~/.gitconfig` and `~/.gitignore_global`, so editing one of those home files edits this repo. `claude/install.sh` links `~/.claude/settings.json` to `claude/settings.json` the same way.
- `<topic>/install.sh` scripts run from `installall.sh` after `brew bundle`. Keep them idempotent and executable (`installall.sh` runs each as a program).
- `doctor.sh` holds the checks. When you add something to the setup, add its check there.
- `Brewfile` is grouped by category; add new entries under the matching heading. Formulae Homebrew has deprecated or disabled stay commented out with the reason. App Store apps are `mas` entries.
- `iterm2/com.googlecode.iterm2.plist` is written by iTerm2 itself, because iTerm2 loads its settings from that folder. Change settings in iTerm2 and commit the file it writes.
- `osx/install.sh` holds macOS settings (`defaults write`); `osx/dock.sh` the Dock layout. To capture a setting from a Mac, read its current value with `defaults read` and add the matching `defaults write`.
- `go/tools.txt` lists the Go tools installed with `go install`. Python and Node install the latest release.
- Git identities come from `includeIf` rules in `git/gitconfig.symlink` (personal remotes → gmail, work remotes or `~/workspace/tucows/` → wavelo) loading `git/identity-*.gitconfig`.
- `ssh/` holds `~/.ssh/config` and the public keys, linked by `ssh/install.sh`, which also runs the Proton Pass SSH agent (launchd) that serves the private keys from the vault "Personal". Private keys never go in the repo.
- `migrate.sh` (old Mac) is the whole migration in one command: rsync over SSH (Thunderbolt cable or network) of `~/workspace` as it is, the home folders, the hidden items in `migrate/home.txt` and the settings in `migrate/settings.txt`, then it runs `migrate-in.sh --staging` on the new Mac over SSH (merges, settings, dates, identities, report). When something turns out missing after a migration, add it to `migrate/home.txt` or `migrate/settings.txt`. Test both scripts over `ssh` to localhost with fake homes (`HOME`, `WORKSPACE`, `MIGRATION_TARGET_HOME`, `MIGRATION_SKIP_SETTINGS=1`), never against the real home.
- `homebrew/check-brewfile.sh` checks every Brewfile entry still exists; `.github/workflows/brewfile.yml` runs it weekly and opens an issue.
- `zsh/zshrc.bkp.symlink` is an old zshrc kept for reference; nothing sources it.

## Secrets

Secrets live in `~/.zshrc.secrets` (mode 600, never committed), which `zshrc` sources last. When a config needs a token, export it there and reference the variable from the tracked file; that includes `claude/settings.json` (Claude Code inherits the shell's environment). Before every commit, grep the staged diff for token shapes (`ghp_`, `github_pat_`, `gho_`, `hvs.`, `AKIA`, `PRIVATE KEY`) and commit only on a clean result. Private lists (repo lists, work repo names) stay out of the repo.

## Running commands for the user

Claude Code's Bash tool and `!` prefix have no terminal: `sudo`, password prompts, `mas install`, Homebrew's installer and casks with `.pkg` installers fail there. Hand those to the user to run in Terminal, then check the result yourself.

## Checking and pushing changes

- After editing `zsh/zshrc.symlink`, run `zsh -n zsh/zshrc.symlink` and `zsh -i -c exit`. Clean means no output (outside Terminal.app, which prints "Saving session...").
- After changing a script, run it twice: the second run must change nothing.
- Default branch is `master`; commits go straight to it.
- `origin` is `git@github-rfloriano:rfloriano/dotfiles.git` (the personal SSH host alias), so a plain `git push` pushes as `rfloriano`.
