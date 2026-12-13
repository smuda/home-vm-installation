#!/usr/bin/env bash
# shellcheck disable=SC2016,SC1091
# Tests for scripts/lib.sh. Not run with set -e: lib functions must
# return non-zero rather than exit, and we check that by surviving.

# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/scripts/lib.sh"

scratch=$(mk_scratch)

# --- hcl_string_var ---------------------------------------------------
f="$scratch/vars.hcl"
{
    echo '# ubuntu_version = "commented"'
    echo 'ubuntu_version_extra = "nope"'
    echo 'my_ubuntu_version = "nope2"'
    echo 'ubuntu_version = "26.04.1"'
    echo 'ubuntu_version = "second"'
    echo '  iso_url   =   "https://example.com/a b.iso"'
    printf '\tindented\t=\t"tabbed"\n'
    echo 'cpus = 4'
    echo 'tight="x"'
} >"$f"

run_cmd hcl_string_var ubuntu_version "$f"
assert_eq "hcl_string_var: prints first match" "26.04.1" "$OUT"
assert_eq "hcl_string_var: rc 0 on match" "0" "$RC"

run_cmd hcl_string_var iso_url "$f"
assert_eq "hcl_string_var: tolerates leading and inner whitespace" \
    "https://example.com/a b.iso" "$OUT"

run_cmd hcl_string_var indented "$f"
assert_eq "hcl_string_var: tabs" "tabbed" "$OUT"

run_cmd hcl_string_var tight "$f"
assert_eq "hcl_string_var: no spaces around =" "x" "$OUT"

run_cmd hcl_string_var cpus "$f"
assert_eq "hcl_string_var: non-string value is not found (rc)" "1" "$RC"
assert_eq "hcl_string_var: non-string value error text" \
    "error: cpus not found in $f" "$ERR"

run_cmd hcl_string_var missing_name "$f"
assert_eq "hcl_string_var: missing name rc" "1" "$RC"
assert_eq "hcl_string_var: missing name error" \
    "error: missing_name not found in $f" "$ERR"
assert_eq "hcl_string_var: missing name prints nothing on stdout" "" "$OUT"

run_cmd hcl_string_var ubuntu_version "$scratch/no-such-file.hcl"
assert_eq "hcl_string_var: missing file rc" "1" "$RC"
assert_eq "hcl_string_var: missing file error" \
    "error: ubuntu_version not found in $scratch/no-such-file.hcl" "$ERR"

# --- require_commands -------------------------------------------------
run_cmd require_commands ls cat
assert_eq "require_commands: all present rc" "0" "$RC"
assert_eq "require_commands: all present silent" "" "$ERR"

run_cmd require_commands ls surf-no-such-cmd-1 surf-no-such-cmd-2
assert_eq "require_commands: first missing rc" "1" "$RC"
assert_eq "require_commands: reports first missing only" \
    "error: missing required command: surf-no-such-cmd-1" "$ERR"

# --- require_absent ---------------------------------------------------
run_cmd require_absent "$scratch/does-not-exist.vmwarevm"
assert_eq "require_absent: absent rc" "0" "$RC"

mkdir "$scratch/exists dir"
run_cmd require_absent "$scratch/exists dir"
assert_eq "require_absent: existing dir (with space) rc" "1" "$RC"
assert_eq "require_absent: existing dir error" \
    "error: output directory already exists: $scratch/exists dir" "$ERR"

: >"$scratch/a-file"
run_cmd require_absent "$scratch/a-file"
assert_eq "require_absent: existing file rc" "1" "$RC"
assert_contains "require_absent: existing file error" "$ERR" \
    "error: output directory already exists: $scratch/a-file"

# --- resolve_password -------------------------------------------------
export SURF_T_PW='from env'
run_cmd resolve_password SURF_T_PW Admin </dev/null
assert_eq "resolve_password: env value printed" "from env" "$OUT"
assert_eq "resolve_password: env rc" "0" "$RC"
assert_eq "resolve_password: env path does not prompt" "" "$ERR"

# Stdin must not be read when the env var is set: the lines are
# still there for the next reader.
run_cmd bash -c '
    source "$1"
    export SURF_T_PW=x
    resolve_password SURF_T_PW Admin >/dev/null
    IFS= read -r left
    printf "%s" "$left"
' _ "$ROOT_DIR/scripts/lib.sh" <<<"untouched"
assert_eq "resolve_password: env set reads nothing from stdin" \
    "untouched" "$OUT"
unset SURF_T_PW

unset SURF_T_PW
run_cmd resolve_password SURF_T_PW Admin <<<$'hunter2\nhunter2'
assert_eq "resolve_password: stdin match prints password" "hunter2" "$OUT"
assert_eq "resolve_password: stdin match rc" "0" "$RC"
assert_not_contains "resolve_password: prompts never on stdout" \
    "$OUT" "password"

export SURF_T_PW=''
run_cmd resolve_password SURF_T_PW Surf <<<$'fallback\nfallback'
assert_eq "resolve_password: empty env var falls back to stdin" \
    "fallback" "$OUT"
unset SURF_T_PW

run_cmd resolve_password SURF_T_PW Admin <<<$'a b\\c$d "q" \x27s\x27\na b\\c$d "q" \x27s\x27'
assert_eq "resolve_password: spaces, backslash and quotes kept" \
    'a b\c$d "q" '"'s'" "$OUT"

