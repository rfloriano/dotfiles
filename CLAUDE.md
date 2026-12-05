# dotfiles

Personal macOS setup: zsh, git, Homebrew, iTerm2. **This repo is public.**

**Setting up or migrating to a new Mac: follow [`docs/new-machine.md`](docs/new-machine.md) step by step.**

## Layout

- `<topic>/<name>.symlink` is linked to `~/.<name>` by `dotfiles.sh`, which only looks two levels deep. The links today are `~/.zshrc`, `~/.zshrc.bkp`, `~/.gitconfig` and `~/.gitignore_global`, so editing one of those home files edits this repo.
- `<topic>/install.sh` scripts run from `installall.sh` after `brew bundle`. Keep them idempotent.
- `Brewfile` is grouped by category; add new entries under the matching heading. Formulae Homebrew has deprecated or disabled stay commented out with the reason.
- `iterm2/com.googlecode.iterm2.plist` is written by iTerm2 itself, because iTerm2 loads its settings from that folder. Change settings in iTerm2 and commit the file it writes.
- `go/tools.txt` lists the Go tools installed with `go install`.
- `zsh/zshrc.bkp.symlink` is an old zshrc kept for reference; nothing sources it.

## Secrets

Secrets live in `~/.zshrc.secrets` (mode 600, never committed), which `zshrc` sources last. When a config needs a token, export it there and reference the variable from the tracked file. Before every commit, grep the staged diff for token shapes (`ghp_`, `github_pat_`, `gho_`, `hvs.`, `AKIA`, `PRIVATE KEY`) and commit only on a clean result.

## Checking and pushing changes

- After editing `zsh/zshrc.symlink`, run `zsh -n zsh/zshrc.symlink` and `zsh -i -c exit`. Clean means no output.
- Default branch is `master`; commits go straight to it.
- A plain `git push` is denied. `zshrc` exports `GIT_SSH_COMMAND` with the work key and `~/.ssh/config` maps `github.com` to the work account, so GitHub sees `rfloriano-tc`. Push as `rfloriano` through the personal host alias:

  ```sh
  env -u GIT_SSH_COMMAND git push git@github-rfloriano:rfloriano/dotfiles.git master
  ```
