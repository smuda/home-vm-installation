#!/usr/bin/env bash
# Runs as root inside Packer's shutdown_command, as the last step of
# the build. Fails closed: any step that fails, or any leftover found
# by the end-state checks, makes it exit non-zero, so `&& shutdown`
# does not run and the build times out instead of producing an image
# with sshd, the build sudoers entry or an admin password hash left in
# it. Items that are already gone count as success.
export DEBIAN_FRONTEND=noninteractive

# Usage: surf-finalize <admin-user> [--test-ssh]. The name is not
# secret, so it comes on argv (Packer's shutdown_command). --test-ssh
# (test builds) keeps sshd and the authorized keys; everything else
# still goes.
admin_user=${1:-}
test_ssh=false
case $# in
  1) ;;
  2) [[ $2 == --test-ssh ]] && test_ssh=true ;;
esac
if [[ ! $admin_user =~ ^[a-z][a-z0-9-]{0,30}$ ]] ||
  [[ $# -lt 1 || $# -gt 2 ]] || [[ $# -eq 2 && $test_ssh != true ]]; then
  echo "finalize: FAIL: usage: surf-finalize <admin-user> [--test-ssh]" >&2
  exit 2
fi

failed=0
# Also to the console and the kernel log, so the failure shows in the
# Fusion window without PACKER_LOG.
fail() {
  local msg="finalize: FAIL: $*"
  echo "$msg" >&2
  msg=${msg//$'\n'/ }
  { echo "$msg" >/dev/console; } 2>/dev/null || true
  { echo "<3>$msg" >/dev/kmsg; } 2>/dev/null || true
  failed=1
}
# step <command>...: run it, record a failure, carry on.
step() {
  "$@" || fail "command failed: $*"
}

# key_files: every authorized_keys* sshd could read, for every account
# in passwd (homes outside /home included), symlinks too. Fails if
# passwd cannot be read, so an empty list never means "all clean".
key_files() {
  local entries home f
  entries=$(getent passwd) || return 1
  while IFS=: read -r _ _ _ _ _ home _; do
    [[ -n $home && -d $home/.ssh ]] || continue
    for f in "$home"/.ssh/authorized_keys*; do
      if [[ -e $f || -L $f ]]; then
        printf '%s\n' "$f"
      fi
    done
  done <<<"$entries"
}

# remove_key_files: unlink every authorized_keys* of every account in
# passwd. rm never writes through a symlink, unlike truncate, and acts
# on the glob result directly, so no path is re-read from a list.
# shellcheck disable=SC2329  # called indirectly via step
remove_key_files() {
  local entries home f
  entries=$(getent passwd) || return 1
  while IFS=: read -r _ _ _ _ _ home _; do
    [[ -n $home && -d $home/.ssh ]] || continue
    for f in "$home"/.ssh/authorized_keys*; do
      if [[ -e $f || -L $f ]]; then
        rm -f -- "$f" || return 1
      fi
    done
  done <<<"$entries"
}

apt_timers=(apt-daily.timer apt-daily-upgrade.timer)
apt_units=("${apt_timers[@]}" apt-daily.service apt-daily-upgrade.service)

step rm -f /etc/sudoers.d/90-surf-build
# Remove every key file (the build key, and any key cloud-init gave
# root). Test builds keep them for logging in.
if [[ $test_ssh != true ]]; then
  step remove_key_files
fi

# Keep the apt timers from taking the dpkg lock during the purge. They
# are unmasked and enabled again below so unattended-upgrades stays at
# the Ubuntu defaults.
step systemctl mask --now "${apt_units[@]}"
# Purging stops sshd but leaves the running Packer session alone
# (Ubuntu's ssh.service uses KillMode=process).
apt=(apt-get -o DPkg::Lock::Timeout=300 -y)
if [[ $test_ssh != true ]]; then
  step "${apt[@]}" purge openssh-server
fi
step "${apt[@]}" autoremove --purge
step systemctl unmask "${apt_units[@]}"
step systemctl enable "${apt_timers[@]}"

# Copies of the installer's user-data (and with it the admin hash).
step rm -rf /var/log/installer
step rm -f /etc/cloud/cloud.cfg.d/99-installer.cfg
step rm -rf /var/lib/cloud/instances/*/user-data.txt* /var/lib/cloud/instances/*/cloud-config.txt \
  /var/lib/cloud/instances/*/user-data* /var/lib/cloud/seed
if command -v cloud-init >/dev/null 2>&1; then
  step cloud-init clean --logs
fi

# Packer's uploaded scripts and env-var files (/tmp/varfile_<n>.sh; the
# provision one held SURF_PASSWORD_HASH).
step rm -rf /tmp/surf /tmp/packer-* /tmp/script_*.sh /tmp/varfile_*.sh

# Other subiquity/curtin copies: find them by the password hashes' salts
# rather than by name, since their names change between installer
# releases. The salts come from the maintenance account and surf
# shadow entries.
salts=()
for user in "$admin_user" surf; do
  shadow_entry=$(getent shadow "$user") || shadow_entry=
  if [[ $shadow_entry =~ ^$user:\$6\$([^\$:]+)\$[^:]+: ]]; then
    salts+=("${BASH_REMATCH[1]}")
  else
    fail "cannot derive the $user hash salt from /etc/shadow"
  fi
done
# find_leftovers: sets $leftovers to the files holding a salt, other
# than the shadow database itself. grep exit 1 is "no match"; anything
# above is a search failure and fails the build.
leftovers=
find_leftovers() {
  local dirs=() d out rc=0
  leftovers=
  ((${#salts[@]})) || return 0
  for d in /etc /var/log /var/lib/cloud /tmp; do
    [[ -d $d ]] && dirs+=("$d")
  done
  out=$(grep -rlFa -f <(printf '%s\n' "${salts[@]}") "${dirs[@]}" 2>&1) || rc=$?
  if ((rc > 1)); then
    fail "leftover search failed (grep exit $rc): $out"
    return 0
  fi
  if [[ -n $out ]]; then
    leftovers=$(printf '%s\n' "$out" | grep -vxF -e /etc/shadow -e /etc/shadow- || true)
  fi
}

# End state. Anything still wrong here fails the build.
if [[ -e /etc/sudoers.d/90-surf-build ]]; then
  fail "/etc/sudoers.d/90-surf-build still exists"
fi
if [[ $test_ssh == true ]]; then
  # Test build: sshd stays, but only for keys.
  if sshd_cfg=$(sshd -T 2>&1); then
    grep -qx 'passwordauthentication no' <<<"$sshd_cfg" ||
      fail "sshd allows password authentication"
    grep -qx 'permitrootlogin no' <<<"$sshd_cfg" ||
      fail "sshd allows root login"
  else
    fail "sshd -T failed: $sshd_cfg"
  fi
else
  if dpkg-query -W -f='${db:Status-Abbrev}' openssh-server 2>/dev/null | grep -q '^ii'; then
    fail "openssh-server is still installed"
  fi
  # No key file may be left with content, or as a symlink: a later
  # reinstall of openssh-server must not bring a build key back.
  if keyfiles=$(key_files); then
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      if [[ -L $f ]]; then
        fail "$f is a symlink"
      elif [[ -s $f ]]; then
        fail "$f is not empty"
      fi
    done <<<"$keyfiles"
  else
    fail "cannot read the accounts from passwd"
  fi
  # Test-build leftover, should the switches ever disagree.
  if [[ -e /etc/ssh/sshd_config.d/10-surf-test.conf ]]; then
    fail "the test-build sshd drop-in exists"
  fi
  if listeners=$(ss -H -ltn 'sport = :22' 2>&1); then
    [[ -z $listeners ]] || fail "something is listening on tcp/22: $listeners"
  else
    fail "cannot list listening sockets: $listeners"
  fi
fi
find_leftovers
[[ -z $leftovers ]] || fail "password hash salt found in: $leftovers"

exit "$failed"
