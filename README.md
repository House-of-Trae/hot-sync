# HoT Sync

The PrivateNexus companion app (Flutter, Android first). Scope: `/root/hot/docs/HoT_Sync_App_Scope.md`.

**Phase 0 (0.1.0, 2026-11-27):** Keycloak sign-in (public PKCE client `hot-sync`, realm privatenexus, offline_access),
device registration with PrivateNexus (`/api/mobile/devices/register`), fingerprint/screen-lock unlock, read-only Home
(`/api/mobile/summary`: alerts, services, backups, signals). Brand: PN-6 (`/root/design/brand-2026-11`).

## Build (Gateway)
Image `hot/hot-sync-build:3.41.9` (`tools/fdroid-image/Dockerfile`: Flutter 3.41.9 + fdroidserver 2.4.5).
Release signing key: `/root/.hot-sync-build/release.jks` (+ `.pass`), vault "HoT Sync — Android release signing key".
Container capped at 3 GB (`--memory=3g`); Gradle settings in `android/gradle.properties` keep it small.
`tools/release.sh` builds, signs, updates the F-Droid repo and publishes it.

## Distribution
Self-hosted F-Droid repo, **Tailscale-only**: https://fdroid.privatenexus.net/repo (Gateway Caddy, `/srv/fdroid`).
Repo signing key: `/root/.hot-sync-build/fdroid/` (vault "HoT Sync — F-Droid repo signing key").

## Licence
Not decided -- with PrivateNexus licensing (CE AGPL-3.0 / Pro ELv2) after incorporation + solicitor review. Not public.
