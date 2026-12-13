#!/usr/bin/env bash
# shellcheck disable=SC2016,SC1091
# build.sh with stubbed packer: it must refuse an existing output
# directory before doing anything slow, and pass secrets via env only.

# shellcheck source=helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
scratch=$(mk_scratch)
stubs="$scratch/bin"
mkdir -p "$stubs" "$scratch/tmp"
log="$scratch/packer.log"

# The stub records argv, the PKR_VAR_* env and whether the secret
# files exist at call time.
cat >"$stubs/packer" <<STUB
#!/usr/bin/env bash
{
    echo "ARGV: \$*"
    echo "ENV_ADMIN_HASH: \${PKR_VAR_admin_password_hash:-}"
    echo "ENV_SURF_HASH: \${PKR_VAR_surf_password_hash:-}"
    echo "ENV_SSH_PUB: \${PKR_VAR_ssh_public_key:-}"
    echo "ENV_PLAIN_ADMIN: \${SURF_ADMIN_PASSWORD:-}"
    echo "ENV_PLAIN_SURF: \${SURF_USER_PASSWORD:-}"
    echo "KEYFILE: \${PKR_VAR_ssh_private_key_file:-}"
    if [[ -f "\${PKR_VAR_ssh_private_key_file:-/nonexistent}" ]]; then
        echo "KEY_EXISTS_DURING: yes"
    else
        echo "KEY_EXISTS_DURING: no"
    fi
} >>"$log"
# A real build leaves the VM bundle behind; build.sh writes into it.
for a in "\$@"; do
    case \$a in output_directory=*) mkdir -p "\${a#output_directory=}" ;; esac
done
exit 0
STUB
printf '#!/usr/bin/env bash\nexit 0\n' >"$stubs/vmrun"
chmod +x "$stubs/packer" "$stubs/vmrun"

