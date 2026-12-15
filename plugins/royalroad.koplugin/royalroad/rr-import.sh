#!/bin/sh
# Run only after leaving the Royal Road launcher. Wait for Nickel's DBus service.
settings=/mnt/onboard/.adds/koreader/settings
flag="$settings/rr-import.pending"
[ -f "$flag" ] || exit 0
command -v qndb >/dev/null 2>&1 || exit 0
sleep 5
i=0
while [ "$i" -lt 20 ]; do
    if qndb -t 1500 -m ndbVersion >/dev/null 2>&1; then
        sleep 3
        if qndb -t 30000 -s pfmDoneProcessing -m pfmRescanBooks; then
            rm -f "$flag"
        fi
        exit 0
    fi
    i=$((i+1))
    sleep 2
done
