#cloud-config
autoinstall:
  version: 1
  locale: ${jsonencode(locale)}
  keyboard:
    layout: ${jsonencode(keyboard_layout)}
    variant: ${jsonencode(keyboard_variant)}
  timezone: ${jsonencode(timezone)}
  identity:
    hostname: ${jsonencode(hostname)}
    username: ${jsonencode(admin_username)}
    password: ${jsonencode(admin_password_hash)}
  ssh:
    install-server: true
    allow-pw: false
    authorized-keys:
      - ${jsonencode(ssh_public_key)}
  storage:
    layout:
      name: direct
  updates: security
  # Build-only passwordless sudo for Packer; finalize.sh removes it.
  late-commands:
    - "echo '${admin_username} ALL=(ALL) NOPASSWD:ALL' > /target/etc/sudoers.d/90-surf-build"
    - "chmod 0440 /target/etc/sudoers.d/90-surf-build"