version=$(sed -n 's/^[[:space:]]*ubuntu_version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$ROOT_DIR/release.pkrvars.hcl" | head -n 1)
if [[ -z "$version" ]]; then
    fail "build: release.pkrvars.hcl has ubuntu_version"
    finish
    exit
fi

run_build() { # extra env assignments are exported by the caller
    : >"$log"
    run_cmd env PATH="$stubs:$PATH" TMPDIR="$scratch/tmp" \
        SURF_OUTPUT_ROOT="$scratch/out" "$@" \
        bash "$ROOT_DIR/build.sh" </dev/null
    ALL="$OUT"$'\n'"$ERR"
}

# build.sh looks for vmrun at the Fusion path. Where that is absent
# (CI, Linux) it stops before the step under test: skip, don't fail.
needs_fusion() {
    if [[ "$ALL" == *"missing required command: vmrun"* ]]; then
        skip "$1" "build.sh requires vmrun at the Fusion path on this host"
        return 1
    fi
}

target="$scratch/out/surf-$version.vmwarevm"

# --- existing output dir is refused before anything slow --------------
mkdir -p "$target"
run_build # no password env vars and no stdin: would fail later if reached
if needs_fusion "build: refuses existing output dir"; then
    assert_eq "build: existing output dir exits non-zero" "1" \
        "$([[ $RC -ne 0 ]] && echo 1 || echo 0)"
    assert_contains "build: existing output dir error" "$ALL" \
        "error: output directory already exists: $target"
    assert_not_contains "build: refused before prompting for passwords" \
        "$ALL" "password"
    assert_eq "build: packer not called when output exists" "" \
        "$(cat "$log")"
    assert_eq "build: no key dir created when output exists" "" \
        "$(ls "$scratch/tmp")"
    assert_eq "build: existing output dir left untouched" "yes" \
        "$([[ -d "$target" ]] && echo yes || echo no)"
fi

# --- happy path with stubbed packer -----------------------------------
rmdir "$target"
run_build SURF_ADMIN_PASSWORD='adm in-s3cret' SURF_USER_PASSWORD='surf-s3cret'
if needs_fusion "build: happy path"; then
    assert_eq "build: happy path exit 0" "0" "$RC"
    calls=$(cat "$log")
    assert_contains "build: runs packer init" "$calls" "ARGV: init ."
    assert_contains "build: runs packer build with var-file and output dir" \
        "$calls" \
        "ARGV: build -var-file=release.pkrvars.hcl -var output_directory=$target -var build_date=$(date +%F) -var test_ssh=false ."
    assert_contains "build: admin hash is SHA-512 crypt" "$calls" \
        'ENV_ADMIN_HASH: $6$'
    assert_contains "build: surf hash is SHA-512 crypt" "$calls" \
        'ENV_SURF_HASH: $6$'
    assert_contains "build: ssh public key exported" "$calls" \
        "ENV_SSH_PUB: ssh-ed25519 "
    assert_contains "build: throwaway key existed during packer run" \
        "$calls" "KEY_EXISTS_DURING: yes"
    assert_not_contains "build: plaintext admin password not in argv/env" \
        "$calls" "s3cret"
    assert_contains "build: plaintext vars unset before packer (admin)" \
        "$calls" "ENV_PLAIN_ADMIN: "$'\n'
    key=$(sed -n 's/^KEYFILE: //p' "$log" | tail -n 1)
    assert_eq "build: private key removed on exit" "no" \
        "$([[ -e "$key" ]] && echo yes || echo no)"
    assert_eq "build: public key removed on exit" "no" \
        "$([[ -e "$key.pub" ]] && echo yes || echo no)"
    assert_contains "build: prints VM location" "$ALL" "$target"
    assert_contains "build: prints snapshot name" "$ALL" "clean-$version-$(date +%F)"
    assert_eq "build: production build keeps no ssh key" "no" \
        "$([[ -e "$target/test-ssh-key" ]] && echo yes || echo no)"
fi

# --- test build: SURF_TEST_SSH=1 --------------------------------------
test_target="$scratch/out/surf-$version-test.vmwarevm"
run_build SURF_TEST_SSH=1 SURF_ADMIN_PASSWORD='adm in-s3cret' SURF_USER_PASSWORD='surf-s3cret'
if needs_fusion "build: test build"; then
    assert_eq "build: test build exit 0" "0" "$RC"
    calls=$(cat "$log")
    assert_contains "build: test build passes test_ssh=true and a -test dir" \
        "$calls" \
        "ARGV: build -var-file=release.pkrvars.hcl -var output_directory=$test_target -var build_date=$(date +%F) -var test_ssh=true ."
    tkey="$test_target/test-ssh-key"
    assert_eq "build: test build keeps the key in the VM bundle" "yes" \
        "$([[ -f "$tkey" ]] && echo yes || echo no)"
    # GNU first: GNU stat -f means filesystem status.
    mode=$(stat -c %a "$tkey" 2>/dev/null || stat -f %Lp "$tkey" 2>/dev/null)
    assert_eq "build: test key is mode 600" "600" "$mode"
    pub=$(sed -n 's/^ENV_SSH_PUB: //p' "$log" | tail -n 1 | awk '{ print $1, $2 }')
    kept=$(ssh-keygen -y -f "$tkey" 2>/dev/null | awk '{ print $1, $2 }')
    assert_eq "build: kept key is the one packer authorized" "$pub" "${kept:-<no key>}"
    assert_contains "build: test build says no snapshot" "$ALL" \
        "Snapshot: none (test build)"
    assert_not_contains "build: test build prints no clean snapshot" \
        "$ALL" "clean-$version"
    assert_contains "build: test build has its own reports dir" "$ALL" \
        "build-reports/$version-$(date +%F)-test/"
fi

# --- SURF_TEST_SSH with an unknown value is refused -------------------
rm -rf "$test_target"
run_build SURF_TEST_SSH=yes SURF_ADMIN_PASSWORD='adm in-s3cret' SURF_USER_PASSWORD='surf-s3cret'
if needs_fusion "build: bad SURF_TEST_SSH"; then
    assert_eq "build: bad SURF_TEST_SSH exits non-zero" "1" \
        "$([[ $RC -ne 0 ]] && echo 1 || echo 0)"
    assert_contains "build: bad SURF_TEST_SSH error" "$ALL" \
        "error: SURF_TEST_SSH must be 1, 0 or unset"
    assert_eq "build: packer not called for bad SURF_TEST_SSH" "" \
        "$(cat "$log")"
fi

finish
