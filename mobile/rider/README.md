# Shopping Agent Rider — foreground offer checkpoint

One Expo / React Native app for iPhone and Android. It uses the existing customer
Google/phone identity and rider approval workflow. No Google client secret is
bundled in the app. This checkpoint polls for offers while the app is open,
plays a bundled alert sound and vibrates for each new unexpired offer. It does
not send APNs/FCM notifications or run location tracking in the background.

## Start the app

Use Node 22.13+ (22.x), 24.3+ (24.x), or a current supported LTS. Node 23 is not
supported by Expo SDK 58. In this directory:

```sh
npm ci
npm start
```

Open the project using a compatible Expo Go installation. Match its SDK to this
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

## Customer arrival countdowns

For an active **Out for delivery** job, choose **Share delivery location** to
provide the customer with a distance-based arrival estimate while the app stays
open. This works even when you are offline for new shopping offers. Stop sharing
or background the app to stop delivery updates. Dispatch GPS alone does not
enable customer tracking. The customer must first confirm their delivery point.
See [delivery tracking](../../docs/delivery-tracking.md) for the estimate model,
stale-location behavior and the matching web-dashboard controls.
