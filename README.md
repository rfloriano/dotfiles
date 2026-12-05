# dotfiles

My macOS setup: zsh, git, Homebrew, iTerm2, macOS settings, Claude Code.

## Install on a new Mac

In Terminal (it asks for your password once and pauses for a few sign-ins):

```sh
xcode-select --install
mkdir -p ~/workspace && git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
~/workspace/dotfiles/bootstrap.sh
```

`bootstrap.sh` installs Homebrew and everything in the `Brewfile` (including
App Store apps through `mas`), links the dotfiles, runs every `*/install.sh`,
rebuilds the Dock, lists what's left for you to do, runs `doctor.sh` and offers
to restart. It's safe to run again.

Moving from another Mac: follow [`docs/new-machine.md`](docs/new-machine.md),
which starts with what to do on the old Mac (push unfinished work, browser sync,
WireGuard, Claude Code history). With Claude Code: clone the repo, start
`claude` inside it, and ask it to set up this Mac.

Clone to `~/workspace/dotfiles`: the symlinks, iTerm2 and the git identity rules
point there.

## Is everything set up?

```sh
~/workspace/dotfiles/doctor.sh
```

Read-only checks: Homebrew, links, macOS settings, SSH and GitHub accounts, git
identities, languages. Exits 1 if anything fails.

## Layout

| Path | What |
|---|---|
| `Brewfile` | Homebrew formulae, casks and App Store apps, grouped by category |
| `*/install.sh` | one installer per topic, run by `installall.sh` |
| `*/*.symlink` | linked to `~/.<name>` by `dotfiles.sh` |
| `claude/settings.json` | Claude Code settings, linked to `~/.claude/settings.json` |
| `git/identity-*.gitconfig` | personal and work identities, picked by `gitconfig` rules |
| `git/list-recent-repos.sh`, `git/clone-repos.sh` | list active repos on the old Mac, clone them on the new one |
| `osx/install.sh`, `osx/dock.sh` | macOS settings and Dock layout |
| `iterm2/` | iTerm2 loads its settings from here and saves changes back |

## Secrets: `~/.zshrc.secrets`

This repo is **public**. Tokens and other secrets go in `~/.zshrc.secrets`
(mode 600, never committed), which `zshrc` sources last. Claude Code inherits
these variables too, so `claude/settings.json` stays free of secrets.

```sh
umask 077
cat > ~/.zshrc.secrets <<'EOF'
export RUBYGEMS_GITHUB_TOKEN="..."
export MOCHI_API_KEY="..."
EOF
```

Also never in this repo, to bring over by hand: SSH keys and `~/.ssh/config`
(see `docs/new-machine.md`), `~/.aws`, `~/.aws-personal`, `~/.netrc`,
`~/.pgpass`, `~/.npmrc`.

## Git identities

Each repo gets its identity from where it lives and its remotes
(`git/gitconfig.symlink`):

- personal remotes (`git@github-rfloriano:...`, `github.com/rfloriano/...`) →
  `rflorianobr@gmail.com`
- work remotes (`tucowsinc`) or anything under `~/workspace/tucows/` →
  `rsilva@wavelo.com`

Other repos have no identity, so git refuses to commit until you pick one:
`git identity-use personal` or `git identity-use wavelo`.

Personal repos use the `github-rfloriano` SSH host alias (see
`docs/new-machine.md`), so a plain `git push` uses the right account.

## Keeping the Brewfile current

```sh
brew bundle dump --file=- --no-vscode | diff Brewfile -   # what changed?
brew bundle check --verbose                              # anything missing?
```

## Thanks

Forked from [holman](http://github.com/holman)'s excellent
[dotfiles](http://github.com/holman/dotfiles), changed some stuff.
