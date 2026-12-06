#!/bin/sh
#
# Run by ssh/config (Match exec) before connecting to GitHub. Silent when ssh
# can authenticate; when it's about to fail because Proton Pass's agent isn't
# serving keys and the key file isn't there either, says so. Always exits 1,
# so the Match never applies any setting: it only prints.
#
#   agent-hint.sh <private key path> [agent socket]

key=$1
sock=${2:-$HOME/.ssh/proton-pass-agent.sock}

[ -f "$key" ] && exit 1                                        # key file: ssh uses it
SSH_AUTH_SOCK=$sock ssh-add -l >/dev/null 2>&1 && exit 1       # agent is serving keys

cat >&2 <<MSG
Proton Pass SSH agent isn't serving keys (and ${key##*/} isn't in ~/.ssh). Run: pass-cli login
(the agent reloads within 30 seconds; status: launchctl print gui/$(id -u)/me.rfloriano.proton-pass-ssh-agent)
MSG
exit 1
