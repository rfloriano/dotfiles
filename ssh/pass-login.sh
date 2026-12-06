#!/bin/sh
#
# Sign in to Proton Pass's CLI and (re)start the SSH agent. Use this instead of
# a bare `pass-cli login`: the agent service retries every 30 seconds while
# signed out, and a retry during the login can break saving the new session
# ("Error persisting session store"). So the agent is paused first.
#
#   ~/workspace/dotfiles/ssh/pass-login.sh

label=me.rfloriano.proton-pass-ssh-agent
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null

pass-cli login || exit 1

"$(dirname "$0")/install.sh"

for _ in $(seq 1 20); do
  SSH_AUTH_SOCK="$HOME/.ssh/proton-pass-agent.sock" ssh-add -l >/dev/null 2>&1 && break
  sleep 1
done
n=$(SSH_AUTH_SOCK="$HOME/.ssh/proton-pass-agent.sock" ssh-add -l 2>/dev/null | grep -c .)
echo "Proton Pass SSH agent: $n key(s)"
ssh -o BatchMode=yes -T git@github-rfloriano 2>&1 | grep -o 'Hi [^!]*!' || echo "personal GitHub: not working yet"
ssh -o BatchMode=yes -T git@github.com 2>&1 | grep -o 'Hi [^!]*!' || echo "work GitHub: not working yet"
