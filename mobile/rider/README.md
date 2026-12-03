# Shopping Agent Rider

A native Expo / React Native workspace for iPhone and Android. Riders sign in
with their verified phone, apply and check approval status, receive nearby
shopping offers, collect items, request substitutions, submit counter totals,
complete deliveries and review job history without opening a webpage.
The app retains the existing green, navy and neutral palette.

Foreground offers use sound and haptics. An installed development build supports
explicit background location sharing during an active delivery; Expo Go remains
foreground-only. APNs/FCM push notifications and in-app payments are not enabled.

## Start the app

Use Node 22.13+ (22.x), 24.3+ (24.x), or a current supported LTS. Node 23 is not
supported by Expo SDK 58. In this directory:

```sh
npm ci
npm run ios
# Later, restart the development-client bundler with:
npm start -- --dev-client
```

`npm run ios` builds and installs the native development client. Xcode and a
current CocoaPods version are required; CocoaPods 1.11 cannot build these native
dependencies. You can still run `npx expo start --go` with a compatible Expo Go installation for foreground-only testing. Match its SDK to this
project (SDK 58). Expo's current physical-iPhone setup can require a signed Expo
Go build: https://docs.expo.dev/get-started/set-up-your-environment/?device=physical&platform=ios
If your installed Expo Go cannot open SDK 58, use the Xcode development build
below instead of installing untrusted app files. Foreground alerts need no push
credentials or paid Apple membership when using local personal-team signing.

With full Xcode installed and an iOS simulator runtime downloaded, `npm run ios`
opens the simulator. Apple's Command Line Tools alone do not include `simctl`.
For a connected physical iPhone, enable Developer Mode and run:

```sh
npm run ios:device
```

Use your own Apple account/team for local signing. Apple documents personal-team testing here:
https://developer.apple.com/help/account/basics/about-your-developer-account/
 A paid Apple Developer
membership is needed later for normal distribution and background push setup.
Native signing and installing on a device are manual steps.

## Connect your rider

1. Deploy the updated backend before connecting the new app. No new database
   migration is required for the native workspace endpoints.
2. Enter your phone number in the app and verify the six-digit code. SMS must be
   configured on the backend. Local development sends codes to `/dev/mailbox`;
   the production app never exposes development codes.
3. Submit your rider application in the app. An administrator approves it in
   `/admin/users`. The app checks approval status and opens the workspace when
   approved. It cannot grant its own rider role. Use the phone already linked to
   your customer account to keep the same identity.
4. Existing one-time app codes remain supported under **Connection options**.
   This is an optional compatibility path for existing Google-only accounts,
   not a browser redirect from the app. Native Google authentication is not added.
5. **Overview** manages availability and incoming offers. **My jobs** includes the
   pickup, customer details, shopping checklist, item replacement/removal requests,
   counter approval, delivery tracking and completion. **History** shows the latest
   50 delivered/cancelled jobs. **Account** includes location information, an alert
   test and sign out. Pull down to refresh jobs or history.
6. Go available and allow precise location. Keep the app open for offers. A fresh
   location within 5 km of a verified pickup branch is required. Acceptance is
   atomic and customer details are only returned for jobs assigned to this rider.
7. Start shopping, mark each purchased item collected and request customer approval
   for any change. Counter totals are computed on the server. Customer approval
   and an explicit purchase confirmation are required before starting delivery.
   Confirm receipt only after handing the groceries to the customer.

The app uses native screens throughout, with no `Linking.openURL` or embedded
web dashboard. The responsive web rider workspace remains available for desktop
use. Deploy both the API and UI changes together; the older backend cannot serve
native job actions or phone onboarding.

Locking the phone or switching apps sets the rider offline on a best-effort
request. Reopening requires **Go available** again. A lost connection/force quit
can prevent that request; the server's two-minute location freshness limit is
the fallback. Foreground mode cannot guarantee delivery of every offer while
inactive. An expired or declined offer advances to the next eligible rider;
when all candidates have been attempted, operations must inspect the order.

Availability belongs to the rider, so opening or signing out of the mobile app
also changes availability on the existing web rider board. Use one active device
for this checkpoint.

Phone sign-in or code exchange gives this device a random 30-day session, stored with Expo
SecureStore. Only credential hashes are stored server-side. Logout revokes the
session and sets the rider offline; it requires connectivity. Approval is
checked on every API call and every dispatch allocation. Tokens are never put
in URLs. No customer delivery address or phone is sent with unaccepted offers.

## Local server from a phone

The phone cannot use the Mac's `localhost`. Prefer the deployed HTTPS server.
For development, set `MOBILE_LAN=true mix phx.server` on the Mac and enter its
private LAN address, for example `http://192.168.1.5:4000`, in the app's server
field. Both devices must be on the same trusted network. That flag exposes only
the development server on the LAN; without it Phoenix stays on loopback.
Google Cloud must allow the corresponding callback if you use a LAN URL for
Google sign-in; use phone sign-in locally or the deployed HTTPS site instead.
Never put keys in `EXPO_PUBLIC_*`. `EXPO_PUBLIC_API_URL` may contain only the
public server origin. Set the same server in both the app and sign-in browser.

## Checks

```sh
npm run typecheck
npm test
npx expo export --platform ios --platform android
```

Backend: `mix test test/deal_agent_web/rider_mobile_test.exs` covers approval,
code replacement/replay/expiry, session expiry/revocation, and a full synthetic
nearby-order offer/acceptance flow. Existing dispatch tests cover outside-radius,
busy and stale-location exclusions. These checks do not prove that an actual
phone speaker, GPS permission dialog or Apple signing works; verify on a device.

## Customer live arrival updates

For an active **Out for delivery** job, choose **Enable live delivery tracking**.
The development build requests background/Always location access and keeps
updating the customer while the rider switches apps or locks the phone. Turning
off availability affects new shopping offers, not an active delivery's tracking.
**Stop sharing delivery location** and logout stop the OS task. The server also
rejects updates after delivery ends or the rider loses access.

Expo Go can share only while open. Background location requires rebuilding the
native development client; it cannot be enabled with a JavaScript refresh alone.
Force-quitting can stop OS updates until reopening. The customer sees a saved
delivery point, live distance/ETA changes on new fixes, and a reconnecting state
if GPS expires. No traffic or road-route accuracy is claimed.

See [delivery tracking](../../docs/delivery-tracking.md) for build, permissions,
privacy scope and freshness checks. New tracking API code must be deployed before
connecting this build to Render.

### Xcode 26.3 / Expo SDK 58 build compatibility

`npm install` and `npm ci` run `patch-package` to apply the checked-in
`expo-modules-jsi` 58.0.24 patch. It fixes Swift's `sending 'slot' risks causing
data races` error by passing an integer address into the synchronous JavaScript
actor closure and reconstructing the pointer there. The temporary allocation and
its cleanup stay outside the closure.

This tracks https://github.com/expo/expo/issues/52754. When upgrading Expo,
check whether upstream fixes the issue and remove the patch when it is no longer
needed. Do not disable Swift concurrency checks to work around this error.
