#!/usr/bin/env bash
# nm_keyfile_value FILE: print a secret, escaped for a NetworkManager keyfile. Prepended to NetworkManager-ensure-profiles
nm_keyfile_value() {
  if [ ! -r "$1" ]; then
    printf 'NetworkManager-ensure-profiles: unreadable secret %s\n' "$1" >&2
    return 1
  fi
  local v
  v=$(<"$1")
  v=${v//\\/\\\\}
  case $v in
  " "*) v="\\s${v:1}" ;;
  $'\t'*) v="\\t${v:1}" ;;
  esac
  printf '%s' "$v"
}
