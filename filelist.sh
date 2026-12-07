#!/bin/bash
# SPDX-FileCopyrightText: 2026 Chili.CHIPS
#
# SPDX-License-Identifier: BSD-3-Clause
#
# Renders a file list (*.filelist) for a tool: one absolute path a line, in
# list order. Every flow of this repo reads the lists through this script.
#
# A list: one path a line, relative to the list's own folder. `-F <list>`
# includes another list (its path relative too). Lines starting with `//`
# are comments; blank lines are skipped. No defines, no options.
#
# Usage: bash filelist.sh <list> [<list> ...]

set -u

render() {
  local list=$1 dir line p a
  dir=$(cd "$(dirname "$list")" && pwd) || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    case $line in '' | //*) continue ;; esac
    if [ "${line:0:3}" = "-F " ]; then
      p=${line:3}
      p=${p#"${p%%[![:space:]]*}"}
    else
      p=$line
    fi
    case $p in /*) ;; *) p=$dir/$p ;; esac
    a=$(realpath -s -e -- "$p" 2> /dev/null) || { echo "filelist.sh: $list: no file $p" >&2; return 1; }
    if [ "${line:0:3}" = "-F " ]; then
      render "$a" || return 1
    else
      echo "$a"
    fi
  done < "$list"
}

[ $# -gt 0 ] || { echo "usage: bash filelist.sh <list> [<list> ...]" >&2; exit 2; }
for l in "$@"; do
  [ -f "$l" ] || { echo "filelist.sh: no list $l" >&2; exit 1; }
  render "$l" || exit 1
done
