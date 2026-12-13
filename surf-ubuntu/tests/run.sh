#!/usr/bin/env bash
# Runs every tests/test_*.sh, prints a summary, exits non-zero on any
# failure (a failing assertion or a test file that exits non-zero).
set -u

dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
files=0
failed_files=0
passed=0
failed=0
skipped=0

shopt -s nullglob
for t in "$dir"/test_*.sh; do
    files=$((files + 1))
    echo "== $(basename "$t")"
    out=$(bash "$t" 2>&1)
    rc=$?
    printf '%s\n' "$out"
    p=$(printf '%s\n' "$out" | grep -c '^PASS ')
    f=$(printf '%s\n' "$out" | grep -c '^FAIL ')
    s=$(printf '%s\n' "$out" | grep -c '^SKIP ')
    passed=$((passed + p))
    failed=$((failed + f))
    skipped=$((skipped + s))
    if [[ $rc -ne 0 ]]; then
        failed_files=$((failed_files + 1))
    fi
done

echo
echo "files: $files, failed files: $failed_files"
echo "checks: $passed passed, $failed failed, $skipped skipped"

if [[ $files -eq 0 ]]; then
    echo "error: no tests found" >&2
    exit 1
fi
[[ $failed_files -eq 0 && $failed -eq 0 ]]
