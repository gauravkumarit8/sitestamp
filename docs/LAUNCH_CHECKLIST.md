# Launch checklist (do in this order)

Tick each box only after you have actually done it.

## 1. Ads (blocker)
- [ ] Create the app and two ad units (banner, rewarded) in AdMob.
- [ ] Put the real AdMob APP id in `android/app/src/main/AndroidManifest.xml`
      (`com.google.android.gms.ads.APPLICATION_ID`). It is still Google's test id.
- [ ] GitHub > Settings > Secrets and variables > Actions > **Variables**:
      add `ADMOB_BANNER_ID` and `ADMOB_REWARDED_ID`.
- [ ] Until both are set, release builds show NO ads (by design since v1.4.1).

## 2. Real-device testing (blocker)
Use the signed release APK from the Release workflow, not the debug APK.
- [ ] Run every row of `docs/TESTING.md` on at least 6 phones:
      Samsung, Xiaomi/Redmi, Vivo, Oppo/Realme, one low-end (2-3 GB RAM), one Android 9 or 10.
- [ ] Copy results into a table: phone, Android version, pass/fail, notes.
- [ ] Extra checks added by v1.4.1:
  - [ ] Set the phone clock 1 hour wrong with GPS on: photo prints GPS time + warning.
  - [ ] Photo in Google Photos > Info shows the correct capture time and location.
  - [ ] Walk 60 m from where the address was found: photo shows coordinates, not the old address.
  - [ ] Install a fake-GPS app: photo prints "WARNING: mock location detected".
  - [ ] Take 30 photos in a row on the low-end phone: no crash, memory stable.

## 3. Play Console
- [ ] Data safety form: declare Advertising ID / device identifiers (AdMob), approximate
      and precise location (processed on device; shared with ad SDK only as AdMob describes),
      photos stay on the device. Make it match `docs/privacy-policy.md`.
- [ ] Ads declaration = Yes.
- [ ] Store listing keeps the honesty line: "not tamper-proof or legally certified".
- [ ] Closed test with 12 testers for 14 days (`docs/PRODUCTION_ACCESS.md`).

## 4. Before saying "proof" to companies
- [ ] Server timestamp + verification page (`docs/TEAMS_PLAN.md`). Until then say
      "tamper-flagging" (warns about fake GPS, wrong clock, off-site photos).

## 5. Known limits (tell users honestly)
- Mock-location detection works on Android only and can be bypassed on a rooted phone.
- The Photo ID and SHA-256 are stored on the phone; nothing outside the app can verify them yet.
- Portrait only. Photos are 1920 px by default (Large 2400 is Pro).
