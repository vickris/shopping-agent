> Update: approved account holders can now connect the cross-platform rider app.
> See [the mobile app runbook](../mobile/rider/README.md) for signup, one-time
> app sign-in, foreground GPS, sound alerts and iPhone setup. The historical
> checkpoint notes below describe the earlier web-only implementation.

## Automatic branch catalogue

Confirming a supermarket store now attempts to read that branch's physical
coordinates from the retailer, then saves the branch in a shared catalogue.
Naivas uses its inventory-source endpoint and exact branch-name matching.
Other storefronts can supply exact-name Store/LocalBusiness JSON-LD coordinates.
Customer addresses and GPS never populate pickup branches. Missing, ambiguous,
invalid or unavailable retailer data stays unconfirmed for dispatch and is shown
in store settings and order review; no approximate customer point is substituted.

Once captured, the confirmed branch is attached to the server-owned order review
and survives sign-in drafts. Customers do not re-enter coordinates or select a
second pickup branch. New orders with that branch enter the five-second dispatch
loop automatically. Operations displays the catalogue and acquisition source.
Repeated observations update learned records, and retailer IDs prevent duplicate
branches after renaming. Existing manually configured points remain authoritative.

This does not backfill older orders: they did not persist which supermarket
branch was selected, so assigning them automatically would guess the pickup.
Deploy and run migrations, then confirm the supermarket store and place a new
order to test automatic dispatch. Naivas's shopping API can omit pickup points;
its official corporate store locator is now a verified fallback (see below).

# Nearby rider dispatch — checkpoint 1

The dispatch backend supports real pickup branches, rider location updates,
nearby matching and durable sequential offers. The iPhone app and push transport
are subsequent checkpoints; this version does not send an iOS notification.

Run `mix ecto.migrate` and restart the server to start the five-second dispatch
worker. Operations can add a pickup branch with verified coordinates, then choose
that branch on an awaiting order and select **Find nearby rider**. Customers can also choose a configured pickup branch during order review; those orders enter matching automatically on the worker’s next tick. No store
coordinates are invented or seeded. Until a branch is selected, the earlier web
board/manual assignment flow remains available for compatibility. Branch-linked
orders require a valid offer and cannot be claimed from the shared queue.

Riders must be available, have a location update within the previous two minutes,
be within five kilometres of the branch, have no active job and have no pending
offer for another job. Distance is straight-line distance, not driving ETA.
The nearest eligible rider gets a 30-second offer. Declines or expiration move
the order to the next eligible rider. Each rider is attempted once per order.
When no eligible rider remains, the order stays awaiting a rider. Operations can
inspect it; automatic repeated offer rounds are not implemented yet.

Offers and expiry timestamps are persisted in PostgreSQL. A shared transaction
advisory lock and unique pending-offer indexes serialize assignment, preventing
two workers reserving the same order or rider. The worker resumes processing
after restart. For this first version allocation is serialized globally; larger
fleets will need finer-grained locking and indexed geographic queries.

The existing private rider board shows pending offers with accept/decline buttons.
It refreshes every five seconds. This is the backend test surface, not an iPhone
push notification.

## iPhone-facing API

Use HTTPS outside localhost. Every endpoint requires `Authorization: Bearer
<RIDER_TOKEN>` using the existing private rider credential. Never put tokens in
URLs or commit them. Secure device credential storage and rider account login
will be part of the mobile-app checkpoint.

- `POST /api/rider/location`: JSON numeric `latitude`, `longitude`. The server
  records freshness; the caller cannot set a timestamp or another rider's ID.
- `POST /api/rider/availability`: JSON boolean `available`.
- `GET /api/rider/offers`: current unexpired offer IDs, order IDs, pickup branch details and deadlines.
  Customer address and contact information are excluded.
- `POST /api/rider/offers/:id`: JSON `action` equal to `accept` or `decline`.
  Ownership, deadline and order status are checked again when responding.

Store and rider location fixtures in automated tests are synthetic. Tests cover
nearest-rider selection, stale and distant exclusions, expiry and reassignment,
wrong-rider responses, duplicate acceptance and authenticated location updates.
There is no simulator or location permission prompt yet. Payments are unchanged.

## Try an on-screen offer locally

Public rider self-registration is not available yet. An operator creates riders
at `/operations`. Set `OPERATIONS_USER` and `OPERATIONS_PASSWORD` (at least twelve
characters) in the terminal launching Phoenix, then restart the server if that
page returns 503. Do not put the password in source control.

1. Add a pickup branch with verified coordinates. For a synthetic local test
   only, use a clearly named test branch at latitude `-1.3`, longitude `36.8`.
2. Add a test rider and open their **Private rider board** in another tab.
3. In **Your dispatch location**, enter `-1.301`, `36.8` for the synthetic test
   branch (about 110 metres away). Select **Update dispatch location**, then
   **Go available**. Manual positions expire for matching after two minutes.
4. Place a local test shopping order selecting that pickup branch, or choose it
   for an awaiting order in operations and select **Find nearby rider**.
5. Keep the rider tab open. Within approximately ten seconds (dispatcher and
   board refresh intervals combined), a highlighted **New shopping offer**
   should appear with the branch and remaining response time. Accept within
   thirty seconds to reserve the job; customer details appear after acceptance.

For an outside-radius comparison, create a second available test rider at
`-1.36`, `36.8` (about 6.7 km from the synthetic branch). That rider should not
receive the branch's offer. Never use synthetic coordinates for real dispatch.
Cancel local test orders afterward; no supermarket purchase is needed.

This is an on-screen web offer, not a sound, SMS, or background iPhone push.
The web form does not read device GPS automatically. Public rider signup,
automatic phone location updates and push notifications remain future work.


## Naivas official locator sync

The live public map at https://corporate.naivas.info/ exposes physical branches
through its `get_stores` locator action. We obtain a fresh public nonce from that
page and request the same list as the map. No customer coordinates are sent.
The first real sync on 1 December 2026 saved 109 branches locally, with zero
rejections. Gateway's published point was latitude -1.363668, longitude 36.912143.

Run `mix branches.sync_naivas` to refresh the catalogue. For a deployed release,
after migrations run:

```sh
/app/bin/deal_agent eval 'IO.inspect(DealAgent.Dispatch.NaivasLocations.refresh())'
```

When a confirmed Naivas branch has no coordinates, confirmation automatically
tries this locator and resolves the branch against stored names/explicit aliases.
Failed or unmatched automatic requests are limited to one refresh per five
minutes per node. Exact names ignore case, punctuation and the Naivas/Supermarket
brand words; no fuzzy location matching is used. Gateway has an explicit verified
alias for the storefront's Gateway Mall Syokimau name. Unknown names stay pending.

The catalogue retains source URL, observation time and locator-scoped IDs.
Repeated imports update learned points without duplicating branches. Existing
operations-configured coordinates are preserved, with aliases added for reuse.
Refresh the locator explicitly to pick up later coordinate changes.
