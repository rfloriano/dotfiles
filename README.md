# dotfiles

## Install on a new Mac

```sh
xcode-select --install            # git + compilers
mkdir -p ~/workspace
git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
cd ~/workspace/dotfiles
make setup
```

`make setup` runs `bootstrap.sh`, which:

1. installs Homebrew (if missing),
2. runs `brew bundle` with the `Brewfile`, then every `*/install.sh`
   (oh-my-zsh + plugins, fonts, node, python, macOS defaults),
3. symlinks every `*/*.symlink` file to `~/.<name>` (`dotfiles.sh`).

Clone to `~/workspace/dotfiles`: the symlinks and the iTerm2 prefs folder point there.

With Claude Code: clone the repo, start `claude` inside it, and ask it to set up
this Mac. It follows [`docs/new-machine.md`](docs/new-machine.md), the full
checklist (SSH keys, language versions, apps, iTerm2).

## Secrets: `~/.zshrc.secrets`

This repo is **public**. Tokens and other secrets go in
`~/.zshrc.secrets` (never committed), which `zshrc` sources last.
Recreate it on each machine, e.g.:

```sh
umask 077
cat > ~/.zshrc.secrets <<'EOF'
export RUBYGEMS_GITHUB_TOKEN="..."   # from 1Password
EOF
```

## Things to bring over by hand (not in this repo)

- `~/.zshrc.secrets` (see above)
- SSH keys and `~/.ssh/config`; the git identities use
  `~/.ssh/id_ed25519_rfloriano.pub` and `~/.ssh/id_rsilva_wavelo.pub`
- `~/.aws`, `~/.aws-personal`, `~/.netrc`, `~/.pgpass`, `~/.npmrc` (contain credentials)
- `gh auth login`, `op` (1Password CLI) sign-in
- Rectangle Pro: import `rectangle/RectangleProConfig.json` from the app's settings
- VS Code: Settings Sync (auto-download + auto-upload), then restart

## iTerm2

1. iTerm2 > Settings > General > Settings.
2. Check "Load settings from a custom folder or URL" and point it at
   `~/workspace/dotfiles/iterm2`.
3. Set "Save changes" to "Automatically", then restart iTerm2.

## Git identities

`git/gitconfig.symlink` defines `identity-use` / `identity-unset` aliases
and two identities (`rfloriano`, `tucows`). In a repo:

```sh
git identity-use rfloriano
```

## Keeping the Brewfile current

```sh
brew bundle dump --file=- --no-vscode | diff Brewfile -   # what changed?
brew bundle check                                        # anything missing?
```

## Thanks

Forked from [holman](http://github.com/holman)'s excellent
[dotfiles](http://github.com/holman/dotfiles), changed some stuff.
