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
4. On the rider web dashboard, choose **Share live delivery location** and keep
   that page visible. Alternatively, on the native rider app choose **Share
   delivery location** for the active delivery and keep that app open. The phone
   must permit precise foreground location. After explicitly enabling delivery sharing, available-mode GPS updates
   can also refresh the fix while the native app remains open.
5. The customer sees approximate straight-line distance, countdown, and last
   rider update. The tracking page refreshes every five seconds, and the visible
   countdown ticks every second. Customers never receive the rider credential or
   rider coordinates in this UI.

Location sharing stops when the rider hides the web page or backgrounds the
native app. Delivery sharing must be enabled for customer ETAs; dispatch location alone
is insufficient. Stopping delivery sharing pauses customer estimates even if the
rider remains available for new offers. A delivery location can be shared even when the rider is unavailable
for new shopping offers. A confirmed delivery stops the customer's countdown.
Test fresh/stale location behavior with synthetic fixtures in
`test/orders/delivery_tracking_test.exs` and the dispatch LiveView integration test.
Actual phone permission dialogs and GPS still need device testing.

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
