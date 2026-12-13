#!/usr/bin/env bash
# Runs as root in the guest. Env: BLOCK_LAN LOCALE TIMEZONE
# KEYBOARD_LAYOUT KEYBOARD_VARIANT KEYBOARD_OPTIONS TEST_SSH
# SURF_HOSTNAME SURF_ADMIN_USER SURF_PASSWORD_HASH.
set -euo pipefail

SRC=/tmp/surf
export DEBIAN_FRONTEND=noninteractive
# shellcheck source=scripts/guest/removelist.sh
source "$SRC/guest/removelist.sh"

mkdir -p "$SRC/reports"

# Packer validates these too; checked again here because they reach
# root shell code (/etc/default/keyboard is sourced at boot). The C
# locale makes [a-z] mean ASCII only, as in Packer's RE2. The hostname
# may carry the -test suffix, hence 63 characters here.
inputs_valid() {
  local LC_ALL=C
  [[ $KEYBOARD_LAYOUT =~ ^[a-z]{2,3}$ ]] &&
    [[ $KEYBOARD_VARIANT =~ ^[a-z0-9_-]*$ ]] &&
    [[ $KEYBOARD_OPTIONS =~ ^([a-z0-9_]+:[a-z0-9_]+(,[a-z0-9_]+:[a-z0-9_]+)*)?$ ]] &&
    [[ $SURF_HOSTNAME =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] &&
    [[ $LOCALE =~ ^[A-Za-z_]+\.UTF-8$ ]] &&
    [[ $TIMEZONE =~ ^[A-Za-z_]+(/[A-Za-z0-9_+-]+)*$ ]]
}
if ! inputs_valid; then
  echo "error: invalid keyboard, hostname, locale or timezone value" >&2
  exit 1
fi

echo "== packages"
apt-get update
# Also protected from the removal step below.
build_packages=(ubuntu-desktop-minimal open-vm-tools-desktop nftables
  unattended-upgrades libnotify-bin)
apt-get install -y "${build_packages[@]}"
snap wait system seed.loaded
snap list chromium >/dev/null 2>&1 || snap install chromium

echo "== locale, timezone, keyboard, hostname"
locale-gen "$LOCALE"
update-locale LANG="$LOCALE"
timedatectl set-timezone "$TIMEZONE"
cat >/etc/default/keyboard <<KB
XKBMODEL="pc105"
XKBLAYOUT="$KEYBOARD_LAYOUT"
XKBVARIANT="$KEYBOARD_VARIANT"
XKBOPTIONS="$KEYBOARD_OPTIONS"
BACKSPACE="guess"
KB
hostnamectl set-hostname "$SURF_HOSTNAME"
# The name stays data: it never becomes part of a sed program.
# grep exit 1 (no other lines) is fine; 2 (unreadable) stops the
# build instead of writing a hosts file without localhost.
hosts_rc=0
grep -v '^127\.0\.1\.1[[:space:]]' /etc/hosts >"$SRC/hosts.new" || hosts_rc=$?
if ((hosts_rc > 1)); then
  echo "error: cannot read /etc/hosts" >&2
  exit 1
fi
printf '127.0.1.1 %s\n' "$SURF_HOSTNAME" >>"$SRC/hosts.new"
cat "$SRC/hosts.new" >/etc/hosts

# The server installer leaves systemd-networkd in charge; the desktop
# expects NetworkManager. Only written, not applied: netplan apply
# would cut the Packer SSH session. It takes effect on the next boot.
cat >/etc/netplan/01-network-manager-all.yaml <<'NP'
network:
  version: 2
  renderer: NetworkManager
NP
chmod 0600 /etc/netplan/01-network-manager-all.yaml

echo "== surf user"
if ! id surf >/dev/null 2>&1; then
  useradd -m -s /bin/bash surf
fi
# printf is a builtin and chpasswd reads stdin: the hash never
# reaches argv.
printf 'surf:%s\n' "$SURF_PASSWORD_HASH" | chpasswd -e

# gnome-initial-setup is purged below; the marker keeps its welcome
# wizard (Ubuntu Pro, location, data sharing) away should it return.
install -d -o surf -g surf -m 0700 /home/surf/.config
printf 'yes' >/home/surf/.config/gnome-initial-setup-done
chown surf:surf /home/surf/.config/gnome-initial-setup-done

echo "== GDM autologin"
cat >/etc/gdm3/custom.conf <<'GDM'
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=surf
GDM

echo "== chromium"
install -d -m 0755 /etc/chromium-browser/policies/managed
install -m 0644 -o root -g root "$SRC/files/chromium/surf-policies.json" \
  /etc/chromium-browser/policies/managed/surf.json
# The snap reads extra flags from ~/.chromium-browser.init, which its
# launcher can only open through the chromium-config personal-files
# interface; without the connection AppArmor denies the read.
# https://bugs.launchpad.net/ubuntu/+source/chromium-browser/+bug/1837746
# https://forum.snapcraft.io/t/how-to-add-chromium-flags-to-snap-chromium/35715
install -o surf -g surf -m 0644 "$SRC/files/chromium/chromium-browser.init" \
  /home/surf/.chromium-browser.init
snap connect chromium:chromium-config

echo "== dconf and default browser"
install -d -m 0755 /etc/dconf/profile /etc/dconf/db/local.d
install -m 0644 "$SRC/files/dconf/profile/user" /etc/dconf/profile/user
install -m 0644 "$SRC/files/dconf/local.d/00-surf" /etc/dconf/db/local.d/00-surf
kb_source=$KEYBOARD_LAYOUT${KEYBOARD_VARIANT:++$KEYBOARD_VARIANT}
# GVariant list of the comma-separated options; an empty list needs
# the type annotation.
kb_options='@as []'
if [[ -n $KEYBOARD_OPTIONS ]]; then
  IFS=, read -r -a kb_option_list <<<"$KEYBOARD_OPTIONS"
  kb_options=
  for opt in "${kb_option_list[@]}"; do
    kb_options+="${kb_options:+, }'$opt'"
  done
  kb_options="[$kb_options]"
fi
cat >/etc/dconf/db/local.d/01-keyboard <<DC
[org/gnome/desktop/input-sources]
sources=[('xkb', '$kb_source')]
xkb-options=$kb_options
DC
dconf update
install -m 0644 "$SRC/files/xdg/mimeapps.list" /etc/xdg/mimeapps.list

echo "== sound"
install -d -m 0755 /etc/pipewire/pipewire.conf.d \
  /etc/pipewire/pipewire-pulse.conf.d /etc/wireplumber/wireplumber.conf.d
install -m 0644 "$SRC/files/pipewire/10-surf-vm.conf" \
  /etc/pipewire/pipewire.conf.d/10-surf-vm.conf
install -m 0644 "$SRC/files/pipewire/10-surf-vm-pulse.conf" \
  /etc/pipewire/pipewire-pulse.conf.d/10-surf-vm.conf
install -m 0644 "$SRC/files/wireplumber/50-surf-vm-alsa.conf" \
  /etc/wireplumber/wireplumber.conf.d/50-surf-vm-alsa.conf

echo "== Ubuntu Pro"
# No Pro advertising in apt output.
if command -v pro >/dev/null 2>&1; then
  pro config set apt_news=false
fi

echo "== nftables"
install -d -m 0755 /etc/nftables.d /etc/surf
# The inbound table has a placeholder line for the test-build SSH
# rule: replaced by an accept for the Mac's address on test builds,
# removed otherwise.
if [[ $TEST_SSH == true ]]; then
  # The Mac is the peer of Packer's own SSH session.
  mac_ip=$(ss -Htn state established '( sport = :22 )' |
    awk '{ sub(/:[0-9]+$/, "", $4); print $4 }' | sort -u)
  if [[ ! $mac_ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "error: cannot tell the Mac's address from the SSH session: $mac_ip" >&2
    exit 1
  fi
  sed "s|^\( *\)# @TEST_SSH_RULE@\$|\1ip saddr $mac_ip tcp dport 22 accept|" \
    "$SRC/files/nftables/inbound.nft" >"$SRC/inbound.nft.rendered"
else
  sed '/# @TEST_SSH_RULE@$/d' "$SRC/files/nftables/inbound.nft" \
    >"$SRC/inbound.nft.rendered"
fi
install -m 0644 "$SRC/inbound.nft.rendered" /etc/nftables.d/surf-inbound.nft
# Numeric uid, so loading the block never depends on a user lookup.
resolve_uid=$(id -u systemd-resolve)
if [[ ! $resolve_uid =~ ^[0-9]+$ ]]; then
  echo "error: cannot resolve the uid of systemd-resolve" >&2
  exit 1
fi
sed "s/@SYSTEMD_RESOLVE_UID@/$resolve_uid/g" "$SRC/files/nftables/lan-block.nft" >"$SRC/lan-block.nft.rendered"
install -m 0644 "$SRC/lan-block.nft.rendered" /etc/surf/lan-block.nft
install -m 0644 "$SRC/files/nftables/lan-failsafe.nft" /etc/surf/lan-failsafe.nft
grep -qF 'nftables.d' /etc/nftables.conf ||
  echo 'include "/etc/nftables.d/*.nft"' >>/etc/nftables.conf
install -m 0644 "$SRC/files/systemd/surf-lan-block.service" \
  /etc/systemd/system/surf-lan-block.service
install -m 0644 "$SRC/files/systemd/surf-lan-failsafe.service" \
  /etc/systemd/system/surf-lan-failsafe.service
install -d -m 0755 /etc/systemd/system/nftables.service.d
install -m 0644 "$SRC/files/systemd/nftables-failsafe.conf" \
  /etc/systemd/system/nftables.service.d/surf-failsafe.conf
# Notice for the surf session: global, so it covers every user's
# session.
install -d -m 0755 /etc/systemd/user
install -m 0644 "$SRC/files/systemd/user/surf-lan-failsafe-notice.path" \
  /etc/systemd/user/surf-lan-failsafe-notice.path
install -m 0644 "$SRC/files/systemd/user/surf-lan-failsafe-notice.service" \
  /etc/systemd/user/surf-lan-failsafe-notice.service
systemctl --global enable surf-lan-failsafe-notice.path
systemctl daemon-reload
systemctl enable nftables.service
# Established sessions (Packer's SSH) survive; new inbound ones do not.
systemctl restart nftables.service
if [[ $BLOCK_LAN == true ]]; then
  systemctl enable --now surf-lan-block.service
else
  systemctl disable surf-lan-block.service
fi

if [[ $TEST_SSH == true ]]; then
  echo "== test-build SSH"
  # Key only, for surf and the admin account; finalize --test-ssh keeps
  # sshd and these keys. The inbound rule above limits it to the Mac.
  install -d -m 0755 /etc/ssh/sshd_config.d
  cat >/etc/ssh/sshd_config.d/10-surf-test.conf <<SSHD
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AuthenticationMethods publickey
AllowUsers surf $SURF_ADMIN_USER
SSHD
  install -d -o surf -g surf -m 0700 /home/surf/.ssh
  install -o surf -g surf -m 0600 "/home/$SURF_ADMIN_USER/.ssh/authorized_keys" \
    /home/surf/.ssh/authorized_keys
  systemctl try-reload-or-restart ssh.service
fi

echo "== trim"
list=$SRC/remove-packages.txt
# Hard Depends and alternatives (|Depends) of the metapackage.
apt_depends_names Depends ubuntu-desktop-minimal >"$SRC/reports/desktop-minimal-depends.txt"
conflicts=$(remove_list_conflicts "$list" "$SRC/reports/desktop-minimal-depends.txt")
if [[ -n $conflicts ]]; then
  echo "WARNING: remove-packages.txt would remove hard Depends of" >&2
  echo "ubuntu-desktop-minimal, which risks a broken desktop:" >&2
  echo "$conflicts" >&2
  exit 1
fi

installed_file=$(mktemp)
doomed_file=$(mktemp)
wanted_file=$(mktemp)
installed_packages >"$installed_file"
remove_list_matches "$list" <"$installed_file" >"$doomed_file"

# Pin everything the metapackage wants as manual so removing one
# package cannot cascade through autoremove. Names that are not
# installed (virtual or alternative packages) are skipped.
apt_depends_names 'Depends|Recommends' --installed ubuntu-desktop-minimal >"$wanted_file"
{ grep -Fxf "$installed_file" "$wanted_file" || true; } |
  { grep -vFxf "$doomed_file" || true; } |
  xargs -r apt-mark manual >/dev/null

# Dry run first: apt also removes whatever depends on a removed
# package, including through alternatives the check above cannot see
# (26.04.1: libspa-0.2-bluetooth took gnome-settings-daemon and with it
# the whole desktop). The dry run is the exact command run below,
# autoremove included. Stop before anything is removed.
mapfile -t doomed <"$doomed_file"
if ((${#doomed[@]})); then
  trim_cmd=(purge --autoremove "${doomed[@]}")
else
  trim_cmd=(autoremove --purge)
fi
sim_file=$(mktemp)
LC_ALL=C apt-get -s "${trim_cmd[@]}" >"$sim_file"
apt_sim_removed <"$sim_file" >"$SRC/reports/removal-dry-run.txt"
# Protected: what the build installs, what the metapackage wants, and
# every other package apt marks as installed on purpose (installer
# metapackages such as linux-generic or ubuntu-minimal, whose removal
# would take everything under them along through autoremove).
protected_file=$(mktemp)
{
  printf '%s\n' "${build_packages[@]}" snapd
  cat "$wanted_file"
  apt-mark showmanual
} >"$protected_file"
casualties=$(removal_casualties "$SRC/reports/removal-dry-run.txt" \
  "$protected_file" "$doomed_file")
installs=$(apt_sim_installed <"$sim_file")
unlisted=$(removal_unlisted "$SRC/reports/removal-dry-run.txt" "$doomed_file")
parsed=true
apt_sim_consistent <"$sim_file" || parsed=false
if [[ -n $casualties || -n $installs || -n $unlisted || $parsed != true ]]; then
  echo "WARNING: the removal dry run is unsafe; nothing was removed." >&2
  if [[ -n $casualties ]]; then
    echo "It would remove packages installed on purpose (by the build" >&2
    echo "or the installer), or that ubuntu-desktop-minimal depends on" >&2
    echo "or recommends:" >&2
    echo "$casualties" >&2
  fi
  if [[ -n $installs ]]; then
    echo "It would install packages (unreviewed in the image):" >&2
    echo "$installs" >&2
  fi
  if [[ -n $unlisted ]]; then
    echo "It would not remove these listed packages (apt output not" >&2
    echo "understood, or apt refused):" >&2
    echo "$unlisted" >&2
  fi
  if [[ $parsed != true ]]; then
    echo "Its summary line is missing or does not match the removals" >&2
    echo "parsed from it (apt output format changed?)." >&2
  fi
  echo "The dry run:" >&2
  cat "$sim_file" >&2
  exit 1
fi

while IFS= read -r entry; do
  if [[ $entry == snap:* ]]; then
    name=${entry#snap:}
    if snap list "$name" >/dev/null 2>&1; then
      snap remove --purge "$name"
    fi
  fi
done < <(parse_remove_list "$list")
apt-get -y "${trim_cmd[@]}"

echo "== unattended upgrades"
install -m 0644 "$SRC/files/apt/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades

echo "== cloud-init"
touch /etc/cloud/cloud-init.disabled

echo "== reports"
apt-mark showmanual >"$SRC/reports/apt-manual.txt"
snap list >"$SRC/reports/snap-list.txt"
chmod -R a+rX "$SRC/reports"

install -m 0700 -o root -g root "$SRC/guest/finalize.sh" /usr/local/sbin/surf-finalize
