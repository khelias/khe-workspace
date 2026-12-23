#!/bin/bash
# Keeps the Mac's disk from filling up between restarts, at each session start:
# says when little space is left, and deletes the Metal archives Blender leaves
# for each run once they are a day old. macOS only; always exits 0.
# DISK_CARE_CACHE and DISK_CARE_FREE_GB replace what it measures, for the test.

low_gb=20
day_minutes=1440

[ "$(uname)" = Darwin ] || exit 0

free="${DISK_CARE_FREE_GB:-$(df -g "$HOME" 2>/dev/null | awk 'NR == 2 { print $4 }')}"
case "$free" in
    '' | *[!0-9]*) free="$low_gb" ;;
esac
# First, since the hook stops a slow deletion at its time limit.
if [ "$free" -lt "$low_gb" ]; then
    echo "Disk: $free GB free on this Mac. Tell the operator; sessions' files in /private/tmp/claude-$(id -u) are the usual cause, and a restart clears them."
fi

cache="${DISK_CARE_CACHE:-$(getconf DARWIN_USER_CACHE_DIR)}"
archives="${cache%/}/org.blenderfoundation.blender/com.apple.gpuarchiver"
if [ -d "$archives" ] && [ ! -L "$archives" ]; then
    find "$archives" -mindepth 1 -maxdepth 1 -type d -name 'gpuarchiver-*' \
        -mmin +"$day_minutes" -exec rm -rf -- {} + 2>/dev/null
fi

exit 0
