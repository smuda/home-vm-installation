#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016
# Tests for scripts/guest/removelist.sh.

# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
# shellcheck source=../scripts/guest/removelist.sh
source "$ROOT_DIR/scripts/guest/removelist.sh"

scratch=$(mk_scratch)

# --- parse_remove_list ------------------------------------------------
list="$scratch/list.txt"
{
    echo '# header comment'
    echo ''
    echo 'firefox'
    echo '   '
    echo '  # indented comment'
    echo 'snap:firefox'
    printf '\tcups-*\t\n'
    echo '  libreoffice*  '
    printf 'last-no-newline'
} >"$list"

out=$(parse_remove_list "$list")
expected=$'firefox\nsnap:firefox\ncups-*\nlibreoffice*\nlast-no-newline'
assert_eq "parse_remove_list: drops blanks/comments, trims, keeps order" \
    "$expected" "$out"

: >"$scratch/empty.txt"
assert_eq "parse_remove_list: empty file prints nothing" "" \
    "$(parse_remove_list "$scratch/empty.txt")"

printf '# a\n\n   \n' >"$scratch/only-comments.txt"
assert_eq "parse_remove_list: only comments prints nothing" "" \
    "$(parse_remove_list "$scratch/only-comments.txt")"

# --- remove_list_conflicts --------------------------------------------
pkgs="$scratch/pkgs.txt"
printf '%s\n' gnome-shell libreoffice-core libcups2 cups-common nautilus \
    firefox-locale-en >"$pkgs"

printf 'libreoffice*\ncups\n' >"$scratch/l1.txt"
assert_eq "conflicts: glob matches hard Depends" "libreoffice-core" \
    "$(remove_list_conflicts "$scratch/l1.txt" "$pkgs")"

printf 'cups\navahi-daemon\n' >"$scratch/l2.txt"
assert_eq "conflicts: no match prints nothing" "" \
    "$(remove_list_conflicts "$scratch/l2.txt" "$pkgs")"

printf 'gnome-shell\n' >"$scratch/l3.txt"
assert_eq "conflicts: exact name matches" "gnome-shell" \
    "$(remove_list_conflicts "$scratch/l3.txt" "$pkgs")"

printf 'cups\n' >"$scratch/l4.txt"
assert_eq "conflicts: exact entry is not a substring match" "" \
    "$(remove_list_conflicts "$scratch/l4.txt" "$pkgs")"

printf 'snap:gnome-shell\nsnap:*\n' >"$scratch/l5.txt"
assert_eq "conflicts: snap entries are ignored" "" \
    "$(remove_list_conflicts "$scratch/l5.txt" "$pkgs")"

printf '# nautilus\n\n' >"$scratch/l6.txt"
assert_eq "conflicts: commented entries are ignored" "" \
    "$(remove_list_conflicts "$scratch/l6.txt" "$pkgs")"

printf 'nautilus\ngnome-*\n' >"$scratch/l7.txt"
assert_eq "conflicts: multiple matches all reported" \
    $'nautilus\ngnome-shell' \
    "$(remove_list_conflicts "$scratch/l7.txt" "$pkgs")"

printf '*\n' >"$scratch/l8.txt"
printf 'a\n\nb\n' >"$scratch/pk8.txt"
assert_eq "conflicts: blank package lines skipped" $'a\nb' \
    "$(remove_list_conflicts "$scratch/l8.txt" "$scratch/pk8.txt")"

remove_list_conflicts "$scratch/l1.txt" "$pkgs" >/dev/null
assert_eq "conflicts: rc 0 even when matches found" "0" "$?"
remove_list_conflicts "$scratch/l2.txt" "$pkgs" >/dev/null
assert_eq "conflicts: rc 0 when none" "0" "$?"

# The shipped list must not hit the packages that make up the desktop.
shipped=$(parse_remove_list "$ROOT_DIR/remove-packages.txt")
assert_contains "shipped list: has entries" "$shipped" "snap:firefox"
printf 'ubuntu-desktop-minimal\ngnome-shell\nnetworkmanager\n' >"$scratch/core.txt"
assert_eq "shipped list: does not hit core desktop packages" "" \
    "$(remove_list_conflicts "$ROOT_DIR/remove-packages.txt" "$scratch/core.txt")"

# --- apt_sim_removed / removal_casualties -----------------------------
# A trimmed copy of the real 26.04.1 dry run: libspa-0.2-bluetooth took
# gnome-settings-daemon (an alternative Depends) and the desktop.
cat >"$scratch/sim.txt" <<'SIM'
NOTE: This is only a simulation!
Inst notification-daemon (3.20.0-5build1 Ubuntu:26.04/resolute [arm64])
Purg bluez [5.85-4ubuntu0.5]
Purg libspa-0.2-bluetooth [1.4.9-1]
Purg gnome-settings-daemon [50.0-1ubuntu1]
Purg gdm3 [50.3-0ubuntu0.2]
Remv ipp-usb [0.9.31-1]
Purg ubuntu-desktop-minimal [1.570.4]
Conf notification-daemon (3.20.0-5build1 Ubuntu:26.04/resolute [arm64])
0 upgraded, 1 newly installed, 6 to remove and 50 not upgraded.
SIM
apt_sim_removed <"$scratch/sim.txt" >"$scratch/removed.txt"
assert_eq "sim: Purg and Remv lines, names only, sorted" \
    $'bluez\ngdm3\ngnome-settings-daemon\nipp-usb\nlibspa-0.2-bluetooth\nubuntu-desktop-minimal' \
    "$(cat "$scratch/removed.txt")"
