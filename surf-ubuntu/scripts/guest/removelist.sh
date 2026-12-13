#!/usr/bin/env bash
# Helpers for remove-packages.txt. Sourced by provision.sh and
# assert.sh.

# parse_remove_list <file>: print each entry (blank lines and #
# comments dropped, surrounding whitespace trimmed), one per line.
parse_remove_list() {
  local line
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -z $line || $line == \#* ]] && continue
    printf '%s\n' "$line"
  done <"$1"
}

# remove_list_matches <list-file>: package names on stdin; print each
# one matched by a non-snap glob in the list.
remove_list_matches() {
  local entry pkg names
  names=$(cat)
  while IFS= read -r entry; do
    [[ $entry == snap:* ]] && continue
    while IFS= read -r pkg; do
      # shellcheck disable=SC2053  # glob match is the point
      [[ -n $pkg && $pkg == $entry ]] && printf '%s\n' "$pkg"
    done <<<"$names"
  done < <(parse_remove_list "$1")
  return 0
}

# remove_list_conflicts <list-file> <packages-file>: print every package
# in <packages-file> (one name per line) matched by a non-snap glob in
# the list. Used to refuse removing a hard Depends of
# ubuntu-desktop-minimal.
remove_list_conflicts() {
  remove_list_matches "$1" <"$2"
}

# installed_packages: names of all installed packages, one per line.
installed_packages() {
  dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' |
    awk '$1 ~ /^ii/ { print $2 }'
}

# apt_depends_names <kinds> <apt-cache-depends-arg>...: sorted unique
# package names from `apt-cache depends`. <kinds> is an ERE alternation
# such as 'Depends' or 'Depends|Recommends'. Alternatives are listed as
# `|Depends:` lines and are included. Virtual packages (<name>) are
# dropped.
apt_depends_names() {
  local kinds=$1
  shift
  apt-cache depends "$@" |
    awk -v re="^ *[|]?(${kinds}):" '
      $0 ~ re {
        sub(/^ *[|]?[A-Za-z]+: */, "")
        if ($0 !~ /^</) print
      }' | sort -u
}

# apt_sim_removed: `apt-get -s` output on stdin; print the names of
# the packages it would remove or purge, sorted and unique.
apt_sim_removed() {
  awk '$1 == "Remv" || $1 == "Purg" { print $2 }' | LC_ALL=C sort -u
}

# removal_casualties <removed-file> <protected-file> <doomed-file>:
# print every package the dry run would remove that is protected (the
# metapackage and what it Depends on or Recommends) but not named by
# the removal list. apt also removes reverse dependencies, through
# alternatives a direct Depends check cannot see.
removal_casualties() {
  LC_ALL=C comm -12 <(LC_ALL=C sort -u "$1") <(LC_ALL=C sort -u "$2") |
    LC_ALL=C comm -23 - <(LC_ALL=C sort -u "$3")
}

# apt_sim_installed: `apt-get -s` output on stdin; print the names of
# the packages it would install, sorted and unique.
apt_sim_installed() {
  awk '$1 == "Inst" { print $2 }' | LC_ALL=C sort -u
}

# removal_unlisted <removed-file> <doomed-file>: print every package
# the removal list names that the dry run would not remove. Non-empty
# means the dry run cannot be trusted (apt output changed, or apt
# refused part of the request).
removal_unlisted() {
  LC_ALL=C comm -13 <(LC_ALL=C sort -u "$1") <(LC_ALL=C sort -u "$2")
}

# apt_sim_consistent: `apt-get -s` output on stdin (run under
# LC_ALL=C, as the summary line is translated); succeed only if it has
# exactly one summary line and its "to remove" count matches the
# Remv/Purg lines. Catches an output format the parsers above no
# longer understand, which would otherwise read as "nothing removed".
apt_sim_consistent() {
  awk '
    $1 == "Remv" || $1 == "Purg" { removed++ }
    /^[0-9]+ upgraded, [0-9]+ newly installed, .*[0-9]+ to remove and [0-9]+ not upgraded\.$/ {
      summaries++
      match($0, /[0-9]+ to remove/)
      want = substr($0, RSTART, RLENGTH) + 0
    }
    END { exit !(summaries == 1 && removed + 0 == want) }'
}
