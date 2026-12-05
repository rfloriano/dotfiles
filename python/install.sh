#!/bin/sh
#
# Python: the latest 3.x through pyenv as the global default, the packages in
# python/requirements.txt, and poetry through uv.

command -v pyenv >/dev/null || { echo "  pyenv missing: run brew bundle first"; exit 0; }

latest=$(pyenv latest -k 3)
pyenv install -s "$latest"
pyenv global "$latest"
pyenv exec pip install -q --upgrade pip
pyenv exec pip install -q -r ./python/requirements.txt

command -v uv >/dev/null && uv tool install -q poetry 2>/dev/null
exit 0
