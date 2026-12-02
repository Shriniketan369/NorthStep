# NorthStep for Android

The app itself is `../index.html`. This folder wraps it in a native Android shell (Capacitor) so it can be installed as an APK.

## Get an APK (no Android Studio needed)
1. On GitHub: **Settings > Secrets and variables > Actions > Variables > New repository variable**
   Name `NS_SITE_URL`, value = the live web address of NorthStep, e.g. `https://your-site.example/`
2. **Actions > Build Android APK > Run workflow.**
3. When it finishes, open the run and download **NorthStep-beta-apk** (a zip holding `NorthStep-beta.apk`).
4. Send the APK to a phone, open it, and allow "install from this source" when Android asks.

## Build on your own computer
Needs Node 24+, JDK 21 and the Android SDK.
```
cd android-app
npm ci
NS_SITE_URL=https://your-site.example/ npm run apk
```
Output: `android/app/build/outputs/apk/debug/app-debug.apk`

## Notes
- `NS_SITE_URL` is needed because sign-up confirmation, password-reset and share links must open the real website, not the app's internal address.
- This is a **debug** build for beta testers. A Play Store release needs a signed `.aab` and a permanent app id; `com.northstep.app` cannot be changed after the first upload.
- Edit `../index.html` as usual. The workflow copies it into the app each time it runs.
