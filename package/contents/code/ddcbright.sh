#!/bin/bash
# Backend for the Monitor Brightness plasmoid.
#   list            -> one line per DDC-capable monitor: BUS|MFG:MODEL:SERIAL
#   get BUS         -> "CURRENT MAX" of VCP 0x10 (brightness)
#   set BUS VALUE   -> sets VCP 0x10
# Errors are printed as "ERR <code>" on stdout.
command -v ddcutil >/dev/null 2>&1 || { echo "ERR nocmd"; exit 3; }

case "$1" in
  list)
    out=$(ddcutil detect --brief 2>&1)
    res=$(awk '
      /^Display [0-9]+/ { ok = 1; bus = ""; next }
      /^[^ \t]/         { ok = 0 }
      ok && /I2C bus:/  { bus = $3; sub("/dev/i2c-", "", bus) }
      ok && /Monitor:/  { sub(/^[ \t]*Monitor:[ \t]*/, ""); print bus "|" $0 }
    ' <<<"$out")
    if [ -n "$res" ]; then echo "$res"
    elif grep -qiE 'EACCES|permission' <<<"$out"; then echo "ERR perm"
    else echo "ERR none"; fi ;;
  get)
    out=$(ddcutil --bus "$2" -t getvcp 10 2>/dev/null) || { echo "ERR get"; exit 1; }
    awk '$1 == "VCP" { print $4, $5 }' <<<"$out" ;;
  set)
    ddcutil --bus "$2" --noverify setvcp 10 "$3" >/dev/null 2>&1 || { echo "ERR set"; exit 1; } ;;
  *)
    echo "usage: $0 list | get BUS | set BUS VALUE" >&2; exit 2 ;;
esac
