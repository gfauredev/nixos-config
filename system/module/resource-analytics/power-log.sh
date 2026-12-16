#!/bin/sh
# Append one JSON line of cumulative energy counters (Intel RAPL powercap zones) and battery power draw
# to a daily file in $POWER_LOG_DIR. resource-report turns counter deltas into energy per interval.
set -eu

dir="${POWER_LOG_DIR:-/var/log/power}"
powercap="${POWERCAP_DIR:-/sys/class/powercap}"
power_supply="${POWER_SUPPLY_DIR:-/sys/class/power_supply}"
now=$(date +%s)

rapl=""
for zone in "$powercap"/intel-rapl:*; do # Package, core, uncore (iGPU), psys (platform)…
  [ -r "$zone/energy_uj" ] || continue
  rapl="${rapl:+$rapl,}\"${zone##*/}\":{\"name\":\"$(cat "$zone/name")\",\"uj\":$(cat "$zone/energy_uj"),\"max\":$(cat "$zone/max_energy_range_uj")}"
done

battery=""
for bat in "$power_supply"/BAT*; do
  [ -d "$bat" ] || continue
  if [ -r "$bat/power_now" ]; then
    uw=$(cat "$bat/power_now")
  elif [ -r "$bat/current_now" ] && [ -r "$bat/voltage_now" ]; then
    uw=$(($(cat "$bat/current_now") * $(cat "$bat/voltage_now") / 1000000)) # µA × µV → µW
  else
    continue
  fi
  battery=",\"bat\":{\"name\":\"${bat##*/}\",\"status\":\"$(cat "$bat/status")\",\"uw\":$uw}"
  break
done

boot=""
if [ -r /proc/sys/kernel/random/boot_id ]; then
  boot=",\"boot\":\"$(cat /proc/sys/kernel/random/boot_id)\""
fi

printf '{"t":%s%s,"rapl":{%s}%s}\n' "$now" "$boot" "$rapl" "$battery" >>"$dir/power_$(date +%Y%m%d).jsonl"
