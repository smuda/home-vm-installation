#!/usr/bin/env bash
# Verify that a .vmx contains the expected key=value pairs. Keys and
# values compare case-insensitively: VMware treats keys that way, and
# Fusion may rewrite TRUE/FALSE casing.
set -u

usage() {
  echo "usage: check-vmx.sh <vmx-file> key=value..." >&2
  exit 2
}

[[ $# -ge 2 ]] || usage
vmx=$1
shift
if [[ ! -r $vmx || ! -f $vmx ]]; then
  echo "error: cannot read $vmx" >&2
  exit 2
fi
for pair in "$@"; do
  [[ $pair == ?*=* ]] || usage
done

status=0
for pair in "$@"; do
  key=${pair%%=*}
  want=${pair#*=}
  # Last occurrence wins, as in VMware's own parser.
  got=$(KEY=$key awk '
    BEGIN { k = tolower(ENVIRON["KEY"]) }
    {
      i = index($0, "=")
      if (!i) next
      n = substr($0, 1, i - 1)
      gsub(/^[ \t]+|[ \t]+$/, "", n)
      if (tolower(n) == k) {
        v = substr($0, i + 1)
        gsub(/^[ \t]+|[ \t\r]+$/, "", v)
        gsub(/^"|"$/, "", v)
        val = v; found = 1
      }
    }
    END { if (!found) exit 3; print val }
  ' "$vmx")
  rc=$?
  if [[ $rc -eq 3 ]]; then
    echo "FAIL $key: missing"
    status=1
  elif [[ $(printf '%s' "$got" | tr '[:upper:]' '[:lower:]') == "$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')" ]]; then
    echo "OK $key"
  else
    echo "FAIL $key: expected \"$want\", got \"$got\""
    status=1
  fi
done
exit "$status"