printf 'NOTE: This is only a simulation!\n' | apt_sim_removed >/dev/null
assert_eq "sim: rc 0 when nothing is removed" "0" "$?"

printf '%s\n' ubuntu-desktop-minimal gdm3 gnome-settings-daemon pipewire >"$scratch/protected.txt"
printf '%s\n' bluez libspa-0.2-bluetooth >"$scratch/doomed.txt"
assert_eq "casualties: protected packages the list did not name" \
    $'gdm3\ngnome-settings-daemon\nubuntu-desktop-minimal' \
    "$(removal_casualties "$scratch/removed.txt" "$scratch/protected.txt" "$scratch/doomed.txt")"
printf '%s\n' bluez ipp-usb >"$scratch/removed2.txt"
assert_eq "casualties: side removals of unprotected packages pass" "" \
    "$(removal_casualties "$scratch/removed2.txt" "$scratch/protected.txt" "$scratch/doomed.txt")"
printf '%s\n' gdm3 >"$scratch/doomed3.txt"
printf '%s\n' gdm3 >"$scratch/removed3.txt"
assert_eq "casualties: a protected package the list names is not one" "" \
    "$(removal_casualties "$scratch/removed3.txt" "$scratch/protected.txt" "$scratch/doomed3.txt")"
: >"$scratch/empty.txt"
assert_eq "casualties: nothing removed, nothing reported" "" \
    "$(removal_casualties "$scratch/empty.txt" "$scratch/protected.txt" "$scratch/doomed.txt")"

# --- apt_sim_installed / removal_unlisted -----------------------------
assert_eq "sim installs: Inst lines only, names only" "notification-daemon" \
    "$(apt_sim_installed <"$scratch/sim.txt")"
assert_eq "sim installs: none in a pure removal" "" \
    "$(grep -v '^Inst' "$scratch/sim.txt" | apt_sim_installed)"
assert_eq "unlisted: every doomed name removed reports nothing" "" \
    "$(removal_unlisted "$scratch/removed.txt" "$scratch/doomed.txt")"
printf '%s\n' bluez libspa-0.2-bluetooth zzz-held >"$scratch/doomed4.txt"
assert_eq "unlisted: doomed name the dry run keeps is reported" "zzz-held" \
    "$(removal_unlisted "$scratch/removed.txt" "$scratch/doomed4.txt")"
assert_eq "unlisted: unparsed dry run reports every doomed name" \
    $'bluez\nlibspa-0.2-bluetooth' \
    "$(removal_unlisted "$scratch/empty.txt" "$scratch/doomed.txt")"

# --- apt_sim_consistent -----------------------------------------------
apt_sim_consistent <"$scratch/sim.txt"
assert_eq "consistent: summary count matches Remv/Purg lines" "0" "$?"
printf '0 upgraded, 0 newly installed, 0 to remove and 3 not upgraded.\n' |
    apt_sim_consistent
assert_eq "consistent: nothing to remove" "0" "$?"
grep -v 'to remove' "$scratch/sim.txt" | apt_sim_consistent
assert_eq "consistent: no summary line fails" "1" "$?"
sed 's/^Purg /Gone /' "$scratch/sim.txt" | apt_sim_consistent
assert_eq "consistent: removals not parsed fails" "1" "$?"
sed 's/6 to remove/7 to remove/' "$scratch/sim.txt" | apt_sim_consistent
assert_eq "consistent: count mismatch fails" "1" "$?"
{ cat "$scratch/sim.txt"; tail -1 "$scratch/sim.txt"; } | apt_sim_consistent
assert_eq "consistent: two summary lines fail" "1" "$?"
apt_sim_consistent </dev/null
assert_eq "consistent: empty output fails" "1" "$?"

# The 26.04.1 cascade: the shipped list must not name the plugin that
# gnome-settings-daemon and pipewire-audio need.
assert_not_contains "shipped list: keeps libspa-0.2-bluetooth" \
    "$(parse_remove_list "$ROOT_DIR/remove-packages.txt")" "libspa-0.2-bluetooth"

# --- remove_list_matches ----------------------------------------------
printf 'libreoffice*\nsnap:nautilus\n# gnome-shell\nfirefox-locale-en\ncups\n' \
    >"$scratch/m1.txt"
assert_eq "matches: stdin names, globs and exact, no snap/comment" \
    $'libreoffice-core\nfirefox-locale-en' \
    "$(printf '%s\n' gnome-shell libreoffice-core nautilus cups-common \
        firefox-locale-en | remove_list_matches "$scratch/m1.txt")"

