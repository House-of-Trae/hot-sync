#!/bin/bash
# tools/release.sh -- build the signed release APK, add it to the F-Droid repo, publish, tag + push to Forgejo
# (run on the Gateway as root).
# Bump `version:` in pubspec.yaml first (x.y.z+N; N must grow every release).
set -euo pipefail
cd "$(dirname "$0")/.."
B=/root/.hot-sync-build; IMG=hot/hot-sync-build:3.41.9
RUN="docker run --rm --memory=3g --memory-swap=3g -v /root:/w -w /w/hot-sync -v $B:/k:ro -v $B/pub-cache:/root/.pub-cache -v $B/gradle:/root/.gradle $IMG"
code=$(sed -n 's/^version: .*+\([0-9]*\)$/\1/p' pubspec.yaml); name=$(sed -n 's/^version: \([^+]*\)+.*/\1/p' pubspec.yaml)
# Every published APK must match a commit (2026-11-30): commit first, then release.
[ -z "$(git status --porcelain)" ] || { echo "uncommitted changes -- commit them first (git status)"; exit 1; }
git rev-parse -q --verify "refs/tags/v$name" >/dev/null && { echo "tag v$name already exists -- bump version: in pubspec.yaml"; exit 1; }
trap 'rm -f android/key.properties' EXIT
( umask 077; printf 'storeFile=/k/release.jks\nkeyAlias=hotsync\nstorePassword=%s\nkeyPassword=%s\n' "$(cat $B/release.pass)" "$(cat $B/release.pass)" > android/key.properties )
$RUN sh -c 'flutter analyze --no-fatal-infos && flutter test && flutter build apk --release'
cp build/app/outputs/flutter-apk/app-release.apk "$B/fdroid/repo/net.privatenexus.hotsync_${code}.apk"
docker run --rm --memory=2g -v $B/fdroid:/repo -w /repo $IMG sh -c 'export PATH=$PATH:$ANDROID_HOME/build-tools/$(ls $ANDROID_HOME/build-tools | sort -V | tail -1); fdroid update'
rsync -a --delete "$B/fdroid/repo/" /srv/fdroid/repo/
echo "released HoT Sync $name ($code) -> https://fdroid.privatenexus.net/repo"
# Tag the release and push to Forgejo (tristian/HoT-Sync). The APK is already published, so a push failure only warns.
git tag -a "v$name" -m "HoT Sync $name ($code)"
git push -q origin main "v$name" && echo "pushed main + v$name to Forgejo" || echo "WARNING: push to Forgejo failed -- run: git -C /root/hot-sync push origin main --tags"
