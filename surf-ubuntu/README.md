# surf-ubuntu

A persistent Ubuntu LTS desktop VM for casual web surfing, built with
Packer on VMware Fusion (Apple Silicon). See `docs/design.md` for the
decisions behind it.

## Prerequisites

- VMware Fusion in `/Applications` (`vmrun` is found under
  `Contents/Public`).
- Packer 1.16 or newer, `openssl`, `ssh-keygen`.
- Optional: the 1Password CLI (`op`).

## Build

```sh
./build.sh
```

Without `SURF_ADMIN_PASSWORD` and `SURF_USER_PASSWORD` in the
environment, the script prompts for each password twice. Passwords are
hashed locally; only hashes reach Packer. The maintenance account is
named `surfadmin`; set the `admin_username` build variable
(`PKR_VAR_admin_username`) to change it. It cannot be `admin` or `root`
(the installer reserves them) or `surf`.

With 1Password, create `op.env` (gitignored):

```
SURF_ADMIN_PASSWORD=op://<vault>/<item>/password
SURF_USER_PASSWORD=op://<vault>/<item>/password
```

and run:

```sh
op run --env-file=op.env -- ./build.sh
```

The VM lands in `~/Virtual Machines.localized/surf-<version>.vmwarevm`
(override the parent with `SURF_OUTPUT_ROOT`). An existing VM is never
overwritten: the build refuses before doing anything slow. The build
ends with the snapshot `clean-<version>-<YYYY-MM-DD>`, and package
lists are written to `build-reports/<version>-<date>/`.

If you run Packer by hand with `-on-error=abort` or `-on-error=ask`,
a failed build leaves a half-finalized VM (it may still have sshd, the
build sudoers entry and the `surfadmin` hash) in the output directory.
`build.sh` then refuses to overwrite it: inspect it if you need to,
then delete it yourself before building again.

Build variables (CPU, memory, devices, `block_lan`, ...) are in
`variables.pkr.hcl`; pass overrides through `packer build -var` or
`PKR_VAR_<name>` environment variables.

### Test builds

For debugging a build, `SURF_TEST_SSH=1 ./build.sh` keeps sshd in the
VM so you can log in from the Mac:

- Only the build key works (no passwords, no root), for `surf` and
  `surfadmin`. The key is saved as `test-ssh-key` inside the VM
  bundle, so deleting the VM deletes the key.
- The inbound firewall accepts port 22 only from the Mac's address
  on Fusion's NAT network. That address could be forged by another
  VM on the same NAT network, or by any LAN device in bridged mode,
  so keep test builds on NAT; the key is still required.
- The VM is `surf-<version>-test.vmwarevm` with hostname `surf-test`,
  its reports go to `build-reports/<version>-<date>-test/`, and it
  gets no `clean-*` snapshot. Never use a test build for surfing:
  delete it and build without `SURF_TEST_SSH` for the real VM.

```sh
vmrun -T fusion getGuestIPAddress <vmx>
ssh -i <bundle>/test-ssh-key surf@<ip>
```

## Opening the VM

Double-click the `.vmwarevm` bundle, or in Fusion use File > Open.
The VM autologs in as `surf`. `surfadmin` has sudo and is for
maintenance.

## Restoring the snapshot

In Fusion: Virtual Machine > Snapshots > Snapshot Manager > select the
`clean-*` snapshot > Restore. Or from a shell:

```sh
vmrun -T fusion revertToSnapshot <vmx> clean-<version>-<date>
```

## Updating to a new LTS

Only `release.pkrvars.hcl` changes: `ubuntu_version`, `iso_url` and
`iso_checksum`. Everything else is release-agnostic, except the GRUB
`boot_command` in `surf-ubuntu.pkr.hcl`, which is the likeliest thing
to break on a new release.

## Toggling the LAN block

`surf-lan-block.service` blocks egress to private, link-local, CGNAT
and multicast ranges. DNS and DHCP still work. The build variable
`block_lan` (default true) sets whether it starts enabled. As
`surfadmin`:

```sh
sudo systemctl disable --now surf-lan-block.service
sudo systemctl enable --now surf-lan-block.service
```

Inbound default-deny (`surf_inbound`) is separate and always on.

### If the LAN block fails to load

The block fails closed. If `surf-lan-block.service` fails (at boot or
later), `surf-lan-failsafe.service` loads the table
`surf_lan_failsafe`, which allows only loopback, so the VM has no
network at all. It first creates `/run/surf/lan-failsafe` and logs the
reason to the journal and the kernel log, then loads the table, so the
notice still appears if nft itself is broken. The marker holds
`blocked` once the table is loaded, or `failsafe-failed` if it could
not be. In the surf session a critical desktop notification appears (a
global systemd user path unit watches the marker file): "Network
blocked" if the failsafe is loaded, "LAN firewall failed" if it is not
(the network may then be open). A failed reload of the block (for
example `systemctl reload nftables` with broken rules) engages the
failsafe too. Stopping or disabling the block on purpose is not a
failure and does not trigger this.

