#!/usr/bin/env bash
# Build the surf VM with Packer on VMware Fusion.
# Passwords: SURF_ADMIN_PASSWORD / SURF_USER_PASSWORD, else prompted.
# With 1Password: op run --env-file=op.env -- ./build.sh
# SURF_TEST_SSH=1: test build with sshd for the Mac and no clean
# snapshot (see README).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=scripts/lib.sh
source scripts/lib.sh

fusion_bin=${SURF_FUSION_BIN:-/Applications/VMware Fusion.app/Contents/Public}
PATH="$fusion_bin:$PATH"

require_commands packer openssl ssh-keygen vmrun

case ${SURF_TEST_SSH:-} in
  1) test_ssh=true suffix=-test ;;
  '' | 0) test_ssh=false suffix= ;;
  *)
    echo "error: SURF_TEST_SSH must be 1, 0 or unset" >&2
    exit 1
    ;;
esac

version=$(hcl_string_var ubuntu_version release.pkrvars.hcl)
output_dir="${SURF_OUTPUT_ROOT:-$HOME/Virtual Machines.localized}/surf-${version}${suffix}.vmwarevm"
# Before anything slow: a finished VM is never overwritten.
require_absent "$output_dir"

admin_password=$(resolve_password SURF_ADMIN_PASSWORD admin)
surf_password=$(resolve_password SURF_USER_PASSWORD surf)
# Hashes travel to Packer via the environment, never argv.
PKR_VAR_admin_password_hash=$(printf '%s\n' "$admin_password" | hash_password)
PKR_VAR_surf_password_hash=$(printf '%s\n' "$surf_password" | hash_password)
export PKR_VAR_admin_password_hash PKR_VAR_surf_password_hash
unset admin_password surf_password SURF_ADMIN_PASSWORD SURF_USER_PASSWORD

key_dir=$(mktemp -d "${TMPDIR:-/tmp}/surf-build.XXXXXX")
trap 'rm -f "$key_dir/id" "$key_dir/id.pub"; rmdir "$key_dir" 2>/dev/null || true' EXIT
ssh-keygen -q -t ed25519 -N '' -C surf-build -f "$key_dir/id"
PKR_VAR_ssh_public_key=$(<"$key_dir/id.pub")
PKR_VAR_ssh_private_key_file="$key_dir/id"
export PKR_VAR_ssh_public_key PKR_VAR_ssh_private_key_file

# One date for both the snapshot name and the reports directory.
build_date=$(date +%F)

reports_dir="$PWD/build-reports/${version}-${build_date}${suffix}"

packer init .
packer build -var-file=release.pkrvars.hcl \
  -var "output_directory=$output_dir" \
  -var "build_date=$build_date" \
  -var "test_ssh=$test_ssh" .

echo "VM:       $output_dir"
if [[ $test_ssh == true ]]; then
  # The build key stays authorized in a test VM. Kept inside the VM
  # bundle, so deleting the VM deletes the key too.
  install -m 0600 "$key_dir/id" "$output_dir/test-ssh-key"
  echo "Snapshot: none (test build)"
  echo "SSH key:  $output_dir/test-ssh-key"
  echo "Log in:   ssh -i <key> surf@<ip>  (vmrun getGuestIPAddress <vmx>)"
else
  echo "Snapshot: clean-${version}-${build_date}"
fi
echo "Reports:  $reports_dir/"
