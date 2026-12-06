# Deeprowss Google Play build

This branch contains a separate Google Play build configuration. The existing APK workflow on `main` is not changed.

## Build behavior

- Application ID: `com.deeprows.footbolive`
- Output: signed Android App Bundle (`.aab`)
- Target SDK: Android 16 / API 36 for new Play submissions
- Play flavor: `PLAY_STORE_BUILD=true`
- Google Sign-In and Cloudflare/D1 entitlement checks remain enabled.
- Existing active Premium entitlements are checked by the Worker when the user signs in with the same Google account.
- The Play flavor hides in-app plans, external checkout, manual payment/token activation, donation/payment pages, paid post promotion, Bet Hub/bookmaker links, bookmaker odds, AI betting picks and printable bet slips, timed support-page ads, manual promotional popups, APK self-updates and partner APK installation.
- The standard APK build keeps its current behavior because `PLAY_STORE_BUILD` defaults to false.

The workflow only creates an AAB artifact. It does not upload the app to Google Play.

## GitHub Actions settings

The workflow reuses the existing repository secrets/variables:

- Secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`, `GOOGLE_WEB_CLIENT_ID`
- Variables: `FIREBASE_ANDROID_APP_ID`, `FIREBASE_ANDROID_API_KEY`

Optional variables:

- `PLAY_STORE_VERSION_NAME`: defaults to `1.3.13`
- `PLAY_STORE_VERSION_CODE_BASE`: defaults to `1000000`; the workflow adds its run number to this base. Set the base higher than any version code already used in Play Console.

A push to this branch runs the Play AAB workflow. Download the artifact from the completed workflow run.

## Signing and update continuity

The AAB is signed with the same keystore currently used by the APK workflow. Before uploading the first AAB, compare the certificate SHA-1/SHA-256 printed in the workflow log with the signing certificate of the APK already distributed to users.

For existing sideloaded APK users to receive an in-place Play Store update, Google Play App Signing must be configured to use the same original app-signing key that signed those APKs. Merely using that key as an upload key is not enough if Google Play then signs delivered APKs with a different app-signing key. If Play App Signing uses a different app-signing key, the Play version will not update the already-installed APK in place.

After Play App Signing is configured, register the Play app-signing certificate SHA-1 in Firebase/Google OAuth as required for Google Sign-In.

## Before production release

The AAB build alone does not certify Play policy compliance. Account deletion is implemented in this branch, but deploy and test the Worker endpoint before submitting. Before production release, complete the Play Console declarations and checks for user-generated content moderation/reporting/blocking and explicit terms acceptance, Data safety, privacy-policy accessibility, target API requirements, media/storage permissions, ads, age/content ratings, and content rights. Ensure all streams and media are licensed for distribution.

- Deploy the latest `cloudflare/worker.js` from this branch to the existing `deeprowss-feed` Worker before using the public deletion URL. The current setup is manually deployed from the Cloudflare dashboard; this repository does not automatically deploy the Worker. Keep the D1 binding named `DB` and the community media R2 binding `FAN_MEDIA` configured.
- Public account-deletion URL: `https://deeprowss-feed.deeprows.workers.dev/fan/account-deletion`.
- The deletion page uses the Worker's `GOOGLE_WEB_CLIENT_ID` with Google Identity Services. Add `https://deeprowss-feed.deeprows.workers.dev` as an authorized JavaScript origin for that OAuth web client in Google Cloud Console before publishing the web deletion URL.
- In-app deletion is available from the signed-in Fan Profile. It permanently removes Deeprowss account/community data and app-specific subscription/device records linked to the Google account; it does not delete the person's Google Account.