The failsafe survives `systemctl restart|reload|stop nftables`, whose
stock `flush ruleset` would otherwise drop it: a drop-in on
`nftables.service` loads it again while the marker exists. If that
reload fails, the marker changes to `failsafe-failed` and the notice
is replaced within a few seconds. The failsafe then stays on until you
restart `surf-lan-block` successfully; nothing opens the network
silently.

Stopping nftables also stops the LAN block (`PartOf=`). After
`systemctl start nftables`, run `systemctl start surf-lan-block` too.

To recover, log in as `surfadmin`, find the cause and restart the
block; a successful start removes the failsafe table and the marker:

```sh
systemctl status surf-lan-block surf-lan-failsafe
journalctl -b -u surf-lan-block -u surf-lan-failsafe
sudo systemctl restart surf-lan-block
```

Journal entries from before the first boot of the finished VM come
from the build's fail-closed proof (`assert.sh` breaks the block on
purpose once), not from a real failure.

If you would rather run without the block, fix or disable it, then
clear the failsafe by hand:

```sh
sudo systemctl disable --now surf-lan-block
sudo nft delete table inet surf_lan_failsafe
sudo rm -f /run/surf/lan-failsafe
```

## Keyboard

The VM uses the plain Swedish PC layout, not the Mac variant. Fusion's
language-specific key mappings (Settings > Keyboard & Mouse, on by
default) already turn Mac key combinations into their PC equivalents,
for example Shift+Option+8 into Alt Gr+7 for `{`. The XKB option
`lv3:lalt_switch` makes the left Option key work as Alt Gr too, for
the combinations Fusion passes through unmapped (Option+8 for `[`,
Option+2 for `@`). The cost: there is no plain Alt key, so Alt
shortcuts such as Alt+Tab and Alt+F4 do not work. Change it with the
`keyboard_layout`, `keyboard_variant` and `keyboard_options` build
variables.

## Sound and microphone

The VM's emulated sound card stutters with PipeWire's default small
buffers. The build sets a 1024-frame minimum for PipeWire and its
PulseAudio server, and turns off timer-based scheduling for the
output in WirePlumber (files `10-surf-vm.conf` and
`50-surf-vm-alsa.conf` under `/etc/pipewire` and `/etc/wireplumber`).

Fusion connects the Mac's default microphone to the VM, and there is
no setting in the VM that blocks it reliably: code running as `surf`
can open the sound device directly. Block it on the Mac instead, once
per Mac: System Settings > Privacy & Security > Microphone, turn off
VMware Fusion. Fusion then passes silence to every VM. If VMware
Fusion is not in the list yet, macOS asks the first time a VM uses
the microphone: answer Don't Allow. Turn it on again for a call, and
off afterwards. Chromium still asks before a
page may use the microphone.

## Clipboard and shared folders

Clipboard and drag and drop are off in both directions through the
`isolation.tools.*` vmx keys. To enable one for a session, shut the VM
down and set the key to `FALSE` in the `.vmx`, or turn it on in the
VM's Settings in Fusion. Shared folders are permitted but none are
defined: add them in Settings > Sharing.

## Package review

`remove-packages.txt` lists what is removed after install. The build
fails if an entry matches a hard Depends of `ubuntu-desktop-minimal`
(listed in `build-reports/.../desktop-minimal-depends.txt`): removing
those breaks the desktop. Before removing anything it also runs apt as
a dry run (autoremove included). apt removes reverse dependencies,
also through alternatives, so the build fails if the dry run would
take along a package the list does not name that is the metapackage,
something it directly depends on or recommends, or a package apt marks
as installed on purpose (`apt-mark showmanual`: what the build or the
installer chose, such as the kernel metapackage). It also fails if
the dry run would install anything, would leave a listed package in
place, or has a summary line that does not match. The dry run's
removals are in `removal-dry-run.txt`. Review process:

1. Read `apt-manual.txt` and `snap-list.txt` from the latest report.
2. Add candidates to `remove-packages.txt`.
3. If the build warns about a hard Depends, do not force it. Drop the
   entry or decide deliberately to stop using the metapackage.

## Checks

```sh
make lint   # packer fmt/validate, shellcheck, jq, nft (Linux only)
make test   # plain-bash tests, no network, Fusion or Packer needed
```

## Manual checklist

After the first build, and after any change to the template:

- YouTube 1080p plays with sane CPU use (first-build check).
- Typing `@ { } [ ] \ |` works with either Option key, as on the
  Mac.
- The sound card is connected at power-on (Virtual Machine > Sound
  Card) and sound plays without stutter.
- VMware Fusion is off in the Mac's microphone privacy settings, or
  macOS asked and you answered Don't Allow.
- No welcome wizard, Ubuntu Pro or location prompt after login.
- Clipboard between host and guest is blocked, both ways.
- The router (for example `192.168.x.1`) is unreachable while the
  LAN block is on.
- No keyring prompt when Chromium starts.
- uBlock Origin Lite is present in Chromium.
- No SSH listening: `ss -tln` shows no port 22.
- Fail-closed LAN block: as `surfadmin`, break the rendered
  `/etc/surf/lan-block.nft` and reboot. The notice appears in the surf
  session and `journalctl -b` shows `surf-lan-failsafe` finishing
  before NetworkManager starts. Then restore the file and run
  `sudo systemctl restart surf-lan-block`.
