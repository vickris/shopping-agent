# Shopping Agent Rider — foreground offer checkpoint

One Expo / React Native app for iPhone and Android. It uses the existing customer
Google/phone identity and rider approval workflow. No Google client secret is
bundled in the app. This checkpoint polls for offers while the app is open,
loops the bundled alert sound while an offer is waiting and vibrates for each
new unexpired offer. Ringing stops on response, expiry, going offline or leaving
the app. The alert sound test rings for six seconds. It does
not send APNs/FCM notifications. An installed development build supports explicit
background location sharing for an active delivery; Expo Go remains foreground-only.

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

1. Deploy the backend commit and run `mix ecto.migrate` (Render's existing
   pre-deploy migration command handles this). The currently deployed service
   will not recognize the new app endpoints until it has this code.
2. Open **Sign up / rider application** in the app. Sign in on the website using
   Google or phone, then apply. Existing customer accounts can also be riders.
3. An existing administrator approves the pending application at `/admin/users`.
   The app cannot approve itself or grant a rider role.
4. Return to the app, choose **Get an app sign-in code**, then create a code on
   `/rider/mobile`. Copy it and paste it into the app. Codes expire in five
   minutes, work once, and issuing another replaces the previous code.
5. Connect. The app starts offline. **Go available**, allow precise foreground
   location, and leave the app open. GPS is refreshed approximately every
   25 seconds; fixes worse than 200 m are rejected. The existing server excludes
   positions older than two minutes. The alert button lets you check volume.
6. Create/select a verified physical supermarket pickup branch in `/operations`.
   Place a customer order selecting that branch. An order without a configured
   branch does not enter 5 km matching. The closest available, approved, idle
   rider with a fresh location gets a 30-second offer. Dispatch runs every five
   seconds and the app polls every three seconds, so allow about eight seconds.
7. The app displays the branch, countdown, **Accept shopping offer** and
   **Decline**, with sound and haptics once per offer. Acceptance reserves the
   job atomically. Use **Open rider dashboard** for the existing shopping list,
   customer details and fulfillment controls; browser sign-in may be required.
8. Finish or cancel test orders afterward through the existing operations flow.
   No supermarket purchase or payment is part of this test.

Locking the phone or switching apps sets the rider offline on a best-effort
request. Reopening requires **Go available** again. A lost connection/force quit
can prevent that request; the server's two-minute location freshness limit is
the fallback. Foreground mode cannot guarantee delivery of every offer while
inactive. An expired or declined offer advances to the next eligible rider;
when all candidates have been attempted, operations must inspect the order.

Availability belongs to the rider, so opening or signing out of the mobile app
also changes availability on the existing web rider board. Use one active device
for this checkpoint.

The code exchange gives this device a random 30-day session, stored with Expo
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
