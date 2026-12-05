#!/bin/sh
#
# Go tools from go/tools.txt, into the GOPATH zshrc uses. Tools already
# installed are skipped; to update one: go install <path>@latest

command -v go >/dev/null || { echo "  go missing: run brew bundle first"; exit 0; }
export GOPATH="$HOME/workspace/go"

grep -vE '^(#|$)' ./go/tools.txt | while IFS= read -r pkg; do
  [ -x "$GOPATH/bin/${pkg##*/}" ] || go install "$pkg@latest"
done
