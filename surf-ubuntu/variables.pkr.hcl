# Set in release.pkrvars.hcl
variable "ubuntu_version" {
  type = string

  validation {
    condition     = can(regex("^[0-9]{2}\\.[0-9]{2}(\\.[0-9]+)?$", var.ubuntu_version))
    error_message = "The ubuntu_version must look like 24.04 or 24.04.2."
  }
}

variable "iso_url" {
  type = string
}

variable "iso_checksum" {
  type = string
}

# Set by build.sh
variable "output_directory" {
  type = string
}

variable "build_date" {
  type        = string
  default     = ""
  description = "YYYY-MM-DD for the snapshot and reports names; today if empty."

  validation {
    condition     = can(regex("^$|^[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.build_date))
    error_message = "The build_date must be empty or YYYY-MM-DD."
  }
}

variable "admin_username" {
  type        = string
  default     = "surfadmin"
  description = "Maintenance account with sudo. Not `admin` or `root`: the installer reserves them."

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,30}$", var.admin_username)) && !contains(["surf", "admin", "root"], var.admin_username)
    error_message = "The admin_username must match ^[a-z][a-z0-9-]{0,30}$ and must not be surf, admin or root (admin and root are reserved by the installer)."
  }
}

variable "admin_password_hash" {
  type      = string
  sensitive = true

  validation {
    condition     = can(regex("^\\$6\\$[./0-9A-Za-z]{8,16}\\$[./0-9A-Za-z]{86}$", var.admin_password_hash))
    error_message = "The admin password hash must be a SHA-512 crypt hash ($6$salt$hash, as `openssl passwd -6` writes it: 8 to 16 character salt, 86 character hash)."
  }
}

variable "surf_password_hash" {
  type      = string
  sensitive = true

  validation {
    condition     = can(regex("^\\$6\\$[./0-9A-Za-z]{8,16}\\$[./0-9A-Za-z]{86}$", var.surf_password_hash))
    error_message = "The surf password hash must be a SHA-512 crypt hash ($6$salt$hash, as `openssl passwd -6` writes it: 8 to 16 character salt, 86 character hash)."
  }
}

variable "ssh_public_key" {
  type      = string
  sensitive = true
}

variable "ssh_private_key_file" {
  type      = string
  sensitive = true
}

variable "cpus" {
  type    = number
  default = 4
}

variable "memory" {
  type        = number
  default     = 8192
  description = "MB"
}

variable "disk_size" {
  type        = number
  default     = 65536
  description = "MB, thin provisioned"
}

# These three reach root shell code in the guest, so they are
# validated here and again in provision.sh.
variable "hostname" {
  type        = string
  default     = "surf"
  description = "At most 58 characters: test builds append -test."

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,56}[a-z0-9])?$", var.hostname)) && !can(regex("-test$", var.hostname))
    error_message = "The hostname must be lowercase letters, digits and inner hyphens, at most 58 characters, and must not end in -test (test builds add it)."
  }
}

variable "locale" {
  type    = string
  default = "en_GB.UTF-8"

  validation {
    condition     = can(regex("^[A-Za-z_]+\\.UTF-8$", var.locale))
    error_message = "The locale must look like en_GB.UTF-8."
  }
}

variable "timezone" {
  type    = string
  default = "Europe/Stockholm"

  validation {
    condition     = can(regex("^[A-Za-z_]+(/[A-Za-z0-9_+-]+)*$", var.timezone))
    error_message = "The timezone must be a tz name such as Europe/Stockholm."
  }
}

# Plain PC layout on purpose: Fusion's language-specific key mappings
# already turn Mac key combinations into their PC equivalents, so the
# Mac variant would translate twice (Shift+Option+8 gave `|`).
variable "keyboard_layout" {
  type    = string
  default = "se"

  validation {
    condition     = can(regex("^[a-z]{2,3}$", var.keyboard_layout))
    error_message = "The keyboard_layout must be an XKB layout name such as se or us."
  }
}

variable "keyboard_variant" {
  type    = string
  default = ""

  validation {
    condition     = can(regex("^[a-z0-9_-]*$", var.keyboard_variant))
    error_message = "The keyboard_variant must be empty or an XKB variant name such as nodeadkeys."
  }
}

# Comma-separated XKB options. lv3:lalt_switch makes the left Option
# key Alt Gr too: Fusion passes Option+8 (`[`) through unmapped as left
# Alt, which the plain layout ignores. Costs Alt shortcuts such as
# Alt+Tab.
variable "keyboard_options" {
  type    = string
  default = "lv3:lalt_switch"

  validation {
    condition     = can(regex("^([a-z0-9_]+:[a-z0-9_]+(,[a-z0-9_]+:[a-z0-9_]+)*)?$", var.keyboard_options))
    error_message = "The keyboard_options must be empty or comma-separated XKB options such as lv3:lalt_switch."
  }
}

variable "block_lan" {
  type        = bool
  default     = true
  description = "Initial enabled state of surf-lan-block.service."
}

variable "enable_3d" {
  type    = bool
  default = false
}

variable "enable_sound" {
  type    = bool
  default = true
}

variable "enable_camera" {
  type    = bool
  default = false
}

variable "enable_usb_autoconnect" {
  type    = bool
  default = false
}

variable "enable_bluetooth" {
  type    = bool
  default = false
}

variable "enable_printer" {
  type    = bool
  default = false
}

variable "retina_full_resolution" {
  type    = bool
  default = false
}

# Test builds only (build.sh sets it from SURF_TEST_SSH=1): keeps sshd
# with the build key for surf and the admin account, reachable only
# from the Mac, and skips the clean snapshot.
variable "test_ssh" {
  type    = bool
  default = false
}
