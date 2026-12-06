#!/bin/sh
#
# The "dotfiles AirDrop" shortcut: one action, Share via AirDrop. migrate-out.sh
# runs it (shortcuts run "dotfiles AirDrop" -i <files>) to send bundles.
# Shortcuts asks you to confirm adding it ("Add Shortcut").

name="dotfiles AirDrop"
shortcuts list 2>/dev/null | grep -qxF "$name" && exit 0

tmp=$(mktemp -d)
cp "$(dirname "$0")/dotfiles-airdrop.plist" "$tmp/$name.wflow"
if shortcuts sign --mode anyone --input "$tmp/$name.wflow" --output "$tmp/$name.shortcut" >/dev/null 2>&1; then
  open "$tmp/$name.shortcut"
  echo "  Shortcuts opened \"$name\": click Add Shortcut"
else
  echo "  Couldn't sign the \"$name\" shortcut (signed in to iCloud?); migrate-out.sh falls back to Finder's AirDrop"
fi
