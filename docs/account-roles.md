# Customer, rider and admin accounts

All users share the existing phone OTP and Google sign-in. New accounts receive
only the customer role. Roles are assigned by server-side code; signup and OAuth
profile fields cannot request an admin role. One account can hold multiple roles,
so a rider or admin can also place personal grocery orders.

## Customer

Sign in at `/sign-in`, then use `/account/orders` for personal order history.
The account page shows the account UUID and current roles.

## Rider registration

Open `/rider/register` after signing in and submit an application. Pending or
rejected applications cannot access `/rider/dashboard` or go available. An admin
approves the application at `/admin/users`; approval creates a linked rider
profile, adds the rider role and leaves the rider offline. The rider then opens
`/rider/dashboard`, updates their location and goes available.

Google and phone sign-in use the same account-linking rules as customer accounts;
matching email addresses never merge identities automatically. Google still needs
the OAuth client settings described in [customer accounts](customer-accounts.md).

## First administrator

Sign in normally first, copy your Account ID from `/account/orders`, then run in
the application server environment:

```sh
mix ecto.migrate
mix accounts.grant_admin ACCOUNT_UUID
```

Replace `ACCOUNT_UUID` with the existing account's UUID. This is an explicit,
operator-only bootstrap command, not a public signup route. Do not grant admin
to an account you have not verified. Sign in again afterward, then open
`/admin/users` to approve riders or explicitly grant additional admins.

Administrators use their shared phone/Google login for `/operations`; no separate
operations password is needed. The old operations Basic Auth remains a bootstrap
fallback only while no account has an admin role. Once an admin exists, sign in
as an admin to access operations.

## Compatibility and scope

Existing orders retain their owners and history. Existing manually provisioned
riders without a linked account keep their private-board credentials; they are
not automatically attached to an account based on a name. Account-linked rider
boards require the owning user or an admin, and rider bearer credentials become
unusable if the associated account lacks approved rider access. New offers and
acceptance exclude unapproved linked accounts.

The account system and web rider dashboard are implemented here. This does not
create the iPhone app, mobile GPS collection, push delivery, rider document checks,
or a full account suspension/recovery workflow. Existing provider credentials
are still needed for live Google and production SMS.
