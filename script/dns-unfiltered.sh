#!/bin/sh
# Resolve through unfiltered encrypted DNS for a while (dns.upstreams.unfiltered), e.g. for a site a filtering
# resolver wrongly blocks, then come back to filtering Blocky. systemctl asks for authorization (polkit)
set -eu

usage() {
  printf 'Usage: dns-unfiltered [MINUTES|off|status]\n'
  printf '  MINUTES  Unfiltered DNS for that long (default: 15), then filtered again\n'
  printf '  off      Filtered DNS again now\n'
  printf '  status   Which DNS filtering is active\n'
}

active_unfiltered() {
  systemctl list-units --plain --no-legend --state=active 'blocky-unfiltered@*.service' | awk '{ print $1 }'
}

case "${1:-15}" in
-h | --help)
  usage
  ;;
off)
  systemctl start blocky.service # Conflicts with blocky-unfiltered@, which stops
  printf 'DNS filtered again\n'
  ;;
status)
  unit=$(active_unfiltered)
  if [ -n "$unit" ]; then
    since=$(systemctl show -P ActiveEnterTimestamp "$unit")
    minutes=${unit#blocky-unfiltered@}
    printf 'DNS unfiltered (%s minutes since %s)\n' "${minutes%.service}" "$since"
  elif systemctl is-active --quiet blocky.service; then
    printf 'DNS filtered\n'
  else
    printf 'Blocky is not running\n'
    exit 1
  fi
  ;;
*[!0-9]* | 0)
  usage >&2
  exit 2
  ;;
*)
  for unit in $(active_unfiltered); do
    systemctl stop "$unit" # Replaced by the new duration (stopping restarts filtered Blocky, stopped below)
  done
  systemctl start "blocky-unfiltered@$1.service"
  printf 'DNS unfiltered for %s minutes (dns-unfiltered off to stop earlier)\n' "$1"
  ;;
esac
