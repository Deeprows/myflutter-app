# Free & Premium (Paystack online checkout + manual payment)

On start the app shows a plans page.

* **Free** - browse the movie catalogue and watch up to **3 distinct movie or
  series titles**. After the third title, Play, Alternate player and Download
  actions open the Premium upgrade gate. Smart Decoder is Premium-only.
* **Premium** - the existing duration plans: 7 days ₦700, 14 days ₦1,200,
  30 days ₦2,000, 60 days ₦3,600, 90 days ₦5,000, 180 days ₦9,000 and
  365 days ₦16,000 by default. Prices can be changed with the Worker's
  AD_PLANS setting. People outside Nigeria see an estimate in their own
  currency; the actual OPay transfer remains in naira, while USDT payers send
  the equivalent amount on TRC20.
* **Manual payment** - users choose OPay or USDT TRC20, send the amount, then
  attach their receipt in WhatsApp. The message includes their account/device
  ID and selected plan. After confirming the receipt, the admin grants the exact number of days selected in the plan dropdown from
  /sub/admin. The grant now issues
  the Premium Decoder number in the admin confirmation, which users can enter
  on the EXE / Android TV. The helpline is **+234 704 162 9630**.
* **Paystack online payment** - users select the same 7, 14, 30, 60, 90,
  180 or 365-day plan, then pay securely by card, bank transfer or USSD.
  The Worker initializes the transaction in NGN, verifies it directly with
  Paystack, and credits exactly the selected duration once. The app checks
  the returned reference even if the checkout window is closed.

Premium people skip the plans page and go straight into the app.

## How it works

```
App -> Paystack /sub/start -> hosted checkout -> /sub/verify + webhook -> D1 Premium
App -> WhatsApp receipt + account ID -> admin /sub/admin grant -> D1 Premium
EXE / Android TV -> WhatsApp receipt + device ID -> admin /sub/admin grant
Admin grant / verified Paystack payment -> server-issued Decoder number -> /receiver/decoder/validate
Movie actions -> /sub/movie-access or /receiver/movie-access -> D1 trial usage
Paystack /sub/start and /sub/verify remain dormant until checkout is configured.
```

The app and receiver load the same duration-based Premium prices and local
currency estimates from /sub/ad-plans. Manual payment remains available with
OPay and USDT TRC20. Paystack checkout is charged in NGN using the selected
duration's server-side price; the local-currency amount is an estimate only.
Renewals stack on the remaining Premium time. The app's checkout screen is
enabled once the Worker secret is configured and the Worker code is deployed.

## Paystack test-mode setup

The Paystack checkout code is in the Worker and the app. To activate test
payments without exposing credentials:

1. In the Paystack Dashboard, switch to **Test Mode** and copy the **Test
   Secret Key**. It must start with `sk_test_`.
2. In Cloudflare, open Workers & Pages > `deeprowss-feed` > Settings >
   Variables and Secrets. Add `PAYSTACK_SECRET_KEY` as a **Secret** using
   that test secret key. Never add it to GitHub, Flutter assets, or
   `api_endpoints.json`.
3. Keep the existing D1 binding named `DB`. The Worker health endpoint must
   report `subscriptions:true`, `paystack:true` and
   `paystack_webhook:true`.
4. Deploy the latest `cloudflare/worker.js` to `deeprowss-feed`. GitHub
   commits do not automatically deploy this Worker.
5. In Paystack Test Mode > Developers > API Configuration / Webhooks, set the
   webhook URL to
   `https://deeprowss-feed.deeprows.workers.dev/sub/webhook`.
6. Generate a Test Mode webhook signing secret (`whsec_...`) and add it in
   Cloudflare as the optional `PAYSTACK_WEBHOOK_SECRET` secret. The Worker
   also supports the legacy `x-paystack-signature` while that header is sent.
7. Open the app, sign in with Google, choose one of the seven durations, and
   tap **Pay securely with Paystack**. Use Paystack's test payment details;
   no real money moves in Test Mode. Confirm that the Worker health check is
   green and the app shows Premium only after server verification.

