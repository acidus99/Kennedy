#!/bin/sh
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

root=/var/kennedy
releases=$root/releases
control=$root/deploy
current=$control/current
pending=$control/pending
job=system/dev.gemi.kennedy
plist=/Library/LaunchDaemons/dev.gemi.kennedy.plist

is_release() {
    [ "${1%/*}" = "$releases" ] || return 1
    case "${1##*/}" in release.*) [ -d "$1" ] && [ ! -L "$1" ] ;; *) return 1 ;; esac
}

point_to() {
    if [ -n "$1" ]; then
        rm -f "$control/.next" &&
        ln -s "$1" "$control/.next" &&
        chmod -h 755 "$control/.next" &&
        mv -fh "$control/.next" "$current"
    else
        rm -f "$current"
    fi
}

stop_kennedy() {
    if /bin/launchctl print "$job" >/dev/null 2>&1; then
        sudo -n /bin/launchctl bootout "$job" || return 1
        for attempt in 1 2 3 4 5 6 7 8 9 10; do
            /bin/launchctl print "$job" >/dev/null 2>&1 || return 0
            sleep 1
        done
        if /bin/launchctl print "$job" >/dev/null 2>&1; then
            echo 'Kennedy did not unload.' >&2
            return 1
        fi
    fi
}

start_kennedy() {
    sudo -n /bin/launchctl enable "$job" &&
    sudo -n /bin/launchctl bootstrap system "$plist"
}

smoke_test() {
    host=$(plutil -extract Settings.Host raw "$current/config/server.json") || return 1
    port=$(plutil -extract Settings.Port raw "$current/config/server.json") || return 1
    base=gemini://$host
    if [ "$port" != 1965 ]; then base=$base:$port; fi
    for url in "$base/search?cats" \
        "$base/archive/cached?url=gemini%3a%2f%2fgemi.dev%2f"; do
        # Give a freshly started process time to begin accepting TLS.
        for attempt in 1 2 3 4; do
            status=$(/usr/bin/perl -MIPC::Open2 -e '
                my $url = shift;
                my $pid = open2(my $reply, my $request, @ARGV);
                $SIG{ALRM} = sub { kill "TERM", $pid; waitpid $pid, 0; exit 1; };
                alarm 10;
                print {$request} "$url\r\n";
                close $request;
                my $line = <$reply>;
                kill "TERM", $pid;
                waitpid $pid, 0;
                if (defined $line) {
                    $line =~ s/[\r\n]+\z//;
                    print $line;
                }
            ' "$url" /usr/bin/openssl s_client -quiet -connect "127.0.0.1:$port" \
                -servername "$host" 2>/dev/null) || status=
            [ -z "$status" ] || break
            if [ "$attempt" -lt 4 ]; then sleep 1; fi
        done
        case "$status" in
            '20 text/gemini'|'20 text/gemini;'*) echo "$url returned $status" ;;
            *) echo "$url returned ${status:-no response}" >&2; return 1 ;;
        esac
    done
}

rollback() {
    previous=$(sed -n '1p' "$pending")
    failed=$(sed -n '2p' "$pending")
    is_release "$failed" || return 1
    if [ -n "$previous" ] && [ "$previous" != "$root" ]; then
        is_release "$previous" || return 1
    fi
    test "$previous" != "$failed" || return 1
    if [ -n "$previous" ] && [ "$(readlink "$current" || true)" = "$previous" ] &&
        /bin/launchctl print "$job" 2>/dev/null | grep -q 'state = running' && smoke_test; then
        rm -f "$pending" && rm -rf -- "$failed"
        return
    fi
    echo 'Rolling back to the previous Kennedy release' >&2
    stop_kennedy || return 1
    point_to "$previous" || return 1
    if [ -n "$previous" ]; then
        start_kennedy && smoke_test || return 1
    else
        sudo -n /bin/launchctl disable "$job" || return 1
    fi
    rm -f "$pending" && rm -rf -- "$failed"
}

recover_pending() {
    if [ -f "$pending" ]; then
        rollback >&2 || { echo "Rollback is still pending at $pending." >&2; return 1; }
    fi
}

