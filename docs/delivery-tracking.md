# Customer delivery arrival estimates

The order tracking page now shows an approximate arrival countdown after the
order enters **Out for delivery**. There is no maps key, third-party route API,
traffic feed, or background push notification in this checkpoint.

## Try it

1. Deploy the commit and run the migration (Render's pre-deploy migration command
   does this). Existing orders can use the feature without being recreated.
2. The customer opens their order tracking page. At the actual delivery address,
   select **I am at the delivery address · use my location** and allow precise
   location. This confirms the destination for this order; it must match the
   written address. Browser location elsewhere must not be used as a substitute
   for the delivery address. If the customer cannot provide a precise location,
   the app shows no ETA rather than inventing one.
3. The rider finishes shopping, submits the counter total, gets customer total
   approval, and starts delivery through the existing workflow.
4. In the installed rider development build, choose **Enable live delivery
   tracking** for the active delivery. Allow precise foreground location and
   background/Always location access. The app can then continue while the phone
   is locked or the rider opens the shopping dashboard. iOS shows its location
   indicator; Android uses an ongoing foreground-service notification.
   Expo Go and web-dashboard sharing remain foreground-only fallbacks.
5. The customer sees approximate straight-line distance, countdown, and last
   rider update. Rider fixes and sharing changes are pushed immediately to the
   connected customer page using authenticated server-side PubSub subscriptions.
   A five-second refresh remains as reconnect fallback; the countdown ticks
   every second. The destination is saved once, with an explicit change action. Customers never receive the rider
   credential or rider coordinates in this UI.

Delivery sharing is separate from availability for new shopping offers.
Backgrounding the development build makes the rider offline for new offers, but
does not stop an explicitly enabled active delivery. On reopening/restarting,
tracking resumes only for the same authenticated account, active order and
stored consent, with background permission still granted. Stopping sharing,
logging out, revocation, or completing the order ends the task. Force-quitting
an app can stop OS location delivery until the app is opened again; do not
promise updates from a terminated app.

The task uploads only the newest accurate fix (maximum 200 m error, no older than
90 seconds), tagged with the acquisition time and active order ID. The server
checks rider ownership, out-for-delivery state, sharing consent and time bounds;
older/out-of-order positions never replace a newer fix. No GPS history or offline
queue is written. Credentials/consent use device-only Keychain storage accessible
after the first unlock so tracking can continue while locked. Tokens stay in
request headers. Failed uploads wait for a later OS fix without inventing an ETA.

## Build the native app

```sh
cd mobile/rider
nvm use 24
npm ci
npm run ios
```

This prebuilds/installs an iOS development client using Xcode and CocoaPods.
Use `npm start -- --dev-client` when restarting Metro. `npm run ios:device` targets
a connected iPhone and requires local Apple signing. Simulator builds need no
App Store release. After changing native permissions or dependencies, rebuild;
reloading Expo Go cannot add background capabilities. Android uses
`npm run android` with Android SDK/emulator tooling installed.

Native background support uses Expo Location + TaskManager, with the task defined
at module scope in `src/backgroundDelivery.ts` and imported from `index.ts`.
Configuration enables iOS location background mode and Android background /
foreground-service location permissions. OS update intervals are best effort;
precise background GPS and phone-lock behaviour need a physical-device check.

## Meaning of the estimate

Distance is computed between the rider's last fix and the customer-confirmed
point. Travel time uses **20 km/h**, multiplies straight-line distance by **1.3**
as an approximate road-distance allowance, and adds a **two-minute arrival
buffer**. This is a rough first-version assumption, not a measured speed or a
road/traffic prediction. Shopping time is deliberately excluded; the clock only
starts after the rider leaves the store.

The arrival timestamp is anchored to the location fix, not the page refresh, so
reloading the page does not restart the clock. A new rider fix recalculates the
estimate and can move it earlier or later. Fixes aged 120 seconds or more pause
the ETA, including a browser-side cutoff if the tracking connection drops.
Missing destination, missing GPS, future timestamps, and terminal order states
never display a fabricated running ETA. The countdown reaching zero never marks
an order delivered; the existing rider confirmation is required.

Customer destination coordinates are stored on the order. The latest rider fix
is stored on the rider; no location history is added. Location updates are not
logged as SQL parameter values. The existing customer account/private-link
access controls protect the tracking page, and rider account approval is checked
before web/API location updates.
