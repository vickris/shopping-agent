# Customer accounts, history and reordering

## Checkpoints

1. `27c81ea`: phone OTP, Google sign-in, revocable customer sessions and account linking.
2. `9885fd8`: account-owned order history, original item/amount snapshots and basket preservation during sign-in.
3. Reordering with current supermarket search results, provider integration checks and local Carrefour validation.

## Customer experience

Browsing and comparing remain public. Customers sign in before confirming an
order. The selected basket is saved for 30 minutes while they sign in; returning
to the same saved basket after placement reopens the existing order instead of
creating a duplicate.

Phone sign-in accepts an international number, or Kenyan `07...` / `01...`
notation, and verifies possession using a six-digit code. Codes expire after five
minutes, allow five valid-format attempts, and cannot be reused. Requests are
limited to three per phone and fifteen per source IP per UTC hour. Deployment
behind a shared reverse proxy may require trusted client-IP handling before
increasing traffic; arbitrary forwarded headers are not trusted by the app.

The **My orders** page is available at `/account/orders`. It shows only orders
owned by the signed-in customer, with twenty per page. Each order shows original
products, pack counts, unit prices, line amounts and the original grocery
estimate. Approved substitutions and the counter grocery total are shown
separately from that original snapshot. Delivery fees and payment arrangements
remain pending; no amount is presented as paid.

**Reorder original basket** loads the original product queries and pack counts,
limits comparison to the same supermarket, and runs fresh product searches.
Customers select current products, review current prices and delivery details,
then confirm a new order. Old prices are labelled historical and are never used
to price the new basket. The original order is unchanged. Unavailable products
must be replaced explicitly by the customer before placing the new order.

A manual item-entry form appears when the assistant cannot interpret a request.
It searches products directly, with no model call. Reordering also works without
a model call. The live supermarket browser may need time to confirm a store
location; searches can fail temporarily and offer **Search again**. A later
confirmed-location result refreshes the comparison and clears stale selections.

## Identity and access

Customer session tokens are random, encrypted in the session cookie, hashed in
the database, valid for thirty days and revoked on logout. Logging out also
disconnects the corresponding LiveView sessions. Production cookies use Secure;
serve production over HTTPS.

Google sign-in uses the authorization-code flow with state, PKCE and a ten-minute
callback window. The server exchanges the code, then gets identity from Google's
HTTPS userinfo endpoint; it does not trust a browser-supplied email or decode an
unverified ID token. Google identities are keyed by the provider's `sub` value.
Matching email addresses do not merge accounts.

To use both methods on one account, sign in using the existing method, then use
**Link Google to this account** or **Add a verified phone** from My orders.
Linking requires control of the new identity. An identity already attached to a
different account cannot be taken over or silently merged.

Owned orders cannot be viewed through another customer's account or through a
shared legacy tracking token. Earlier guest orders retain their private tracking
links and are not claimed automatically by matching phone numbers. Existing
orders are backfilled with their currently known basket as the original snapshot;
pre-migration item changes cannot be reconstructed.

## Local testing

Run `mix ecto.migrate`, restart the development server after changing configuration,
and visit `http://localhost:4000/sign-in`. When Twilio is unconfigured in a
development build, **no SMS is sent**. Read the OTP in the development-only
`/dev/mailbox` viewer. This fallback is disabled in production. Automated tests
force local OTP delivery and do not send SMS even if Twilio environment variables
are present.

The local Carrefour walkthrough used the actual Carrefour product search, selected
2 × Carrefour UHT Whole milk 500ml at KES 70 each, and confirmed KES 140 in order
details and history. Reordering fetched the current Carrefour catalogue and
created a separate KES 140 order. Test orders use explicit local-test contact and
address details. Both test orders were cancelled after validation to keep them out of dispatch; no supermarket checkout or payment was performed.

## Production phone OTP (Twilio Verify)

Create a Twilio Verify service and set these variables in the application server's
environment:

- `TWILIO_ACCOUNT_SID`
- `TWILIO_AUTH_TOKEN` (secret)
- `TWILIO_VERIFY_SERVICE_SID`

The integration starts SMS verifications and accepts checks only when Twilio
returns `approved`. It has bounded request timeouts and no automatic retries of
SMS creation. An unconfigured or failed provider does not authenticate anyone.
Use a provider-approved test number for live verification. Confirm country
coverage, account permissions and spending controls with Twilio before enabling
SMS for customers. Provider API requests are covered with offline HTTP tests;
real SMS delivery still requires your credentials and a controlled live test.

See [Twilio Verify start](https://www.twilio.com/docs/verify/api/verification)
and [verification checks](https://www.twilio.com/docs/verify/api/verification-check).

## Google configuration

Create an OAuth client of type **Web application** in Google Cloud, configure its
consent screen/test users as appropriate, and register this exact local redirect:

`http://localhost:4000/auth/google/callback`

Set these in the application server environment:

- `GOOGLE_CLIENT_ID`
- `GOOGLE_CLIENT_SECRET` (secret)

Restart the server. **Continue with Google** appears when both values are set.
The application builds the callback from `DealAgentWeb.Endpoint.url()`; production
must have its correct public HTTPS host configured and the matching redirect URI
registered with Google. Do not put client secrets in frontend code, checked-in
environment files, screenshots or chat.

Google's HTTP code-exchange/userinfo contract, PKCE authorization parameters,
callback state rejection and identity isolation are tested offline. Live Google
consent/sign-in requires your OAuth client configuration and was not exercised
without it. See [Google web-server OAuth](https://developers.google.com/identity/protocols/oauth2/web-server).

## Validation

Run `mix test`, `mix compile --warnings-as-errors` and `mix assets.build`. Check
formatting on the changed files. The repository's existing unchanged
`carrefour/response_parser.ex` has a pre-existing formatting discrepancy under
the installed formatter.

The account tests cover OTP expiry/replay/attempts/rate limits, session revocation,
Google and Twilio HTTP contracts, callback state, explicit identity linking,
order ownership, immutable original prices, preserved drafts, duplicate draft
submission and a Carrefour reorder using fresh fixture prices (KES 200 originally
versus KES 378 after refresh). Browser verification uses the real local app and
live Carrefour catalogue, not fixtures.
