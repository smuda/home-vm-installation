packer {
  required_version = ">= 1.16.0"

  required_plugins {
    vmware = {
      source  = "github.com/vmware/vmware"
      version = "= 2.1.7"
    }
  }
}

locals {
  build_date    = var.build_date != "" ? var.build_date : formatdate("YYYY-MM-DD", timestamp())
  vm_name       = var.test_ssh ? "surf-${var.ubuntu_version}-test" : "surf-${var.ubuntu_version}"
  snapshot_name = "clean-${var.ubuntu_version}-${local.build_date}"
  # Test builds carry -test in the hostname and the reports directory
  # too, so nothing about them can pass for a production VM.
  hostname    = var.test_ssh ? "${var.hostname}-test" : var.hostname
  reports_dir = "${path.root}/build-reports/${var.ubuntu_version}-${local.build_date}${var.test_ssh ? "-test" : ""}"

  # Single source of truth: applied as vmx_data_post and then verified
  # by scripts/check-vmx.sh. Fusion rewrites keys it does not know, so
  # the post-check is what proves they stuck.
  #
  # Sources: isolation.tools.* (copy/paste, dnd, hgfs) and mks.enable3d
  # are VMware's documented tools-isolation and graphics keys. The
  # camera, Bluetooth and printer key names below are UNVERIFIED for
  # Fusion on Apple silicon: they are from memory of Fusion vmx files
  # and the ThinPrint/USB settings. The outcome is verified: screenshots
  # of the VM's Fusion 26.0.1 Settings (2026-12-12) showed no camera
  # and no printer device, and no Bluetooth sharing option. Camera and
  # printer are devices added by hand in Fusion, so the keys may be
  # no-ops that only restate the default. There is no key here for the
  # microphone: the README has the macOS setting that blocks it.
  vmx_post = {
    "isolation.tools.copy.disable"  = "TRUE"
    "isolation.tools.paste.disable" = "TRUE"
    "isolation.tools.dnd.disable"   = "TRUE"
    "isolation.tools.hgfs.disable"  = "FALSE"
    "mks.enable3d"                  = var.enable_3d ? "TRUE" : "FALSE"
    "sound.present"                 = var.enable_sound ? "TRUE" : "FALSE"
    # Without it Fusion falls back to es1371, which Fusion on Apple
    # silicon rejects at power-on.
    "sound.virtualDev" = "hdaudio"
    # Packer writes FALSE, which leaves the card disconnected at
    # power-on; Fusion drops the key once the card is connected.
    "sound.startConnected"                     = var.enable_sound ? "TRUE" : "FALSE"
    "vusb.camera.enable"                       = var.enable_camera ? "TRUE" : "FALSE" # UNVERIFIED
    "usb.generic.autoConnect"                  = var.enable_usb_autoconnect ? "TRUE" : "FALSE"
    "usb.bluetooth.autoConnect"                = var.enable_bluetooth ? "TRUE" : "FALSE" # UNVERIFIED
    "printers.enabled"                         = var.enable_printer ? "TRUE" : "FALSE"   # UNVERIFIED
    "gui.fitGuestUsingNativeDisplayResolution" = var.retina_full_resolution ? "TRUE" : "FALSE"
  }

  vmx_pairs = join(" ", [for k, v in local.vmx_post : "${k}=${v}"])
  vmx_path  = "${var.output_directory}/${local.vm_name}.vmx"

  # Shared by the provision and assert provisioners. sudo -E would put
  # values in argv; the env file is sourced by root instead.
  guest_env = [
    "BLOCK_LAN=${var.block_lan}",
    "LOCALE=${var.locale}",
    "TIMEZONE=${var.timezone}",
    "KEYBOARD_LAYOUT=${var.keyboard_layout}",
    "KEYBOARD_VARIANT=${var.keyboard_variant}",
    "KEYBOARD_OPTIONS=${var.keyboard_options}",
    "TEST_SSH=${var.test_ssh}",
    "SURF_HOSTNAME=${local.hostname}",
    "SURF_ADMIN_USER=${var.admin_username}",
  ]
  guest_execute = "sudo bash -c '. {{ .EnvVarFile }} && {{ .Path }}'"
}

