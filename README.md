# dotfiles

My macOS setup: zsh, git, Homebrew, iTerm2, macOS settings, Claude Code, Cursor and VS Code.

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

Moving from another Mac: bootstrap the new Mac (it offers to turn on Remote
Login), connect the two with a Thunderbolt cable (or use the network), and run
**one command on the old Mac**: `~/workspace/dotfiles/migrate.sh`. It copies
`~/workspace` as it is, the home folders, credentials, Claude Code history and
macOS settings, restores them on the new Mac and verifies nothing is missing.
Before wiping the old Mac, `migrate.sh --final-check` lists what's still only
there. Details, the manual steps and running it with a Claude session per Mac:
[`docs/new-machine.md`](docs/new-machine.md).

Clone to `~/workspace/dotfiles`: the symlinks, iTerm2 and the git identity rules
point there.

## Is everything set up?

```sh
~/workspace/dotfiles/doctor.sh
```

Read-only checks: Homebrew, links, macOS settings, SSH and GitHub accounts, git
identities, languages; and warnings for loose ends (credentials others can
read, migration access still open, secrets in iCloud folders, packages not in
the Brewfile). Exits 1 if anything fails; warnings don't.

## Layout

| Path | What |
|---|---|
| `Brewfile` | Homebrew formulae, casks and App Store apps, grouped by category |
| `*/install.sh` | one installer per topic, run by `installall.sh` |
| `*/*.symlink` | linked to `~/.<name>` by `dotfiles.sh` |
| `claude/settings.json` | Claude Code settings, linked to `~/.claude/settings.json` |
| `editors/` | Cursor and VS Code settings, keybindings, snippets and extension lists; `editors/install.sh` links them and installs the extensions |
| `git/identity-*.gitconfig` | personal and work identities, picked by `gitconfig` rules |
| `git/unpushed-summary.sh` | what in a repo isn't on any remote: branches, changed files, stashes |
| `migrate.sh` | run on the old Mac: copies everything to the new one over SSH and restores it there |
| `migrate-in.sh`, `migrate/` | the new Mac's half (run by `migrate.sh`); what settings and hidden items to carry |
| `migrate-dates.py` | keeps Finder's "Date Added" and creation dates across a copy (e.g. Downloads) |
| `ssh/` | `~/.ssh/config` and the public keys (private keys never) |
| `homebrew/check-brewfile.sh` | is every Brewfile entry still available? Runs weekly as a GitHub Action |
| `osx/settings/` | snapshot of the Mac's preferences (Dock, Finder, trackpad, keyboard...), applied by `osx/install.sh` |
| `osx/install.sh`, `osx/dock.sh` | macOS settings the snapshot can't hold, and the Dock layout |
| `tests/migrate.sh` | migration tests over SSH to this Mac with fake homes; CI runs them with shellcheck |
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

Also never in this repo: SSH private keys, `~/.aws`, `~/.aws-personal`,
`~/.netrc`, `~/.pgpass`, `~/.npmrc`. `migrate.sh` carries them to a new Mac
over SSH.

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
brew bundle check --verbose                              # anything missing here?
sh homebrew/check-brewfile.sh                            # anything gone from Homebrew?
```

A weekly GitHub Action runs the last one and opens an issue when an entry
disappears.

## Thanks

Forked from [holman](http://github.com/holman)'s excellent
[dotfiles](http://github.com/holman/dotfiles), changed some stuff.
