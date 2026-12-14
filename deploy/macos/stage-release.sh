#!/bin/sh
set -eu
umask 077

server=$1
build=$2
inputs=$3
data=$inputs/crawl-data
script_dir=${0%/*}
for name in doc-index.db archive.db search-stats.json archive-stats.json; do
    if [ ! -s "$data/$name" ]; then echo "Missing $data/$name" >&2; exit 1; fi
done
if [ ! -d "$data/Packs" ]; then echo "Missing $data/Packs" >&2; exit 1; fi
for db in doc-index.db archive.db; do
    if [ -s "$data/$db-wal" ] || [ -s "$data/$db-journal" ]; then
        echo "Finish the local indexer and checkpoint $data/$db first." >&2
        exit 1
    fi
done

echo "Preparing a release on $server"
lock=/var/kennedy/deploy/cutover.lock
candidate=$(ssh "$server" "test -w /var/kennedy/releases || { echo 'Run make create first.' >&2; exit 1; }; /usr/bin/lockf -k -t 0 '$lock' /bin/sh -s prepare" < "$script_dir/deploy.sh")
case "$candidate" in
    /var/kennedy/releases/release.[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9]) ;;
    *) echo 'Invalid release path returned by the server.' >&2; exit 1 ;;
esac
handed_off=0
cleanup() {
    if [ "$handed_off" -eq 0 ]; then ssh "$server" "rm -rf -- '$candidate'"; fi
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

mkdir "$build/config" "$build/certs"
config=$build/config/server.json
cp "$inputs/config/server-prod.json" "$config"
for setting in CertificateFile KeyFile; do
    path=$(/usr/bin/plutil -extract "Settings.$setting" raw "$config")
    name=${path##*/}
    cp "$inputs/certs/$name" "$build/certs/$name"
    /usr/bin/plutil -replace "Settings.$setting" -string "$candidate/certs/$name" "$config"
done
/usr/bin/plutil -replace Settings.PublicRoot -string "$candidate/public_root/" "$config"
/usr/bin/plutil -replace Settings.DataRoot -string "$candidate/crawl-data/" "$config"
/usr/bin/plutil -convert json "$config"

echo "Uploading binary, config, certificates, and capsule files"
rsync -rltp --delete --chmod=D750,Fu=rwX,Fg=rX,Fo= "$build/bin/" "$server:$candidate/bin/kennedy-server/"
rsync -rltp --delete --ignore-times --chmod=D750,F640 "$build/config/" "$server:$candidate/config/"
rsync -rltp --delete --ignore-times --chmod=D750,F640 "$build/certs/" "$server:$candidate/certs/"
rsync -rltp --delete --exclude=.DS_Store --chmod=D750,F640 public_root/ "$server:$candidate/public_root/"
rsync -ltp --chmod=F750 "$script_dir/deploy.sh" "$server:$candidate/"

echo "Syncing Kennedy search and archive data"
rsync -rltph --inplace --info=progress2 --no-inc-recursive --delete \
    --chmod=D770,F660 --exclude=.DS_Store \
    --include=/doc-index.db --include=/archive.db --include=/search-stats.json \
    --include=/archive-stats.json --include='/Packs/***' --exclude='*' \
    "$data/" "$server:$candidate/crawl-data/"

handed_off=1
ssh "$server" "/usr/bin/lockf -k -t 0 '$lock' /bin/sh '$candidate/deploy.sh' activate '$candidate'"
