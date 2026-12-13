# surf-ubuntu design

| Area             | Decision                                                                                                 | Why                                                       |
| ---------------- | -------------------------------------------------------------------------------------------------------- | --------------------------------------------------------- |
| Lifecycle        | Persistent VM, clean snapshot `clean-<version>-<date>`                                                   | Keeps state between sessions; snapshot is the reset       |
| Build tool       | Packer, plugin `github.com/vmware/vmware` pinned `2.1.7`                                                 | Reproducible; pin avoids surprise plugin changes          |
| OS               | Ubuntu LTS arm64 live-server ISO, autoinstall, then `ubuntu-desktop-minimal` and `open-vm-tools-desktop` | Server ISO is the supported unattended path               |
| ISO check        | Packer checksum only                                                                                     | Maintainer's choice; no GPG step                          |
| Browser          | Chromium snap, managed policies, uBlock Origin Lite                                                      | Policies lock settings; uBOL is force-installed           |
| Accounts         | `surf` (no sudo, autologin); `surfadmin` (sudo)                                                          | Daily use has no privilege                                |
| Passwords        | Env vars or prompt, hashed locally, 1Password optional                                                   | Plaintext never reaches Packer or the guest               |
| SSH              | Throwaway ed25519 build key; openssh-server purged. Test builds keep it, key only, from the Mac          | No remote access to the finished VM                       |
| Network          | Fusion NAT, switchable LAN block (fails closed with a desktop notice), inbound default-deny              | Limits reach into the home network                        |
| Host integration | Clipboard and drag and drop off; shared folders allowed                                                  | Blocks leakage by default; opt in per need                |
| Virtual devices  | 3D off, sound on with larger PipeWire buffers; camera, USB, Bluetooth, printer off                       | Smallest device surface that still plays video            |
| Microphone       | Not blocked by the build; block VMware Fusion in macOS Privacy > Microphone by hand (README)             | Code running as `surf` can open the sound device directly |
| Size             | 4 vCPU, 8192 MB RAM, 65536 MB thin disk                                                                  | Enough for 1080p video; thin disk costs little            |
| Updates          | Ubuntu default unattended-upgrades                                                                       | Security fixes without surprise reboots                   |
| Locale           | `en_GB.UTF-8`, `Europe/Stockholm`, keyboard `se` (PC) with `lv3:lalt_switch`                             | Fusion already maps Mac keys to PC ones                   |
| Trimming         | `remove-packages.txt`; never a hard Depends                                                              | See below                                                 |
| Output           | `~/Virtual Machines.localized/surf-<version>.vmwarevm`                                                   | Standard Fusion location; never overwritten               |
| Verification     | Static checks, in-build assertions, manual checklist                                                     | Cheap checks in CI, the rest where Fusion exists          |
| CI               | One read-only job, actions pinned to full SHAs                                                           | Least privilege; no supply-chain drift                    |
| Defaults         | Hostname `surf`; Chromium default and pinned in dock                                                     | Opening the VM lands in a browser                         |
| First login      | Welcome wizard removed, location services off, no Ubuntu Pro apt news                                    | No prompts that a surf VM never needs                     |

## Trimming

Firefox, cups, cups-browsed, avahi-daemon and libreoffice are only
Recommends of `ubuntu-desktop-minimal`, so removing them is safe. The
build fails if a removal entry matches a hard Depends, because that
is a recipe for a broken desktop. Everything the metapackage depends
on or recommends, except the removal list, is marked manual first so
autoremove cannot cascade.

apt also removes whatever depends on a removed package, including
through alternatives the hard Depends check cannot see (26.04.1:
`libspa-0.2-bluetooth` took `gnome-settings-daemon` and the whole
desktop). So the removal runs as a dry run first, as the exact
command that follows (autoremove included). The build stops before
anything is removed if the dry run would take a package the list does
not name that is the metapackage, something it directly depends on or
recommends, or a package apt marks as installed on purpose (by the
build or the installer, such as `linux-generic`). It also stops if
the dry run would install anything, would leave a listed package in
place, or has a summary line whose removal count does not match the
removals parsed from it. Snap removals get no dry run.

## Network

`surf_inbound` drops all new inbound traffic. `surf_lan_block` is an
output filter that drops private, link-local, CGNAT and multicast
destinations. DNS egress is allowed only for `systemd-resolve` (the
stub resolver), DHCP only for root (NetworkManager), plus IPv6
neighbour discovery and MLD. The block is a systemd unit so the admin
can toggle it live.

The block fails closed. If it fails to load, `OnFailure=` starts
`surf-lan-failsafe.service`, which loads `surf_lan_failsafe` (output
policy drop, loopback only) and creates `/run/surf/lan-failsafe`. A
global systemd user path unit watching that marker shows a critical
desktop notification in the surf session. The failsafe writes the
marker and the log lines before loading its table; the marker content
(`blocked` or `failsafe-failed`) selects the notice text. A drop-in on
`nftables.service` reloads the failsafe after every start, restart,
reload or stop while the marker exists (the stock `flush ruleset` would
drop it). If that reload fails, it writes `failsafe-failed` into the
marker and a line to the kernel log, and the notice, which re-reads
the marker, replaces its text. A failed `ExecReload` of the block
starts the failsafe explicitly, since a failed reload does not fail the
unit. Stopping nftables also stops the block (`PartOf=`). A successful
start of the block removes the table and marker (`ExecStartPost` on the
block: the simplest correct option, since a stop or disable never
reaches `OnFailure=`). The `systemd-resolve` uid is written into the
installed rules at build time, so loading does not depend on a user
lookup.

## Build-time exceptions

During the build `surfadmin` has passwordless sudo and an authorized
key. `finalize.sh` runs inside the shutdown command and removes the
sudoers entry, the key, openssh-server and the autoinstall copies
holding password hashes. The account name is the `admin_username` build
variable (default `surfadmin`; not `admin` or `root`, which the
installer reserves); `finalize.sh` gets it as its argument. finalize
fails closed: any failed step, or any leftover found by its end-state
checks (including files holding the maintenance account or surf hash
salt), makes the shutdown command fail, so the build times out instead
of producing an image with those leftovers.
