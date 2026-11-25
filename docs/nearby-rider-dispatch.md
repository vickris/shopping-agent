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