run_cmd resolve_password SURF_T_PW Admin <<<$'\n'
assert_eq "resolve_password: empty rc" "1" "$RC"
assert_contains "resolve_password: empty error" "$ERR" \
    "error: Admin password must not be empty"
assert_eq "resolve_password: empty prints nothing on stdout" "" "$OUT"

run_cmd resolve_password SURF_T_PW Surf </dev/null
assert_eq "resolve_password: closed stdin rc" "1" "$RC"
assert_contains "resolve_password: closed stdin is empty error" "$ERR" \
    "error: Surf password must not be empty"

run_cmd resolve_password SURF_T_PW Surf <<<$'one\ntwo'
assert_eq "resolve_password: mismatch rc" "1" "$RC"
assert_contains "resolve_password: mismatch error" "$ERR" \
    "error: Surf passwords do not match"
assert_eq "resolve_password: mismatch prints nothing on stdout" "" "$OUT"

# --- resolve_password: spaces and control characters ------------------
export SURF_T_PW='  padded pw  '
run_cmd resolve_password SURF_T_PW Admin </dev/null
assert_eq "resolve_password: env keeps leading/trailing spaces" \
    "  padded pw  " "$OUT"
unset SURF_T_PW

run_cmd resolve_password SURF_T_PW Admin <<<$'  padded pw  \n  padded pw  '
assert_eq "resolve_password: prompt keeps leading/trailing spaces" \
    "  padded pw  " "$OUT"
assert_eq "resolve_password: prompt spaces rc" "0" "$RC"

run_cmd resolve_password SURF_T_PW Admin <<<$'pw \n pw'
assert_eq "resolve_password: spaces are significant in the match" "1" "$RC"
assert_contains "resolve_password: spaces mismatch error" "$ERR" \
    "error: Admin passwords do not match"

cntrl_err="error: Admin password must not contain control characters"

export SURF_T_PW=$'ab\ncd'
run_cmd resolve_password SURF_T_PW Admin </dev/null
assert_eq "resolve_password: env newline rc" "1" "$RC"
assert_contains "resolve_password: env newline error" "$ERR" "$cntrl_err"
assert_eq "resolve_password: env newline prints nothing" "" "$OUT"

export SURF_T_PW=$'ab\tcd'
run_cmd resolve_password SURF_T_PW Admin </dev/null
assert_eq "resolve_password: env tab rc" "1" "$RC"
assert_contains "resolve_password: env tab error" "$ERR" "$cntrl_err"
assert_eq "resolve_password: env tab prints nothing" "" "$OUT"

export SURF_T_PW=$'abcd\r'
run_cmd resolve_password SURF_T_PW Admin </dev/null
assert_eq "resolve_password: env CR rc" "1" "$RC"
assert_contains "resolve_password: env CR error" "$ERR" "$cntrl_err"
unset SURF_T_PW

run_cmd resolve_password SURF_T_PW Admin <<<$'ab\tcd\nab\tcd'
assert_eq "resolve_password: prompt tab rc" "1" "$RC"
assert_contains "resolve_password: prompt tab error" "$ERR" "$cntrl_err"
assert_eq "resolve_password: prompt tab prints nothing" "" "$OUT"

run_cmd resolve_password SURF_T_PW Admin <<<$'ab\x01cd\nab\x01cd'
assert_eq "resolve_password: prompt SOH rc" "1" "$RC"
assert_contains "resolve_password: prompt SOH error" "$ERR" "$cntrl_err"

run_cmd resolve_password SURF_T_PW Admin <<<$'abcd\r\nabcd\r'
assert_eq "resolve_password: prompt CRLF input rc" "1" "$RC"
assert_contains "resolve_password: prompt CRLF error" "$ERR" "$cntrl_err"

run_cmd resolve_password SURF_T_PW Surf <<<$'ab\tcd\nother'
assert_contains "resolve_password: control char reported before mismatch" \
    "$ERR" "error: Surf password must not contain control characters"
assert_not_contains "resolve_password: no mismatch error for control char" \
    "$ERR" "do not match"

run_cmd resolve_password SURF_T_PW Admin <<<$'tab-free ünïcode\ntab-free ünïcode'
assert_eq "resolve_password: printable non-ASCII accepted rc" "0" "$RC"

# --- hash_password ----------------------------------------------------
if printf x | openssl passwd -6 -stdin >/dev/null 2>&1; then
    run_cmd hash_password <<<'correct horse'
    h=$OUT
    assert_eq "hash_password: rc" "0" "$RC"
    case "$h" in
        '$6$'*) pass "hash_password: starts with \$6\$" ;;
        *) fail "hash_password: starts with \$6\$" "actual: $h" ;;
    esac

    salt=${h#\$6\$}
    salt=${salt%%\$*}
    expect=$(printf 'correct horse\n' | openssl passwd -6 -salt "$salt" -stdin)
    assert_eq "hash_password: hash verifies against the password" \
        "$expect" "$h"

    run_cmd hash_password <<<'correct horse'
    assert_not_contains "hash_password: salted (two hashes differ)" \
        "$OUT" "$h"

    run_cmd hash_password <<<'correct horse'
    assert_not_contains "hash_password: plaintext not in output" \
        "$OUT" "correct horse"
else
    skip "hash_password" "openssl here does not support passwd -6"
fi

finish
