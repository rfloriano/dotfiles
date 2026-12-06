#!/bin/sh
#
# This Mac's IPv4 addresses for a migration, fastest link first:
# Thunderbolt cable, then Ethernet, then Wi-Fi. Used by bootstrap.sh (to show
# them) and by migrate.sh (on the new Mac over SSH, to pick one).
#
#   sh migrate/addresses.sh            human-readable
#   sh migrate/addresses.sh --machine  "rank|kind|device|address" lines

ports=$(networksetup -listallhardwareports 2>/dev/null)
port_of() { printf '%s\n' "$ports" | awk -v d="$1" '/^Hardware Port:/ {p=substr($0, 16)} $0 == "Device: " d {print p; exit}'; }

list() {
  for dev in $(ifconfig -l); do
    ip=$(ipconfig getifaddr "$dev" 2>/dev/null) || continue
    case $dev in
      bridge*) rank=1 kind=thunderbolt ;;
      lo*|utun*|awdl*|llw*|anpi*|ap*|gif*|stf*) continue ;;
      *) case $(port_of "$dev") in
           Wi-Fi|AirPort) rank=3 kind=wifi ;;
           Thunderbolt\ Bridge) rank=1 kind=thunderbolt ;;
           '') continue ;;
           *) rank=2 kind=ethernet ;;
         esac ;;
    esac
    echo "$rank|$kind|$dev|$ip"
  done | sort -t'|' -k1,1n
}

if [ "${1:-}" = --machine ]; then
  list
  exit 0
fi

echo "  This Mac: $(scutil --get ComputerName) ($(scutil --get LocalHostName).local)"
found=$(list)
if [ -z "$found" ]; then
  echo "  No network address yet: connect a cable or join Wi-Fi."
  exit 0
fi
printf '%s\n' "$found" | while IFS='|' read -r rank kind dev ip; do
  case $kind in
    thunderbolt) label="Thunderbolt cable" ;;
    ethernet) label="Ethernet ($(port_of "$dev"))" ;;
    wifi) label="Wi-Fi" ;;
  esac
  printf '  %s. %-38s %-16s (%s)\n' "$rank" "$label" "$ip" "$dev"
done
printf '%s\n' "$found" | grep -q '^1|' || echo "  (no Thunderbolt cable to another Mac: connect one for the fastest copy)"