source "vmware-iso" "surf" {
  vm_name          = local.vm_name
  output_directory = var.output_directory

  # arm-ubuntu-64 is the Fusion guestOS id for Ubuntu on Apple
  # silicon (UNVERIFIED against the plugin docs: recalled from Fusion
  # vmx files).
  guest_os_type = "arm-ubuntu-64"
  firmware      = "efi"
  # LSI Logic does not exist on arm
  disk_adapter_type = "nvme"
  # Required by the plugin; e1000e is Fusion's default NIC on arm.
  network_adapter_type = "e1000e"
  disk_type_id         = "0" # growable (thin)
  disk_size            = var.disk_size
  cpus                 = var.cpus
  memory               = var.memory

  iso_url      = var.iso_url
  iso_checksum = var.iso_checksum

  cd_label = "cidata"
  cd_content = {
    "/meta-data" = file("${path.root}/cidata/meta-data")
    "/user-data" = templatefile("${path.root}/cidata/user-data.pkrtpl.hcl", {
      hostname            = local.hostname
      admin_username      = var.admin_username
      locale              = var.locale
      timezone            = var.timezone
      keyboard_layout     = var.keyboard_layout
      keyboard_variant    = var.keyboard_variant
      admin_password_hash = var.admin_password_hash
      ssh_public_key      = var.ssh_public_key
    })
  }

  # The likeliest thing to break on a new Ubuntu release: this drops to
  # the GRUB command line and boots the live ISO's kernel by hand with
  # `autoinstall` (which skips the confirmation prompt). The
  # /casper/vmlinuz and /casper/initrd paths are those of the Ubuntu
  # live-server ISO. Keystrokes are verified on the first build, not
  # before.
  boot_wait = "5s"
  boot_command = [
    "c<wait5>",
    "linux /casper/vmlinuz autoinstall quiet ---<enter><wait5>",
    "initrd /casper/initrd<enter><wait5>",
    "boot<enter>",
  ]

  ssh_username         = var.admin_username
  ssh_private_key_file = var.ssh_private_key_file
  ssh_timeout          = "60m"

  # finalize runs here so sshd and the build sudoers entry are removed
  # as the very last thing, after every provisioner has finished.
  # The account name (validated, not secret) is passed as its argument.
  # If finalize exits non-zero the shutdown never happens, Packer times
  # out and the build fails closed. --test-ssh keeps sshd (test builds).
  shutdown_command = "sudo sh -c '/usr/local/sbin/surf-finalize ${var.admin_username}${var.test_ssh ? " --test-ssh" : ""} && shutdown -P now'"
  shutdown_timeout = "15m"

  # Applied after the build so the build itself can use USB input etc.
  vmx_data_post = local.vmx_post
}

build {
  sources = ["source.vmware-iso.surf"]

  provisioner "shell" {
    # A file provisioner whose source ends in "/" uploads the contents
    # into an existing destination directory; without it, every file
    # lands on the same path.
    inline = ["mkdir -p /tmp/surf/files /tmp/surf/guest"]
  }

  provisioner "file" {
    source      = "${path.root}/files/"
    destination = "/tmp/surf/files"
  }

  provisioner "file" {
    source      = "${path.root}/scripts/guest/"
    destination = "/tmp/surf/guest"
  }

  provisioner "file" {
    source      = "${path.root}/remove-packages.txt"
    destination = "/tmp/surf/remove-packages.txt"
  }

  provisioner "shell" {
    inline           = ["bash /tmp/surf/guest/provision.sh"]
    use_env_var_file = true
    execute_command  = local.guest_execute
    environment_vars = concat(local.guest_env, ["SURF_PASSWORD_HASH=${var.surf_password_hash}"])
  }

  provisioner "shell" {
    inline           = ["bash /tmp/surf/guest/assert.sh"]
    use_env_var_file = true
    execute_command  = local.guest_execute
    environment_vars = local.guest_env
  }

  provisioner "shell-local" {
    inline = ["mkdir -p '${local.reports_dir}'"]
  }

  provisioner "file" {
    direction   = "download"
    source      = "/tmp/surf/reports/"
    destination = "${local.reports_dir}/"
  }

  # Values reach the host shell as environment variables (Packer renders
  # them as KEY='value' with quote escaping), not as part of the command
  # text.
  post-processors {
    post-processor "shell-local" {
      environment_vars = [
        "CHECK_VMX=${path.root}/scripts/check-vmx.sh",
        "VMX_PATH=${local.vmx_path}",
        "VMX_PAIRS=${local.vmx_pairs}",
      ]
      inline = ["set -f", "\"$CHECK_VMX\" \"$VMX_PATH\" $VMX_PAIRS"]
    }
    # A test build keeps sshd, so it never gets a clean snapshot.
    post-processor "shell-local" {
      environment_vars = [
        "VMX_PATH=${local.vmx_path}",
        "SNAPSHOT_NAME=${local.snapshot_name}",
        "TEST_SSH=${var.test_ssh}",
      ]
      inline = [
        "if [ \"$TEST_SSH\" = true ]; then echo 'test build (sshd on): no clean snapshot'; exit 0; fi",
        "vmrun -T fusion snapshot \"$VMX_PATH\" \"$SNAPSHOT_NAME\"",
      ]
    }
  }
}