For a successful test card, Paystack currently documents
`4084 0840 8408 4081`, CVV `408`, and any future expiry date. Use only in
Test Mode. See [Paystack test payments](https://paystack.com/docs/v2/developer-tools/integration/test-payments/).

The test and live keys and webhook signing secrets are different. Do not switch
to live mode until test checkout, verification, webhook delivery, and Premium
activation have all been confirmed.

## Manual payment setup (Paystack is not required)

1. In Cloudflare, open the existing `deeprowss-feed` Worker and make sure its
   D1 database binding is named exactly `DB`. The subscription tables create
   themselves when the Worker is first used.
2. Add an `ADMIN_TOKEN` secret (or use the existing `STATS_TOKEN`) so only
   you can grant or revoke Premium.
3. Deploy the latest `cloudflare/worker.js` from this repository.
4. Open `https://deeprowss-feed.deeprows.workers.dev/health`. The
   `subscriptions` field should be `true`; `paystack` may remain `false`.
5. Check the shared price list at
   `https://deeprowss-feed.deeprows.workers.dev/sub/ad-plans?cur=EGP`
   (change EGP to the currency you want to inspect).
6. Keep OPay and USDT TRC20 details in
   `assets/data/payment_accounts.json`. The app and receiver load that same
   file, so edits there sync to the interfaces.

After confirming a receipt, open
`https://deeprowss-feed.deeprows.workers.dev/sub/admin?token=<ADMIN_TOKEN>`.
Paste the ID from the customer's WhatsApp message, enter the selected plan's
exact number of days, and press **Grant Premium + generate Decoder number**. The admin confirmation
shows the new 10-digit Decoder number. The customer can also tap **Check
Premium activation** in the app or receiver after the grant.

Use **Grant Premium to an ID** for movie / Smart Decoder Premium. The separate
**Legacy ad-free tokens** section is only for the older phone ad-removal token
flow; do not use it to activate Premium or Smart Decoder.

## Settings in the app (`lib/config.dart`)

| Setting                 | Meaning                                                    |
|-------------------------|------------------------------------------------------------|
| `plansEnabled`          | false = no plans page and no ads for anyone                |
| `showPlansEveryStart`   | true: plans page on every launch for non-premium people    |
| `adIntervalMinutes`     | minutes of use between support pages (15)                  |
| `adRetryMinutes`        | if the support page can't load, ask again after this many  |
| `supportUrl`            | the ad / smart link (empty = no ads)                       |
| `whatsappUrl`           | manual-payment chat (empty = "coming soon" message)        |
| `supportOnCardTap`      | the old tap-a-card trigger; **off**                        |

## Good to know

* App Premium is tied to the signed-in Gmail account. Receiver-only checkout
  is tied to that EXE / Android TV receiver's device ID. Keep the device ID
  when contacting the WhatsApp helpline or requesting manual activation.
* A Premium Decoder number is generated by the Worker and tied to the
  subscription owner. It can be paired with a maximum of **two devices**;
  a third device is rejected. Do not share the number publicly. Contact Admin
  on WhatsApp if more than two devices are needed.
* A renewal or top-up is added to the existing subscription expiry. In
  /sub/admin, enter either the owner's account/install ID or their current
  10-digit Decoder number to add days. If the subscription is still active,
  the same Decoder number remains valid and its expiry is extended. After
  expiry, a fresh Decoder number is issued.
* The ad clock counts only time the app is open on screen, and keeps counting
  across launches. It pauses on the plans / payment pages.
* Auto-renew works for cards only (Paystack limitation). Bank-transfer and
  USSD payers pay again each month. To stop an auto-renewing customer, use
  Paystack > Customers > Subscriptions.
* Exchange rates come from a free public API and are cached for 6 hours. If
  it is down, the naira price is shown alone.
* Tests: `node --no-warnings cloudflare/subscription.test.mjs` (Node 22+).
* If you ever publish on Google Play: Play requires Google Play Billing for
  digital subscriptions, so Paystack is fine for your own APK / GitHub
  downloads but not for a Play Store release.


## Premium lifecycle notifications

After a verified Paystack payment or a successful manual admin grant, the
Worker sends a best-effort push notification to the customer's registered
Deeprowss devices. The message confirms activation even if Decoder-number
creation needs to be retried. When an admin stops or revokes a subscription,
the Worker sends a separate Premium-ended notification.

For delivery, the customer must have signed in to the Deeprowss app, allowed
notifications, and registered an active FCM device token. The Worker needs
the `FIREBASE_SERVICE_ACCOUNT` secret containing the Firebase service-account
JSON. Push delivery is best-effort: entitlement changes are saved in D1 first
and are never rolled back if Firebase is unavailable.

The Worker remains the source of truth. Revocation and expiry are enforced
when the app refreshes subscription status or requests protected access; a
push message is informational and never grants Premium. This means an offline
device may receive the message later or not at all, but it cannot keep using
server-protected Premium features after the entitlement has ended.

## Receiver / EXE / Android TV Premium gate

The hosted receiver page (used by the website, Windows EXE and Android TV app)
allows three distinct movie/series titles per visitor. The Play, Alternate
player and Download buttons all check the same server-side allowance. The
count is stored in D1, not only in browser storage.

Visitors without the Deeprowss App can open **Subscription** on the receiver
home screen, pay by Paystack using their e-mail, and receive a Decoder number
for that receiver. App subscribers get their Decoder number from Smart
Decoder in the app and enter it on the receiver home screen. The number is
checked against the subscription expiry every time access is validated.

The Worker creates these tables automatically in the existing `DB` D1
binding: `decoder_codes` and `movie_trials`. New Worker routes:

- `POST /receiver/sub/start`, `GET /receiver/sub/verify`, `GET /receiver/sub/status`
- `POST /receiver/decoder/issue`, `POST /receiver/decoder/validate`
- `POST /receiver/movie-access`
- `POST /sub/decoder/issue`, `POST /sub/movie-access` (signed-in app account),
  and `POST /sub/movie-access-guest` (app guest install ID)

**Deploy the updated `cloudflare/worker.js` to the existing Worker** before
expecting the new gate or Decoder numbers to work. The receiver page and app
source are separate deployments; GitHub Actions builds the app/EXE and
publishes the receiver files, but it does not deploy the Cloudflare Worker.
