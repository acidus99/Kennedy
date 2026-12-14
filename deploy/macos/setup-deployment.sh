#!/bin/sh
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin

deployer=${SUDO_USER:?Run this script through sudo.}
case "$deployer" in
    root|_kennedy|*[!a-zA-Z0-9_-]*) echo "Invalid deployment account" >&2; exit 1 ;;
esac
root=/var/kennedy
purge_source=${1:?Expected the Kennedy purge script.}
purge=/var/purge.sh
/bin/sh -n "$purge_source"
if [ -e "$purge" ] || [ -L "$purge" ]; then
    if [ -L "$purge" ] || ! grep -qx '# Kennedy deployment purge' "$purge"; then
        echo "Refusing to overwrite $purge." >&2
        exit 1
    fi
fi
plist=/Library/LaunchDaemons/dev.gemi.kennedy.plist
plist_source=${2:?Expected the Kennedy LaunchDaemon plist.}
plutil -lint "$plist_source" >/dev/null
test "$(plutil -extract UserName raw "$plist_source")" = _kennedy
if [ -f "$plist" ] && [ "$(plutil -extract UserName raw "$plist")" != _kennedy ]; then
    echo "The existing Kennedy LaunchDaemon must run as _kennedy." >&2
    exit 1
fi

if ! dscl . -read /Groups/_kennedy >/dev/null 2>&1; then
    dseditgroup -o create _kennedy
fi
if ! dscl . -read /Users/_kennedy >/dev/null 2>&1; then
    gid=$(dscl . -read /Groups/_kennedy PrimaryGroupID)
    gid=${gid##* }
    ids=$(dscl . -list /Users UniqueID)
    uid=499
    while printf '%s\n' "$ids" | grep -Eq "[[:space:]]$uid$"; do
        uid=$((uid - 1))
        if [ "$uid" -lt 400 ]; then echo "No free service user ID" >&2; exit 1; fi
    done
    dscl . -create /Users/_kennedy UniqueID "$uid"
    dscl . -create /Users/_kennedy PrimaryGroupID "$gid"
    dscl . -create /Users/_kennedy UserShell /usr/bin/false
    dscl . -create /Users/_kennedy NFSHomeDirectory /var/empty
    dscl . -create /Users/_kennedy Password '*'
fi

# A new SSH session sees the deployment account's group membership.
dseditgroup -o edit -a "$deployer" -t user _kennedy
for path in "$root" "$root/deploy" "$root/releases" "$root/logs" "$root/tmp"; do
    if [ -L "$path" ]; then echo "Unexpected symlink: $path" >&2; exit 1; fi
done
install -d -o root -g _kennedy -m 750 "$root" "$root/logs"
install -d -o "$deployer" -g _kennedy -m 750 "$root/deploy" "$root/releases"
install -d -o _kennedy -g _kennedy -m 750 "$root/tmp"
for log in server.log server-error.log; do
    if [ -L "$root/logs/$log" ]; then echo "Unexpected log symlink: $log" >&2; exit 1; fi
    if [ ! -e "$root/logs/$log" ]; then
        install -o root -g _kennedy -m 660 /dev/null "$root/logs/$log"
    fi
done

# Preserve the existing flat install as the first rollback target.
if [ ! -e "$root/deploy/current" ] && [ ! -L "$root/deploy/current" ] &&
    [ -x "$root/bin/kennedy-server/Kennedy.Server" ] && [ -s "$root/config/server.json" ] &&
    [ -s "$root/crawl-data/doc-index.db" ] && [ -s "$root/crawl-data/archive.db" ]; then
    ln -s "$root" "$root/deploy/current"
    chmod -h 755 "$root/deploy/current"
fi

rule=$(mktemp /private/tmp/kennedy-sudoers.XXXXXX)
trap 'rm -f "$rule"' 0
printf '%s ALL=(root) NOPASSWD: %s\n' \
    "$deployer" "/bin/launchctl bootstrap system $plist" \
    "$deployer" "/bin/launchctl bootout system/dev.gemi.kennedy" \
    "$deployer" "/bin/launchctl enable system/dev.gemi.kennedy" \
    "$deployer" "/bin/launchctl disable system/dev.gemi.kennedy" > "$rule"
visudo -cf "$rule" >/dev/null
install -d -o root -g wheel -m 755 /private/etc/sudoers.d
install -o root -g wheel -m 440 "$rule" /private/etc/sudoers.d/kennedy-deploy
visudo -c >/dev/null
sudo -u "$deployer" sudo -n -l /bin/launchctl bootstrap system "$plist" >/dev/null
install -C -o root -g wheel -m 644 "$plist_source" "$plist"
if [ -L "$root/deploy/current" ]; then
    /bin/launchctl enable system/dev.gemi.kennedy
else
    /bin/launchctl disable system/dev.gemi.kennedy
fi
install -C -o root -g wheel -m 755 "$purge_source" "$purge"
