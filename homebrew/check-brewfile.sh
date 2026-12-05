#!/bin/sh
#
# Check that every Brewfile entry still exists: formulae and casks in Homebrew
# (and aren't disabled or deprecated), App Store apps in the App Store. Run it
# on any Mac, or let the weekly GitHub Action (.github/workflows/brewfile.yml)
# run it. Prints one line per problem; exits 1 if there is any.
#
#   sh homebrew/check-brewfile.sh [Brewfile]

BREWFILE=${1:-$(dirname "$0")/../Brewfile}
problems=0
err=$(mktemp)
trap 'rm -f "$err"' EXIT
why() { head -1 "$err" | sed 's/^Error: //'; }
report() { echo "$1"; problems=$((problems + 1)); }

# Third-party taps must be tapped (and trusted) before their formulae resolve.
# Taps come from tap lines and from qualified names like cask 'user/tap/name'.
{ grep "^tap '" "$BREWFILE" | cut -d"'" -f2
  grep -E "^(brew|cask) '[^'/]+/[^'/]+/" "$BREWFILE" | cut -d"'" -f2 | cut -d/ -f1-2
} | sort -u | while IFS= read -r tap; do
  brew tap "$tap" >/dev/null 2>&1 || echo "tap $tap: can't be tapped"
  brew trust "$tap" >/dev/null 2>&1 || echo "tap $tap: can't be trusted ($(brew trust "$tap" 2>&1 | head -1))"
done

while IFS= read -r line; do
  kind=${line%% *}
  name=$(echo "$line" | cut -d"'" -f2)
  case $kind in
    brew)
      json=$(brew info --json=v2 --formula "$name" 2>"$err") ||
        { report "brew '$name': not found: $(why)"; continue; }
      status=$(printf "%s" "$json" | jq -r '.formulae[0] | if .disabled then "disabled: \(.disable_reason // "")" elif .deprecated then "deprecated: \(.deprecation_reason // "")" else "" end')
      [ -n "$status" ] && report "brew '$name': $status"
      ;;
    cask)
      json=$(brew info --json=v2 --cask "$name" 2>"$err") ||
        { report "cask '$name': not found: $(why)"; continue; }
      status=$(printf "%s" "$json" | jq -r '.casks[0] | if .disabled then "disabled: \(.disable_reason // "")" elif .deprecated then "deprecated: \(.deprecation_reason // "")" else "" end')
      [ -n "$status" ] && report "cask '$name': $status"
      ;;
    mas)
      id=$(echo "$line" | sed -E 's/.*id: *([0-9]+).*/\1/')
      count=$(curl -fsS "https://itunes.apple.com/lookup?id=$id" 2>/dev/null | jq -r '.resultCount // 0')
      [ "$count" = 0 ] && report "mas '$name' ($id): not in the App Store anymore"
      ;;
  esac
done <<EOF
$(grep -E "^(brew|cask|mas) " "$BREWFILE")
EOF

if [ "$problems" -eq 0 ]; then
  echo "Every Brewfile entry is available."
else
  exit 1
fi
