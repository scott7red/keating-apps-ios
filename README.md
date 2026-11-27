# iPhone builds for the App Store

One shared iPhone shell (Capacitor, in `native/`) turns each of 10 web apps into an iPhone app: the four industry exam apps (Real Estate, Insurance, Contractor, Pilot & Drone), which are paid downloads with every exam included and sell nothing inside the app; the five tool apps (TidyQuote, ShiftLedger, FirstSip, MinuteBank, BRRR), which are free downloads with a paid plan sold through in-app purchases; and FoundLocal, a free tool app with nothing to buy. The 25 single-exam apps stay on the web only. GitHub's Macs build them and upload them to App Store Connect, so no Mac is needed. This is the same method Plumbline and Rule Breaker Chessboard use, with the same App Store Connect API key.

Each app is bundled whole inside its iPhone app and works offline. Nothing is loaded from the web, and no server is involved.

## What is here

- **`apps.json`**: one entry per app:
  - the App Store name;
  - the home-screen name;
  - the bundle ID and the SKU. Tool apps use `com.keatingkonsultancy.<app>`, except FirstSip: its first App Store Connect record could not be restored, so since November 2026 it is the new record "FirstSip: GLP-1 Pill Timer" with bundle ID `com.keatingapps.firstsip` (set in `TOOLS` in `tools/collect.mjs`; its product IDs start with it). The exam apps keep bundle IDs registered earlier (`EXAM_APPS`);
  - the launch-screen color;
  - the permission texts Apple requires (TidyQuote: camera and photos; BRRR: location);
  - the submission wave (see `app-store/README.md`).
- **`apps/<id>/`**: the built web app (`www/`), the 1024 icon and the launch screen.
- **`native/`**: the shared Xcode project. `tools/prepare.mjs <id>` turns it into one app on the build machine. It sets the name, bundle ID, icon, launch screen and permissions, and makes the app iPhone-only, portrait-only and iOS 16 or later.
  - It includes two official Capacitor plugins, `@capacitor/filesystem` and `@capacitor/share`, because the iPhone web view cannot save downloads or share files. Each app's `src/lib/files.ts` uses them at run time through `window.Capacitor.Plugins`: it writes an export (PDF, CSV, backup, .ics) to the app's cache and opens the iOS share sheet with it.
  - It also includes `@capgo/native-purchases` (open source, MPL-2.0, StoreKit 2) for the five tool apps' in-app purchases (a monthly and/or yearly subscription and a lifetime purchase per app). Each tool app reaches it the same way, as `window.Capacitor.Plugins.NativePurchases` (see the app's `src/lib/iap.ts`). StoreKit 2 verifies each transaction's signature on the device; the app unlocks its paid plan only from `Transaction.currentEntitlements`. No server, no RevenueCat, no account.
  - The four exam apps do not link the purchase plugin: they are paid downloads with every exam included, and the exam engine has no purchase code. `tools/collect.mjs` gives them only the share and file plugins and stops if one would get the purchase plugin.
  - In-App Purchase needs no entitlement key and no Info.plist entry: it is on by default for every explicit App ID, and the automatic signing in the workflow keeps it. Each product must exist in App Store Connect (see `app-store/iap-products.json`; the exam apps' 22 old products are listed there under `retiredExamProducts`, to be kept off sale, and the 3 products of FirstSip's old record under `retiredProducts`), and the first ones must be submitted for review together with an app version.
  - The purchase plugin uses no UserDefaults and no other required-reason API, and ships no privacy manifest of its own, so `PrivacyInfo.xcprivacy` needs no new entry.
  - `@capacitor/local-notifications` lets FirstSip (the 30-minute wait) and MinuteBank (the 5-minute warning and "Time's up") have iOS show a notification when a timer ends, even with the app closed. Each app reaches it as `window.Capacitor.Plugins.LocalNotifications` (see the app's `src/lib/notices.ts`), asks for permission only when a timer is first started, and works as before if it is refused. Notifications are made on the phone; nothing is sent anywhere and no push entitlement is needed.
  - `@capacitor/geolocation` gives BRRR's Markets "Near me" iOS's own location prompt (`window.Capacitor.Plugins.Geolocation`, see `brrr/src/lib/location.ts`), so the web view's second "localhost would like to use your location" prompt never shows. The usage text comes from `NSLocationWhenInUseUsageDescription` in `apps.json`.
  - Neither plugin (nor `IONGeolocationLib`, which the geolocation plugin pulls in through Swift Package Manager) uses UserDefaults or another required-reason API, so `PrivacyInfo.xcprivacy` needs no new entry for them.
  - `npx cap sync ios` lists the plugins in `ios/App/CapApp-SPM/Package.swift`. The workflow runs it on every build, and the committed copy matches.
  - `ios/App/App/PrivacyInfo.xcprivacy` declares the file-timestamp reason (C617.1) that Apple requires for the Filesystem plugin.
- **`.github/workflows/iphone-build.yml`**: the build.

## Updating the apps

1. Build the web apps: in `exam-prep`, `npm run build:all`; in each tool folder, `npm run build`. (Dropbox can lock `dist/` while Vite empties it: then run `npm run typecheck` and `npm test`, build with `npx vite build --outDir <a folder outside Dropbox> --emptyOutDir`, and copy that folder's contents into `dist/`.)
2. `node tools/collect.mjs` copies the builds, icons and launch screens in here and rewrites `apps.json`. The four exam apps and their bundle IDs (registered earlier for single-exam apps) are listed in `EXAM_APPS` at the top of the script.
3. Commit and push.
4. Run the workflow.

## Running a build

On GitHub, go to Actions > "iPhone builds" > "Run workflow". Type the apps to build: ids separated by commas, or `wave1`, `wave2`, `wave3` or `all`. `wave1` is the 4 exam apps and the first 5 tool apps; `wave2` is FoundLocal; `all` is all 10.

For each app, the build:
- registers the bundle ID if needed;
- builds and signs the app;
- uploads it to App Store Connect, where it appears under TestFlight a few minutes later.

The build number is the run number.

## One-time setup

1. **The key.** Add the repository secret `ASC_KEY_P8` (Settings > Secrets and variables > Actions). Paste in the whole .p8 file of the "GitHub build admin" key, the same one the Plumbline repository uses.
2. **The app records.** Each app must exist in App Store Connect before its first upload, because Apple's API cannot create apps. In App Store Connect, go to Apps > + > New App, and use the name, bundle ID and SKU from `apps.json`. If one is missing, the build stops early and says which.
