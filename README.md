# SiteStamp

GPS + timestamp + note camera that burns proof of where and when onto every photo.
Package: `com.grvthakur.sitestamp` (Flutter, Android).

## What it does
- Stamps date/time, GPS, altitude, accuracy, address and a note on each photo.
- Flags fake GPS, a wrong phone clock (prints GPS time instead) and photos taken away from a job site.
- Photo ID + SHA-256 fingerprint per photo; PDF/CSV export; projects, checklists, annotations (Pro).
- No background location. Photos stay on the device.

## Build
`flutter pub get && flutter test && flutter build apk --debug`
Release: see `docs/RELEASE.md`. Before publishing: `docs/LAUNCH_CHECKLIST.md`.

## Docs
`docs/MVP_SPEC.md`, `docs/ROADMAP.md`, `docs/TESTING.md`, `docs/CHANGELOG.md`, `docs/TEAMS_PLAN.md`.

SiteStamp flags problems; it is not a tamper-proof or legally certified record.
