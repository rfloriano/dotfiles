#!/bin/sh
#
# Recreate repos listed by git/list-recent-repos.sh (run on the old Mac).
#
#   sh git/clone-repos.sh list.tsv          # print the plan, change nothing
#   sh git/clone-repos.sh list.tsv --run    # clone
#
# For each line: clone into the same path under ~/workspace (existing paths
# are skipped), add the other remotes, check out the same branch when the
# remote has it, and set the same per-repo user.email and core.sshCommand.
#
# Personal repos (git@github.com:rfloriano/...) are cloned through the
# github-rfloriano host alias, since ~/.ssh/config maps github.com to the work
# account. Remotes that point at a local path are dropped. GIT_SSH_COMMAND is
# unset so ~/.ssh/config picks the key by host.

LIST=$1
MODE=${2:-plan}
ROOT=${WORKSPACE:-$HOME/workspace}
NAME="Rafael Floriano da Silva"

[ -f "$LIST" ] || { echo "usage: sh $0 list.tsv [--run]"; exit 1; }
unset GIT_SSH_COMMAND

run() { # print, and execute in --run mode
  echo "  \$ $*"
  [ "$MODE" = "--run" ] && "$@"
}

personal_alias() {
  echo "$1" | sed 's#^git@github\.com:rfloriano/#git@github-rfloriano:rfloriano/#'
}

# Parents before nested repos: sort by path.
tail -n +2 "$LIST" | tr -d '\r' | sort -t "$(printf '\t')" -k2,2 |
while IFS="$(printf '\t')" read -r date path branch identity ssh unpushed dirty stashes remotes; do
  [ -n "$path" ] || continue
  dest="$ROOT/$path"
  echo "== $path  ($date, branch $branch)"

  if [ -e "$dest" ]; then
    echo "  skip: $dest already exists"
    continue
  fi

  # Keep remotes that aren't local paths; clone from origin, else the first one.
  kept=
  for pair in $remotes; do
    case ${pair#*=} in
      /*|file:*) echo "  drop remote ${pair%%=*} (local path)" ;;
      *) kept="$kept ${pair%%=*}=$(personal_alias "${pair#*=}")" ;;
    esac
  done
  clone_name=
  for pair in $kept; do [ "${pair%%=*}" = origin ] && clone_name=origin; done
  [ -n "$clone_name" ] || { set -- $kept; clone_name=${1%%=*}; }
  clone_url= others=
  for pair in $kept; do
    if [ "${pair%%=*}" = "$clone_name" ]; then clone_url=${pair#*=}; else others="$others $pair"; fi
  done
  [ -n "$clone_url" ] || { echo "  skip: no remote to clone from"; continue; }

  run mkdir -p "$(dirname "$dest")"
  run git clone -q -o "$clone_name" "$clone_url" "$dest" || { echo "  FAILED to clone"; continue; }

  for pair in $others; do
    run git -C "$dest" remote add "${pair%%=*}" "${pair#*=}"
  done

  case $branch in
    "(detached)") echo "  note: was on a detached HEAD; left on the default branch" ;;
    *)
      # The branch may be on a fork remote rather than the clone remote.
      found=
      if [ "$MODE" = "--run" ]; then
        for r in $clone_name $(for p in $others; do echo "${p%%=*}"; done); do
          git -C "$dest" ls-remote --exit-code -h "$r" "$branch" >/dev/null 2>&1 && { found=$r; break; }
        done
      else
        found=$clone_name
      fi
      if [ "$found" = "$clone_name" ]; then
        run git -C "$dest" checkout -q "$branch"
      elif [ -n "$found" ]; then
        run git -C "$dest" fetch -q "$found" "$branch"
        run git -C "$dest" checkout -q -b "$branch" --track "$found/$branch"
      else
        echo "  note: branch $branch isn't on any remote (only on the old Mac); left on the default branch"
      fi
      ;;
  esac

  # The gitconfig rules usually give the identity; the old Mac's is used only
  # when no rule matches (and it isn't the outdated work domain).
  if [ "$identity" != "-" ] && [ "$MODE" = "--run" ] && [ -z "$(git -C "$dest" config user.email)" ]; then
    case $identity in *@tucowsinc.com) identity=${identity%@*}@wavelo.com ;; esac
    run git -C "$dest" config user.name "$NAME"
    run git -C "$dest" config user.email "$identity"
  fi
  [ "$ssh" != "-" ] && run git -C "$dest" config core.sshCommand "ssh -i ~/.ssh/$ssh -o IdentitiesOnly=yes"

  [ "$unpushed$dirty$stashes" != "000" ] &&
    echo "  warning: old Mac had $unpushed unpushed commit(s), $dirty changed file(s), $stashes stash(es)"
done
