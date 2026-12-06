#!/bin/bash
#
# Node: the latest release through nvm, as the default.

export NVM_DIR="$HOME/.nvm"
mkdir -p "$NVM_DIR"
nvm_sh="$(brew --prefix nvm 2>/dev/null)/nvm.sh"
[ -s "$nvm_sh" ] || { echo "  nvm missing: run brew bundle first"; exit 0; }
# shellcheck source=/dev/null
. "$nvm_sh"

nvm install node >/dev/null && nvm alias default node >/dev/null
exit 0
