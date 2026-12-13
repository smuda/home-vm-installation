# home-vm-installation

Packer builds for personal VMs on VMware Fusion (Apple Silicon). Each
VM lives in its own self-contained folder with its own README, docs,
Makefile and tests.

## VMs

| Folder        | Purpose                                        |
| ------------- | ---------------------------------------------- |
| `surf-ubuntu` | Locked-down Ubuntu LTS desktop for web surfing |

## Shared prerequisites

- Apple Silicon Mac with VMware Fusion in `/Applications`.
- Packer 1.16 or newer (`brew install hashicorp/tap/packer`).
- `openssl`, `ssh-keygen`, `shellcheck`, `jq`.
- Optional: the 1Password CLI (`op`) to supply passwords.

See each VM's README for build instructions.

## How CI works

`.github/workflows/check.yml` runs one read-only job on pull requests
and on pushes to `main`. It installs Packer and runs `make lint test`.
The root Makefile loops over every directory containing `*.pkr.hcl`
and runs the same target there with `make -C <dir>`. CI never builds
a VM: Fusion is not available on the runner.