prepare() {
    recover_pending
    candidate=$(mktemp -d "$releases/release.XXXXXX")
    trap 'rm -rf -- "$candidate"' 0
    trap 'exit 1' HUP INT TERM
    chmod 750 "$candidate"
    device=$(stat -f %d "$candidate")
    for dir in bin config certs public_root; do
        mkdir "$candidate/$dir"
        if [ -d "$current/$dir" ]; then
            test "$(stat -f %d "$current/$dir/.")" = "$device"
            /bin/cp -cRp "$current/$dir/." "$candidate/$dir/"
        fi
        chmod 750 "$candidate/$dir"
    done
    mkdir "$candidate/crawl-data"
    if [ -d "$current/crawl-data" ]; then
        test "$(stat -f %d "$current/crawl-data/.")" = "$device"
        # Seed only the published database files and packs. SQLite sidecars stay out.
        for entry in doc-index.db archive.db search-stats.json archive-stats.json Packs; do
            if [ -e "$current/crawl-data/$entry" ]; then
                /bin/cp -cRp "$current/crawl-data/$entry" "$candidate/crawl-data/"
            fi
        done
    fi
    chmod 770 "$candidate/crawl-data"
    trap - 0 HUP INT TERM
    printf '%s\n' "$candidate"
}

verify_candidate() {
    config=$candidate/config/server.json
    test -x "$candidate/bin/kennedy-server/Kennedy.Server"
    test -s "$candidate/public_root/index.gmi"
    for file in doc-index.db archive.db archive-stats.json search-stats.json; do
        test -s "$candidate/crawl-data/$file"
    done
    test -d "$candidate/crawl-data/Packs"
    test "$(plutil -extract Settings.DataRoot raw "$config")" = "$candidate/crawl-data/"
    test "$(plutil -extract Settings.PublicRoot raw "$config")" = "$candidate/public_root/"
    cert=$(plutil -extract Settings.CertificateFile raw "$config")
    key=$(plutil -extract Settings.KeyFile raw "$config")
    test "${cert%/*}" = "$candidate/certs"
    test "${key%/*}" = "$candidate/certs"
    cert_public=$(/usr/bin/openssl x509 -in "$cert" -noout -pubkey)
    key_public=$(/usr/bin/openssl pkey -in "$key" -pubout)
    test -n "$cert_public" && test "$cert_public" = "$key_public"
}

retire_previous() {
    if is_release "$previous"; then
        rm -rf -- "$previous"
    elif [ "$previous" = "$root" ] &&
        [ "$(readlink "$root/crawl-data" || true)" = "$root/data/current" ]; then
        # Retire the migrated data from the old flat layout after the new service passes.
        legacy=$(readlink "$root/data/current" || true)
        case "$legacy" in
            */*) return 0 ;;
            snapshot.*) rm -rf -- "$root/data/$legacy" && rm -f "$root/data/current" ;;
        esac
    fi
}

activate() {
    candidate=$1
    is_release "$candidate"
    recover_pending
    previous=$(readlink "$current" || true)
    if [ -n "$previous" ] && [ "$previous" != "$root" ]; then is_release "$previous"; fi
    test "$previous" != "$candidate"

    cleanup() {
        result=$?
        trap - 0 HUP INT TERM
        if [ "$result" -ne 0 ]; then
            if [ -f "$pending" ]; then
                rollback || echo "Rollback is still pending at $pending." >&2
            elif [ "$(readlink "$current" || true)" != "$candidate" ]; then
                rm -rf -- "$candidate"
            fi
        fi
        exit "$result"
    }
    trap cleanup 0
    trap 'exit 1' HUP INT TERM

    verify_candidate
    printf '%s\n%s\n' "$previous" "$candidate" > "$control/.pending"
    mv -f "$control/.pending" "$pending"

    echo 'Switching Kennedy to the staged release'
    stop_kennedy
    point_to "$candidate"
    start_kennedy
    smoke_test

    rm -f "$pending"
    trap - 0 HUP INT TERM
    retire_previous
    echo "Kennedy is serving ${candidate##*/}"
}

case "${1:-}" in
    prepare) prepare ;;
    recover) recover_pending ;;
    activate) activate "${2:?Expected a staged release path.}" ;;
    *) exit 1 ;;
esac
