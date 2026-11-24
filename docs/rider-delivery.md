# Rider delivery: first operational version

## Checkpoints

1. Persistent orders and guarded status transitions (`d682911`).
2. Customer order review, private tracking, rider dispatch and protected operations
   (`2e20e82`).
3. Item fulfillment, customer approvals, regression checks and this runbook.

## Customer flow

Compare supermarkets, choose products in one store and click **Place order**.
Review the frozen basket, excluded rows and estimated groceries total; supply a
name, phone, delivery address and optional instructions, then confirm. No
supermarket cart or supermarket payment is opened. Foodplus selections can also
be ordered for rider collection.

For earlier guest orders, the private tracking URL is the customer's access credential. New customer orders require sign-in and appear in My orders. See [customer accounts](customer-accounts.md). Keep guest links private;
it expires after 30 days. It shows the rider, status, item change requests,
counter total and address. It refreshes every five seconds. Customers can cancel
before shopping starts; later cancellation requires operations.

Prices are estimates. Replacement names, quantities (the original pack count)
and per-pack prices are presented for approval. Customers can approve or reject
replacement and removal requests. Riders collect approved replacements and mark
items collected. At least one item must be collected, and every line must be
collected or approved for omission before reaching the counter. If everything
is unavailable, operations cancels the order.

The customer approves the counter total on the tracking page. This is consent
to the amount, not a payment. The rider separately confirms the purchase and
payment arrangement with operations before starting delivery. The application
never marks payment as settled or collects funds in this version.

## Setup

Run `mix ecto.migrate` in the target environment before starting the updated app.
Tests apply migrations automatically. Configure `OPERATIONS_USER` and
`OPERATIONS_PASSWORD` in the server environment. The password must be at least
12 characters. Do not commit these credentials. Operations returns 503 when
unconfigured and 401 for missing/incorrect credentials. Use HTTPS outside
localhost, as operations uses HTTP Basic authentication.

Open `/operations`, authenticate, and add each rider by name. Share the generated
private rider-board link directly with that rider. Possession of the link grants
rider access; this initial version has no account login, password reset or link
rotation UI. Treat links like passwords. Do not expose them in shared screenshots.

## Dispatch and fulfillment

Riders open their board on a phone and select **Go available**. New orders enter
`awaiting_rider` immediately and appear on every available rider's board on its
next refresh (within five seconds while connected). This is a shared job offer,
not a guaranteed assignment or a push/SMS notification. The customer stays in
`awaiting_rider` if nobody accepts.

The first successful acceptance claims the order. PostgreSQL row locks prevent
two riders claiming the same order or one rider accepting two active orders.
Operations can also assign an available rider, using the same acceptance checks,
or release an assigned order for reassignment before shopping starts. Going
offline stops new offers and keeps an existing assignment accessible.

Unassigned offers show the supermarket and grocery estimate; customer contact
and address become visible to the assigned rider. The delivery address is the
customer's explicit order address, independent of supermarket delivery coverage.
The rider and dispatcher must agree on the physical branch; automatic branch
routing and service-area enforcement are future work.

Status progression:

`awaiting_rider → assigned → shopping → at_counter → out_for_delivery → delivered`

The rider uses the item controls to collect, request removal, or propose a
replacement/price update. Customer decisions are bound to a proposal ID so an
old approval cannot accept a newer proposal. Counter total approval is bound to
the displayed amount. Operations can cancel through the counter stage; customer
cancellation is restricted to before shopping.

## Operational limits and deferred work

- Payment method, collection, rider float, refunds and delivery fee calculation
  remain undecided. All orders explicitly retain `arrangement_pending` payment
  status. Agree on fees and payment directly before incurring costs.
- Rider dispatch uses private web boards, with no background location tracking,
  distance ranking, automatic timeouts, push notifications, SMS or maps.
- Branch selection, opening hours, service areas and delivery estimates need
  operational confirmation. Existing supermarket browser-location tools support
  product comparison and are not rider coverage checks.
- The boards show up to 100 orders. Historical search, pagination, audit events,
  receipt uploads, rider-link revocation and stronger account authentication are
  needed before larger-scale operations.
- Delivery confirmation is a rider action; there is no customer OTP or photo
  proof in this version.
- Legacy supermarket checkout runtimes remain in the repository for separate
  runtime tests. The current ordering controls do not invoke them.

## Validation

Use `mix test`, `mix format --check-formatted`, `mix compile --warnings-as-errors`
and `mix assets.build`. The test suite uses offline supermarket fixtures and a
test database; it does not purchase groceries or dispatch real riders.
