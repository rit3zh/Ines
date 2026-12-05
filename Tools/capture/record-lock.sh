#!/bin/zsh
#
# Records Inès's lock screen. Run it: it locks the Mac after a 3 s countdown
# and records. Unlock: it stops and saves to recordings/. Lock again (⌃⌘Q)
# for another take; Ctrl-C to quit.
#
#   Tools/capture/record-lock.sh
#
# Needs Screen Recording permission for the app you run it from (Terminal,
# VS Code…): System Settings › Privacy & Security › Screen & System Audio
# Recording.
#
set -euo pipefail

here=${0:A:h}
repo=${here:h:h}
src=$here/ines-capture.swift
bin=$here/.build/ines-capture
out=$repo/recordings

if [[ ! -x $bin || $src -nt $bin ]]; then
  echo "building ines-capture…"
  mkdir -p ${bin:h}
  swiftc -O -parse-as-library -suppress-warnings $src -o $bin
fi

mkdir -p $out
exec $bin --on-lock --lock-now --dir $out "$@"
