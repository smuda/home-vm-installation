#!/usr/bin/env bash
# Runs as root in the guest after provision.sh. One PASS/FAIL line per
# check; exits 1 if any FAIL. Env: BLOCK_LAN LOCALE TIMEZONE
# KEYBOARD_LAYOUT KEYBOARD_VARIANT KEYBOARD_OPTIONS TEST_SSH
# SURF_HOSTNAME SURF_ADMIN_USER.
set -u

SRC=/tmp/surf
# shellcheck source=scripts/guest/removelist.sh
source "$SRC/guest/removelist.sh"

failed=0
pass() { echo "PASS $1"; }
fail() {
  echo "FAIL $1: $2"
  failed=1
}
# check <name> <detail-on-failure> <command>...
check() {
  local name=$1 detail=$2
  shift 2
  if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name" "$detail"; fi
}

# Helpers below that are only run through `check` carry their own
# `shellcheck disable=SC2329` ("function never invoked"): shellcheck
# cannot see a call made by name as an argument. One per function, not
# one for the file, so a helper that really is unused is still caught.
# shellcheck disable=SC2329  # called indirectly via check
pkg_installed() { dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^ii'; }
# shellcheck disable=SC2329
has_line() { grep -qxF "$1" "$2"; }
# shellcheck disable=SC2329
chromium_config_connected() {
  snap connections chromium |
    awk '$2 == "chromium:chromium-config" && $3 != "-" { ok = 1 } END { exit !ok }'
}
# shellcheck disable=SC2329
failsafe_table_present() { nft list table inet surf_lan_failsafe; }
# shellcheck disable=SC2329
failsafe_marker_present() { test -e /run/surf/lan-failsafe; }
# shellcheck disable=SC2329
failsafe_active() { failsafe_table_present && failsafe_marker_present; }
# shellcheck disable=SC2329
failsafe_gone() { failsafe_absent_table && ! failsafe_marker_present; }
# shellcheck disable=SC2329
failsafe_absent_table() {
  local out
  # Only nft's own "no such table" counts, not any other failure.
  out=$(nft list table inet surf_lan_failsafe 2>&1) && return 1
  [[ $out == *'No such file or directory'* ]]
}
# shellcheck disable=SC2329
failsafe_dropin_loaded() {
  systemctl show -p DropInPaths --value nftables.service |
    grep -q '/etc/systemd/system/nftables.service.d/surf-failsafe.conf'
}
# shellcheck disable=SC2329
failsafe_marker_blocked() { [[ $(cat /run/surf/lan-failsafe 2>/dev/null) == blocked ]]; }
# shellcheck disable=SC2329
failsafe_absent_marker() { ! failsafe_marker_present; }
# wait_for <seconds> <command>...: poll until the command succeeds.
# shellcheck disable=SC2329
wait_for() {
  local i n=$(($1 * 2))
  shift
  for ((i = 0; i < n; i++)); do
    "$@" && return 0
    sleep 0.5
  done
  return 1
}
# shellcheck disable=SC2329
lan_block_on_failure() {
  test "$(systemctl show -p OnFailure --value surf-lan-block.service)" = surf-lan-failsafe.service
}
# shellcheck disable=SC2329
lan_block_uid_rendered() {
  local uid
  uid=$(id -u systemd-resolve) || return 1
  ! grep -q '@SYSTEMD_RESOLVE_UID@' /etc/surf/lan-block.nft &&
    grep -qF "meta skuid $uid udp dport 53 accept" /etc/surf/lan-block.nft
}
kbd_value() { sed -n -E "s/^$1=\"?([^\"]*)\"?\$/\1/p" /etc/default/keyboard; }
# surf_dconf <key>: the value surf's session gets from the compiled
# system database (surf has no user database yet).
surf_dconf() { runuser -u surf -- env HOME=/home/surf dconf read "$1"; }
# shellcheck disable=SC2329
notify_send_ids() {
  local help
  help=$(notify-send --help 2>&1) &&
    [[ $help == *--print-id* && $help == *--replace-id* ]]
}
# shellcheck disable=SC2329
pro_apt_news_off() {
  command -v pro >/dev/null 2>&1 || return 0
  pro config show apt_news 2>/dev/null | grep -qiw false
}
# shellcheck disable=SC2329
hosts_file_ok() {
  grep -qE '^127\.0\.0\.1[[:space:]]+localhost([[:space:]]|$)' /etc/hosts &&
    [[ $(grep -c '^127\.0\.1\.1[[:space:]]' /etc/hosts) -eq 1 ]] &&
    grep -qxF "127.0.1.1 $SURF_HOSTNAME" /etc/hosts
}
# shellcheck disable=SC2329
inbound_rules() { nft list table inet surf_inbound; }
# shellcheck disable=SC2329
inbound_placeholder_gone() {
  # grep: 1 is "no match"; 2 (file missing, unreadable) must not pass.
  grep -q @TEST_SSH_RULE@ /etc/nftables.d/surf-inbound.nft
  [[ $? -eq 1 ]]
}
# shellcheck disable=SC2329
inbound_lacks_ssh() {
  local rules
  rules=$(inbound_rules) || return 1
  ! grep -q 'dport 22' <<<"$rules"
}
# shellcheck disable=SC2329
inbound_ssh_only_from_one_host() {
  local rules
  rules=$(inbound_rules | grep 'tcp dport 22') || return 1
  [[ $(wc -l <<<"$rules") -eq 1 ]] &&
    [[ $rules =~ ip\ saddr\ [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\ tcp\ dport\ 22\ accept ]]
}
# shellcheck disable=SC2329
sshd_key_only() {
  local cfg
  cfg=$(sshd -T 2>/dev/null) || return 1
  grep -qx 'passwordauthentication no' <<<"$cfg" &&
    grep -qx 'kbdinteractiveauthentication no' <<<"$cfg" &&
    grep -qx 'permitrootlogin no' <<<"$cfg"
}

check surf-exists "no such user" id surf
check admin-user-exists "no such user: ${SURF_ADMIN_USER:-<unset>}" id "${SURF_ADMIN_USER:-}"
groups_of_surf=$(id -nG surf 2>/dev/null)
if [[ " $groups_of_surf " =~ \ (sudo|admin|adm|lxd|docker|disk|shadow)\  ]]; then
  fail surf-no-privileged-groups "groups: $groups_of_surf"
else
  pass surf-no-privileged-groups
fi
if sudo -l -U surf 2>&1 | grep -q 'not allowed to run sudo'; then
  pass surf-no-sudo
else
  fail surf-no-sudo "sudo -l -U surf grants something"
fi

for p in ubuntu-desktop-minimal gdm3 gnome-shell open-vm-tools-desktop nftables \
  unattended-upgrades; do
  check "installed-$p" "package not installed" pkg_installed "$p"
done
check chromium-snap "snap not installed" snap list chromium

policy=/etc/chromium-browser/policies/managed/surf.json
check policy-present "$policy missing" test -f "$policy"
check policy-valid-json "not valid JSON" python3 -m json.tool "$policy"
check policy-ubol "uBlock Origin Lite id missing" grep -q ddkjiahejlhfcafbddmgiahcphecmpfh "$policy"
check policy-password-manager "PasswordManagerEnabled not false" \
  python3 -c 'import json,sys; sys.exit(json.load(open(sys.argv[1])).get("PasswordManagerEnabled") is not False)' "$policy"
init=/home/surf/.chromium-browser.init
check chromium-init-content "$init lacks CHROMIUM_FLAGS=\"--password-store=basic\"" \
  has_line 'CHROMIUM_FLAGS="--password-store=basic"' "$init"
check chromium-init-owner "$init is not owned by surf" test "$(stat -c %U "$init")" = surf
check chromium-config-connected "chromium:chromium-config not connected" chromium_config_connected

check installed-libnotify-bin "package not installed" pkg_installed libnotify-bin
check failsafe-unit-installed "surf-lan-failsafe.service not installed" \
  systemctl cat surf-lan-failsafe.service
check failsafe-nft-installed "/etc/surf/lan-failsafe.nft missing" test -f /etc/surf/lan-failsafe.nft
check lan-block-on-failure "surf-lan-block.service lacks OnFailure=surf-lan-failsafe.service" \
  lan_block_on_failure
check lan-block-uid-rendered "lan-block.nft has a placeholder or the wrong systemd-resolve uid" \
  lan_block_uid_rendered
check failsafe-nftables-dropin "nftables.service lacks the failsafe drop-in" \
  test -f /etc/systemd/system/nftables.service.d/surf-failsafe.conf
check failsafe-nftables-dropin-loaded "systemd did not load the drop-in (DropInPaths of nftables.service)" \
  failsafe_dropin_loaded
check failsafe-notice-enabled "surf-lan-failsafe-notice.path not enabled globally" \
  systemctl --global is-enabled surf-lan-failsafe-notice.path

check nftables-enabled "nftables.service not enabled" systemctl is-enabled nftables.service
check nft-inbound-loaded "table surf_inbound not loaded" nft list table inet surf_inbound
if [[ ${BLOCK_LAN:-} == true ]]; then
  check lan-block-enabled "not enabled" systemctl is-enabled surf-lan-block.service
  check lan-block-active "not active" systemctl is-active surf-lan-block.service
  check lan-block-table "table surf_lan_block missing" nft list table inet surf_lan_block
else
  if systemctl is-enabled surf-lan-block.service >/dev/null 2>&1; then
    fail lan-block-disabled "enabled although BLOCK_LAN is not true"
  else
    pass lan-block-disabled
  fi
  if nft list table inet surf_lan_block >/dev/null 2>&1; then
    fail lan-block-table-absent "table present although BLOCK_LAN is not true"
  else
    pass lan-block-table-absent
  fi
fi

# The stock nftables.conf flushes the ruleset: after a restart the LAN
# block must be back (iff enabled) without anyone re-running it.
check nftables-restart "systemctl restart nftables failed" systemctl restart nftables.service
check nft-inbound-after-restart "table surf_inbound missing after restart" \
  nft list table inet surf_inbound
if [[ ${BLOCK_LAN:-} == true ]]; then
  # systemctl returns once nftables is up; the PartOf= restart of the
  # block is ordered after it and may still be running.
  check lan-block-active-after-restart "not active after nftables restart" \
    wait_for 15 systemctl is-active --quiet surf-lan-block.service
  check lan-block-table-after-restart "table surf_lan_block missing after nftables restart" \
    wait_for 15 nft list table inet surf_lan_block
  if ! nft list table inet surf_lan_block >/dev/null 2>&1; then
    systemctl status --no-pager surf-lan-block.service nftables.service || true
    journalctl -b --no-pager -n 40 -u surf-lan-block.service -u nftables.service || true
  fi
else
  if nft list table inet surf_lan_block >/dev/null 2>&1; then
    fail lan-block-table-absent-after-restart "table present after nftables restart although BLOCK_LAN is not true"
  else
    pass lan-block-table-absent-after-restart
  fi
fi

check failsafe-table-absent "table surf_lan_failsafe present after a successful build" \
  failsafe_absent_table
check failsafe-marker-absent "/run/surf/lan-failsafe present after a successful build" \
  failsafe_absent_marker

# Prove the fail-closed paths once. A runtime drop-in makes the load
# fail: the failsafe must cut the network, leave its marker, and
# survive a restart, a reload and a stop of nftables (whose stock
# `flush ruleset` would drop it). Then a broken rules file plus a
# reload of nftables must engage it too: a failed reload does not fail
# the unit, so OnFailure= alone is not enough. The trap restores
# everything however this ends, so the VM is never left without a
# network. While the failsafe is on, Packer's SSH session stalls for a
# few seconds; it resumes after.
if [[ ${BLOCK_LAN:-} == true ]]; then
  dropin_dir=/run/systemd/system/surf-lan-block.service.d
  rules=/etc/surf/lan-block.nft
  rules_good=$(<"$rules")
  # shellcheck disable=SC2329
  restore_lan_block() {
    rm -rf "$dropin_dir"
    printf '%s\n' "$rules_good" >"$rules"
    systemctl daemon-reload
    systemctl restart surf-lan-block.service
    systemctl reset-failed surf-lan-block.service surf-lan-failsafe.service 2>/dev/null
    return 0
  }
  trap restore_lan_block EXIT
  mkdir -p "$dropin_dir"
  printf '[Service]\nExecStart=\nExecStart=/usr/sbin/nft -f /nonexistent-surf-assert.nft\n' \
    >"$dropin_dir/zz-assert-broken.conf"
  systemctl daemon-reload
  systemctl restart surf-lan-block.service >/dev/null 2>&1
  check failsafe-engages "no failsafe table and marker after a failed lan-block load" \
    wait_for 15 failsafe_active
  check failsafe-marker-blocked "marker does not say blocked although the failsafe table loaded" \
    wait_for 15 failsafe_marker_blocked
  systemctl restart nftables.service >/dev/null 2>&1
  check failsafe-survives-nftables-restart "failsafe table or marker gone after nftables restart" \
    wait_for 15 failsafe_active
  systemctl reload nftables.service >/dev/null 2>&1
  check failsafe-survives-nftables-reload "failsafe table or marker gone after nftables reload" \
    wait_for 15 failsafe_active
  # A stop of nftables (the stock ExecStop flushes the ruleset) and a
  # start after it must leave the failsafe loaded too.
  systemctl stop nftables.service >/dev/null 2>&1
  check failsafe-survives-nftables-stop "failsafe table or marker gone after nftables stop" \
    wait_for 15 failsafe_active
  systemctl start nftables.service >/dev/null 2>&1
  check failsafe-survives-nftables-start "failsafe table or marker gone after nftables start" \
    wait_for 15 failsafe_active
  restore_lan_block
  check failsafe-lifts "failsafe table or marker still present after a successful lan-block restart" \
    wait_for 15 failsafe_gone
  check lan-block-active-after-recovery "surf-lan-block not active after recovery" \
    systemctl is-active surf-lan-block.service
  check lan-block-table-after-recovery "table surf_lan_block missing after recovery" \
    nft list table inet surf_lan_block
  # A broken rules file with the unit active: the reload that nftables
  # propagates to it must engage the failsafe.
  echo 'broken {{' >"$rules"
  systemctl reload nftables.service >/dev/null 2>&1
  check failsafe-engages-on-reload "no failsafe after a failed lan-block reload" \
    wait_for 15 failsafe_active
  restore_lan_block
  trap - EXIT
  check failsafe-lifts-after-reload "failsafe table or marker still present after recovery" \
    wait_for 15 failsafe_gone
  check lan-block-active-after-reload-recovery "surf-lan-block not active after recovery" \
    systemctl is-active surf-lan-block.service
fi

removed_ok=1
list=$SRC/remove-packages.txt
while IFS= read -r entry; do
  if [[ $entry == snap:* ]] && snap list "${entry#snap:}" >/dev/null 2>&1; then
    fail "removed-$entry" "snap still installed"
    removed_ok=0
  fi
done < <(parse_remove_list "$list")
while IFS= read -r pkg; do
  fail "removed-$pkg" "package still installed"
  removed_ok=0
done < <(installed_packages | remove_list_matches "$list")
((removed_ok)) && pass removal-list

check locale "LANG is not $LOCALE" has_line "LANG=$LOCALE" /etc/default/locale
check timezone "timezone is not $TIMEZONE" \
  test "$(timedatectl show -p Timezone --value 2>/dev/null)" = "$TIMEZONE"
check keyboard-layout "XKBLAYOUT is not $KEYBOARD_LAYOUT" \
  test "$(kbd_value XKBLAYOUT)" = "$KEYBOARD_LAYOUT"
check keyboard-variant "XKBVARIANT is not $KEYBOARD_VARIANT" \
  test "$(kbd_value XKBVARIANT)" = "$KEYBOARD_VARIANT"
check keyboard-options "XKBOPTIONS is not $KEYBOARD_OPTIONS" \
  test "$(kbd_value XKBOPTIONS)" = "$KEYBOARD_OPTIONS"
want_source="('xkb', '$KEYBOARD_LAYOUT${KEYBOARD_VARIANT:++$KEYBOARD_VARIANT}')"
check dconf-input-source "surf's input source is not [$want_source]" \
  test "$(surf_dconf /org/gnome/desktop/input-sources/sources)" = "[$want_source]"
want_options='@as []'
if [[ -n $KEYBOARD_OPTIONS ]]; then
  IFS=, read -r -a kb_option_list <<<"$KEYBOARD_OPTIONS"
  want_options=
  for opt in "${kb_option_list[@]}"; do
    want_options+="${want_options:+, }'$opt'"
  done
  want_options="[$want_options]"
fi
check dconf-xkb-options "surf's xkb-options are not $want_options" \
  test "$(surf_dconf /org/gnome/desktop/input-sources/xkb-options)" = "$want_options"
check dconf-location-off "location services not disabled for surf" \
  test "$(surf_dconf /org/gnome/system/location/enabled)" = false
done_file=/home/surf/.config/gnome-initial-setup-done
check initial-setup-done "$done_file missing or not owned by surf" \
  test "$(stat -c %U "$done_file" 2>/dev/null)" = surf
check pro-apt-news-off "pro apt_news is not false" pro_apt_news_off
check notify-send-ids "notify-send lacks --print-id or --replace-id (failsafe notice)" \
  notify_send_ids
check gdm-autologin "AutomaticLogin is not surf" has_line "AutomaticLogin=surf" /etc/gdm3/custom.conf
check unattended-upgrades "not enabled in 20auto-upgrades" \
  has_line 'APT::Periodic::Unattended-Upgrade "1";' /etc/apt/apt.conf.d/20auto-upgrades
check hostname "hostname is not $SURF_HOSTNAME" test "$(hostname)" = "$SURF_HOSTNAME"
check hosts-file "/etc/hosts lacks localhost or has not exactly one 127.0.1.1 $SURF_HOSTNAME" \
  hosts_file_ok

# Sound: the VM tuning files are in place, and PipeWire, its
# PulseAudio server and WirePlumber start with them and stay up. A
# config they cannot parse makes them exit, so a restart count above
# zero is a failure too. Checked in a temporary user manager for surf:
# no session runs during the build.
for f in /etc/pipewire/pipewire.conf.d/10-surf-vm.conf \
  /etc/pipewire/pipewire-pulse.conf.d/10-surf-vm.conf \
  /etc/wireplumber/wireplumber.conf.d/50-surf-vm-alsa.conf; do
  check "sound-config-${f##*/}" "$f missing" test -f "$f"
done
pw_units=(pipewire.service pipewire-pulse.service wireplumber.service)
user_ctl() { systemctl --user -M surf@ "$@"; }
# shellcheck disable=SC2329
sound_units_stable() {
  local u
  for u in "${pw_units[@]}"; do
    [[ $(user_ctl show -p ActiveState --value "$u") == active ]] || return 1
    [[ $(user_ctl show -p NRestarts --value "$u") == 0 ]] || return 1
  done
}
surf_manager="user@$(id -u surf).service"
# Positive checks: a systemctl or pgrep error must not count as "down".
# shellcheck disable=SC2329
surf_manager_down() {
  [[ $(systemctl show -p ActiveState --value "$surf_manager") =~ ^(inactive|failed)$ ]]
}
# shellcheck disable=SC2329
no_surf_processes() {
  # Real and effective uid, so a setuid child of surf counts too. ps
  # exits 1 when nothing matches; above that is an error.
  local out rc=0
  out=$(ps -o pid= -u surf -U surf) || rc=$?
  [[ $rc -le 1 && -z $out ]]
}
if systemctl start "$surf_manager"; then
  user_ctl start "${pw_units[@]}" >/dev/null 2>&1
  # Long enough for a unit that fails on its config to have restarted.
  sleep 5
  check sound-services-stable "pipewire, pipewire-pulse or wireplumber not active or restarted" \
    sound_units_stable
  if ! sound_units_stable; then
    user_ctl status --no-pager "${pw_units[@]}" || true
  fi
  # Fail if surf's manager keeps running: nothing from the build may
  # look like a session in the image.
  check sound-user-manager-stopped "$surf_manager did not stop" \
    systemctl stop "$surf_manager"
  check sound-user-manager-inactive "$surf_manager not inactive or failed" \
    surf_manager_down
  check sound-no-surf-processes "processes of surf still running" \
    wait_for 10 no_surf_processes
else
  fail sound-services-stable "cannot start $surf_manager"
fi

# Test builds open SSH to the Mac; production builds must not.
if [[ ${TEST_SSH:-} == true ]]; then
  check test-ssh-inbound-one-host "surf_inbound lacks exactly one tcp/22 accept for one IPv4 address" \
    inbound_ssh_only_from_one_host
  check test-ssh-key-only "sshd allows passwords, keyboard-interactive or root" sshd_key_only
  check test-ssh-surf-key "surf has no authorized_keys" test -s /home/surf/.ssh/authorized_keys
  check test-ssh-hostname "hostname does not end in -test" \
    bash -c '[[ $(hostname) == *-test ]]'
else
  check no-ssh-inbound "surf_inbound has a tcp/22 rule, or cannot be listed" \
    inbound_lacks_ssh
  check no-test-ssh-placeholder "@TEST_SSH_RULE@ left in surf-inbound.nft, or file unreadable" \
    inbound_placeholder_gone
  check no-test-sshd-config "test sshd drop-in present" \
    test ! -e /etc/ssh/sshd_config.d/10-surf-test.conf
  check hostname-not-test "production hostname ends in -test" \
    bash -c '[[ $(hostname) != *-test ]]'
fi

exit "$failed"
