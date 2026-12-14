#!/bin/sh
# Kennedy deployment purge
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin

if [ "$(id -u)" -ne 0 ]; then
    echo 'Run sudo /var/purge.sh on the Kennedy server.' >&2
    exit 1
fi

root=/var/kennedy
if [ -L "$root" ]; then
    echo "Unexpected symlink: $root" >&2
    exit 1
fi

for service in dev.gemi.kennedy dev.gemi.stargate; do
    job="system/$service"
    if launchctl print "$job" >/dev/null 2>&1; then
        echo "Stopping $service"
        launchctl bootout "$job"
        for attempt in 1 2 3 4 5 6 7 8 9 10; do
            if ! launchctl print "$job" >/dev/null 2>&1; then break; fi
            sleep 1
        done
        if launchctl print "$job" >/dev/null 2>&1; then
            echo "$service is still loaded. Purge stopped." >&2
            exit 1
        fi
    fi
done

if dscl . -read /Users/_kennedy >/dev/null 2>&1 && pgrep -u _kennedy >/dev/null 2>&1; then
    echo 'Another process is using _kennedy. Purge stopped.' >&2
    exit 1
fi

echo "Removing $root, both LaunchDaemons, and the deployment account"
rm -f -- /Library/LaunchDaemons/dev.gemi.kennedy.plist \
    /Library/LaunchDaemons/dev.gemi.stargate.plist /private/etc/sudoers.d/kennedy-deploy
rm -rf -- "$root"
if dscl . -read /Users/_kennedy >/dev/null 2>&1; then dscl . -delete /Users/_kennedy; fi
if dscl . -read /Groups/_kennedy >/dev/null 2>&1; then dseditgroup -o delete _kennedy; fi
rm -f -- /var/purge.sh
echo 'Purge complete'
