#!/bin/sh
#
# Rebuild the Dock: these apps in this order, then Downloads on the right.
# Apps that aren't installed are skipped. Needs dockutil (Brewfile).
# Run: sh ~/workspace/dotfiles/osx/dock.sh

set -e

command -v dockutil >/dev/null || { echo "dockutil not found; run brew bundle first"; exit 1; }

S=/System/Applications
A=/Applications

dockutil --remove all --no-restart >/dev/null

# Each line is one Dock item. Alternatives separated by "|": the first that exists is used.
while IFS= read -r entry; do
  [ -z "$entry" ] && continue
  added=
  old_ifs=$IFS; IFS='|'
  for app in $entry; do
    if [ -e "$app" ]; then
      dockutil --add "$app" --no-restart >/dev/null
      added=1
      break
    fi
  done
  IFS=$old_ifs
  [ -n "$added" ] || echo "  skipped (not installed): $entry"
done <<EOF
$S/Apps.app
$S/Messages.app
$S/Mail.app
$S/Maps.app
$S/Photos.app
$S/FaceTime.app
$S/Calendar.app
$S/Contacts.app
$S/Reminders.app
$S/Notes.app
$S/Freeform.app
$S/TV.app
$S/Music.app
$A/Pages Creator Studio.app|$A/Pages.app
$S/Podcasts.app
$A/Keynote Creator Studio.app|$A/Keynote.app
$A/Numbers Creator Studio.app|$A/Numbers.app
$S/App Store.app
$S/Siri AI.app
$S/System Settings.app
$S/iPhone Mirroring.app
$A/Firefox.app
$A/Claude.app
EOF

dockutil --add "$HOME/Downloads" --view fan --display stack --section others --no-restart >/dev/null

killall Dock