assert_eq "matches: empty stdin prints nothing" "" \
    "$(remove_list_matches "$scratch/m1.txt" </dev/null)"

assert_eq "matches: blank lines on stdin skipped" $'a\nb' \
    "$(printf 'a\n\nb\n' | remove_list_matches "$scratch/l8.txt")"

assert_eq "matches: exact entry is not a substring match" "" \
    "$(printf 'libcups2\ncups-common\n' | remove_list_matches "$scratch/l4.txt")"

assert_eq "matches: snap: entries never match" "" \
    "$(printf 'gnome-shell\nfirefox\n' | remove_list_matches "$scratch/l5.txt")"

printf 'gnome-*\n' >"$scratch/m2.txt"
assert_eq "matches: agrees with remove_list_conflicts" \
    "$(remove_list_conflicts "$scratch/m2.txt" "$pkgs")" \
    "$(remove_list_matches "$scratch/m2.txt" <"$pkgs")"

printf 'gnome-shell' | remove_list_matches "$scratch/m2.txt" >/dev/null
assert_eq "matches: rc 0 (no trailing newline input)" "0" "$?"
printf 'zzz\n' | remove_list_matches "$scratch/m2.txt" >/dev/null
assert_eq "matches: rc 0 when none" "0" "$?"

# --- stubs on PATH for installed_packages / apt_depends_names ---------
bin="$scratch/bin"
mkdir "$bin"
cat >"$bin/dpkg-query" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >"${STUB_ARGS_FILE:-/dev/null}"
cat <<'OUT'
ii  gnome-shell
ii  libc6
rc  oldpkg
un  ghost
hi  held
iU  unpacked-only
ii  zzz-last
OUT
STUB
cat >"$bin/apt-cache" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >"${STUB_ARGS_FILE:-/dev/null}"
cat <<'OUT'
ubuntu-desktop-minimal
  Depends: gnome-shell
  Depends: gdm3
 |Depends: alt-one
  Depends: alt-two
  Depends: <virtual-pkg>
 |Depends: <virtual-alt>
  PreDepends: pre-dep
  Recommends: rec-pkg
 |Recommends: rec-alt
  Suggests: sugg-pkg
  Conflicts: bad-pkg
  Depends: gdm3
  Depends: a-first
OUT
STUB
chmod +x "$bin/dpkg-query" "$bin/apt-cache"
export STUB_ARGS_FILE="$scratch/stub-args"

# --- installed_packages -----------------------------------------------
installed=$(PATH="$bin:$PATH" installed_packages)
assert_eq "installed_packages: only ii status, names only" \
    $'gnome-shell\nlibc6\nzzz-last' "$installed"
assert_contains "installed_packages: queries dpkg-query -W" \
    "$(<"$STUB_ARGS_FILE")" "-W"

printf 'gnome-*\nlibc6\n' >"$scratch/m3.txt"
assert_eq "installed_packages | remove_list_matches pipeline" \
    $'gnome-shell\nlibc6' \
    "$(PATH="$bin:$PATH" installed_packages | remove_list_matches "$scratch/m3.txt")"

# --- apt_depends_names ------------------------------------------------
run_cmd env PATH="$bin:$PATH" bash -c \
    'source "$1"; shift; apt_depends_names "$@"' _ \
    "$ROOT_DIR/scripts/guest/removelist.sh" Depends ubuntu-desktop-minimal
assert_eq "apt_depends_names: Depends incl. alternatives, no virtual, sorted" \
    $'a-first\nalt-one\nalt-two\ngdm3\ngnome-shell' "$OUT"
assert_eq "apt_depends_names: rc 0" "0" "$RC"
assert_eq "apt_depends_names: passes args through to apt-cache depends" \
    "depends ubuntu-desktop-minimal" "$(<"$STUB_ARGS_FILE")"

run_cmd env PATH="$bin:$PATH" bash -c \
    'source "$1"; shift; apt_depends_names "$@"' _ \
    "$ROOT_DIR/scripts/guest/removelist.sh" 'Depends|PreDepends' \
    --installed ubuntu-desktop-minimal
assert_eq "apt_depends_names: kinds ERE with alternation" \
    $'a-first\nalt-one\nalt-two\ngdm3\ngnome-shell\npre-dep' "$OUT"
assert_eq "apt_depends_names: extra args forwarded" \
    "depends --installed ubuntu-desktop-minimal" "$(<"$STUB_ARGS_FILE")"

run_cmd env PATH="$bin:$PATH" bash -c \
    'source "$1"; shift; apt_depends_names "$@"' _ \
    "$ROOT_DIR/scripts/guest/removelist.sh" 'Recommends' pkg
assert_eq "apt_depends_names: Recommends alternatives included" \
    $'rec-alt\nrec-pkg' "$OUT"

run_cmd env PATH="$bin:$PATH" bash -c \
    'source "$1"; shift; apt_depends_names "$@"' _ \
    "$ROOT_DIR/scripts/guest/removelist.sh" 'Conflicts' pkg
assert_eq "apt_depends_names: other kinds excluded" "bad-pkg" "$OUT"

finish
