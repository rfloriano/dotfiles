#!/bin/sh
#
# Brewfile, then every */install.sh. Run from the repo root (bootstrap.sh does).

cd "$(dirname "$0")" || exit 1

echo "› brew update"
brew update

echo "› brew bundle"
brew bundle --file=./Brewfile || echo "  Some Brewfile entries failed: see above, or run: brew bundle check --verbose"

# Every topic's installer; each one is idempotent.
find . -name install.sh -not -path './.git/*' | sort | while read -r installer; do
  echo "› $installer"
  sh -c "$installer"
done
