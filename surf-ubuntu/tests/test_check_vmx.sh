#!/usr/bin/env bash
# shellcheck disable=SC2016,SC1091
# Tests for scripts/check-vmx.sh. Output is checked on stdout+stderr
# combined, since the spec does not say which stream carries OK/FAIL.

# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

check="$ROOT_DIR/scripts/check-vmx.sh"
scratch=$(mk_scratch)
vmx="$scratch/surf.vmx"
cat >"$vmx" <<'VMX'
.encoding = "UTF-8"
displayName = "surf"
isolation.tools.copy.disable = "TRUE"
isolation.tools.paste.disable = "TRUE"
Mks.Enable3D = "FALSE"
sound.present.extra = "TRUE"
gui.fitGuestUsingNativeDisplayResolution = "FALSE"
note = "a=b"
VMX

run_check() {
    run_cmd bash "$check" "$@"
    ALL="$OUT"$'\n'"$ERR"
}

run_check "$vmx" isolation.tools.copy.disable=TRUE
assert_eq "check-vmx: matching pair rc" "0" "$RC"
assert_contains "check-vmx: matching pair prints OK" "$ALL" \
    "OK isolation.tools.copy.disable"

run_check "$vmx" isolation.tools.copy.disable=true
assert_eq "check-vmx: value compare is case-insensitive rc" "0" "$RC"
assert_contains "check-vmx: value case-insensitive OK" "$ALL" \
    "OK isolation.tools.copy.disable"

run_check "$vmx" ISOLATION.Tools.Copy.DISABLE=TRUE
assert_eq "check-vmx: key compare is case-insensitive rc" "0" "$RC"

run_check "$vmx" mks.enable3d=false
assert_eq "check-vmx: key in vmx has different case, rc" "0" "$RC"

run_check "$vmx" isolation.tools.copy.disable=FALSE
assert_eq "check-vmx: wrong value rc" "1" "$RC"
assert_contains "check-vmx: wrong value message" "$ALL" \
    'FAIL isolation.tools.copy.disable: expected "FALSE", got "TRUE"'

run_check "$vmx" no.such.key=TRUE
assert_eq "check-vmx: missing key rc" "1" "$RC"
assert_contains "check-vmx: missing key message" "$ALL" \
    "FAIL no.such.key: missing"

run_check "$vmx" sound.present=TRUE
assert_eq "check-vmx: key is not a prefix match (rc)" "1" "$RC"
assert_contains "check-vmx: key prefix reported missing" "$ALL" \
    "FAIL sound.present: missing"

run_check "$vmx" displayName=sur
assert_eq "check-vmx: value is not a substring match" "1" "$RC"

run_check "$vmx" note=a=b
assert_eq "check-vmx: value may contain =" "0" "$RC"

run_check "$vmx" isolation.tools.copy.disable=TRUE no.such.key=1 \
    isolation.tools.paste.disable=FALSE
assert_eq "check-vmx: mixed pairs exit 1" "1" "$RC"
assert_contains "check-vmx: mixed pairs still report OK" "$ALL" \
    "OK isolation.tools.copy.disable"
assert_contains "check-vmx: mixed pairs report missing" "$ALL" \
    "FAIL no.such.key: missing"
assert_contains "check-vmx: mixed pairs report mismatch" "$ALL" \
    'FAIL isolation.tools.paste.disable: expected "FALSE", got "TRUE"'

run_check "$vmx" isolation.tools.copy.disable=TRUE \
    isolation.tools.paste.disable=TRUE \
    gui.fitGuestUsingNativeDisplayResolution=FALSE
assert_eq "check-vmx: all pairs ok exit 0" "0" "$RC"
assert_contains "check-vmx: reports every OK (last pair)" "$ALL" \
    "OK gui.fitGuestUsingNativeDisplayResolution"

usage='usage: check-vmx.sh <vmx-file> key=value...'
run_check
assert_eq "check-vmx: no args exit 2" "2" "$RC"
assert_contains "check-vmx: no args usage" "$ALL" "$usage"

run_check "$vmx"
assert_eq "check-vmx: no pairs exit 2" "2" "$RC"
assert_contains "check-vmx: no pairs usage" "$ALL" "$usage"

run_check "$scratch/nope.vmx" a=b
assert_eq "check-vmx: unreadable file exit 2" "2" "$RC"

finish
