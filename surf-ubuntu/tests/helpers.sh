#!/usr/bin/env bash
# shellcheck disable=SC2034 # consumed by the sourcing test
# Tiny assert helper, sourced by tests/test_*.sh. Tests are plain bash
# and print PASS/FAIL/SKIP lines; run.sh counts them.

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(dirname "$TESTS_DIR")

T_PASS=0
T_FAIL=0
T_SKIP=0

mk_scratch() {
    mktemp -d "${TMPDIR:-/tmp}/surf-test.XXXXXX"
}

pass() {
    T_PASS=$((T_PASS + 1))
    printf 'PASS %s\n' "$1"
}

fail() {
    local name=$1
    shift
    T_FAIL=$((T_FAIL + 1))
    printf 'FAIL %s\n' "$name"
    local line
    for line in "$@"; do
        printf '     %s\n' "$line"
    done
}

skip() {
    T_SKIP=$((T_SKIP + 1))
    printf 'SKIP %s: %s\n' "$1" "$2"
}

assert_eq() { # name expected actual
    if [[ "$2" == "$3" ]]; then
        pass "$1"
    else
        fail "$1" "expected: $2" "actual:   $3"
    fi
}

assert_contains() { # name haystack needle
    if [[ "$2" == *"$3"* ]]; then
        pass "$1"
    else
        fail "$1" "expected to contain: $3" "actual: $2"
    fi
}

assert_not_contains() { # name haystack needle
    if [[ "$2" != *"$3"* ]]; then
        pass "$1"
    else
        fail "$1" "expected not to contain: $3" "actual: $2"
    fi
}

# Run a command in the current shell, capturing OUT, ERR and RC.
run_cmd() {
    local o e
    o=$(mktemp "${TMPDIR:-/tmp}/surf-out.XXXXXX")
    e=$(mktemp "${TMPDIR:-/tmp}/surf-err.XXXXXX")
    "$@" >"$o" 2>"$e"
    RC=$?
    OUT=$(<"$o")
    ERR=$(<"$e")
    rm -f "$o" "$e"
}

finish() {
    printf '%s: %d passed, %d failed, %d skipped\n' \
        "$(basename "$0")" "$T_PASS" "$T_FAIL" "$T_SKIP"
    [[ $T_FAIL -eq 0 ]]
}
