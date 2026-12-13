#!/usr/bin/env bash
# Functions for build.sh. Sourced, so: no side effects on source, and
# functions return non-zero instead of exiting.

# hcl_string_var <name> <file>: value of the first `name = "value"`
# line.
hcl_string_var() {
  local name=$1 file=$2 line
  local re="^[[:space:]]*${name}[[:space:]]*=[[:space:]]*\"([^\"]*)\""
  if [[ -r $file ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      if [[ $line =~ $re ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
      fi
    done <"$file"
  fi
  echo "error: $name not found in $file" >&2
  return 1
}

# require_commands <cmd>...
require_commands() {
  local cmd
  for cmd in "$@"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "error: missing required command: $cmd" >&2
      return 1
    fi
  done
}

# require_absent <path>: never overwrite an existing VM.
require_absent() {
  if [[ -e $1 ]]; then
    echo "error: output directory already exists: $1" >&2
    return 1
  fi
}

# resolve_password <ENV_VAR_NAME> <label>: env var wins, else two
# prompts (silent on a tty). Password goes to stdout only. Leading and
# trailing spaces are kept; control characters (newline, tab, ...) are
# rejected because the hash ends up in cloud-init YAML and /etc/shadow.
resolve_password() {
  local var=$1 label=$2 first second
  if [[ -n ${!var:-} ]]; then
    first=${!var}
    second=$first
  elif [[ -t 0 ]]; then
    IFS= read -r -s -p "$label password: " first || true
    echo >&2
    IFS= read -r -s -p "$label password (again): " second || true
    echo >&2
  else
    printf '%s' "$label password: " >&2
    IFS= read -r first || true
    printf '%s' "$label password (again): " >&2
    IFS= read -r second || true
  fi
  if [[ -z $first ]]; then
    echo "error: $label password must not be empty" >&2
    return 1
  fi
  if [[ $first == *[[:cntrl:]]* ]]; then
    echo "error: $label password must not contain control characters" >&2
    return 1
  fi
  if [[ $first != "$second" ]]; then
    echo "error: $label passwords do not match" >&2
    return 1
  fi
  printf '%s\n' "$first"
}

# hash_password: password on stdin (never argv) -> SHA-512 crypt hash.
hash_password() {
  openssl passwd -6 -stdin
}
