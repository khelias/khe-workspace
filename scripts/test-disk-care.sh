#!/usr/bin/env bash
# Tests scripts/disk-care.sh against a fake cache folder. Runs under macOS
# /bin/bash 3.2 and bash 5: /bin/bash scripts/test-disk-care.sh
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$root/scripts/disk-care.sh"
tmp="$(mktemp -d)"
trap 'rm -r -f -- "$tmp"' EXIT

fails=0
result() {
    if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fails=$((fails + 1)); fi
}

# The script does nothing on Linux (agent-vm); a fake uname tests both.
bin="$tmp/bin"
mkdir -p "$bin"
system() { printf '#!/bin/sh\necho %s\n' "$1" > "$bin/uname"; chmod +x "$bin/uname"; }
run() { PATH="$bin:$PATH" DISK_CARE_CACHE="$1" DISK_CARE_FREE_GB="$2" /bin/bash "$script" 2>&1; }

blender="$tmp/C/org.blenderfoundation.blender"
archives="$blender/com.apple.gpuarchiver"
fill() {
    mkdir -p "$archives/gpuarchiver-old" "$archives/gpuarchiver-new" "$archives/other-old" "$blender/com.apple.metal/old"
    touch "$archives/gpuarchiver-old/a.bin"
    touch -t 202001010000 "$archives/gpuarchiver-old" "$archives/other-old" "$blender/com.apple.metal/old"
}
left() { (cd "$blender" && echo com.apple.*/*) }
all="com.apple.gpuarchiver/gpuarchiver-new com.apple.gpuarchiver/gpuarchiver-old com.apple.gpuarchiver/other-old com.apple.metal/old"

fill
system Linux
result "Linux: says nothing" "$(run "$tmp/C" 5)" ""
result "Linux: deletes nothing" "$(left)" "$all"

system Darwin
result "enough space: says nothing" "$(run "$tmp/C/" 20)" ""
result "only a day-old archive goes" "$(left)" "${all/com.apple.gpuarchiver\/gpuarchiver-old /}"
result "little space: says so" "$(run "$tmp/C" 19 | cut -c1-18)" "Disk: 19 GB free o"
result "unreadable free space: says nothing" "$(run "$tmp/C" x)" ""
result "no Blender cache: says nothing" "$(run "$tmp/none" 50)" ""

fill
mv "$archives" "$tmp/elsewhere"
ln -s "$tmp/elsewhere" "$archives"
run "$tmp/C" 50
result "a linked folder is left alone" "$([[ -d "$tmp/elsewhere/gpuarchiver-old" ]] && echo kept)" kept

[[ "$fails" -eq 0 ]] || { echo "$fails failed"; exit 1; }
