# Choose and confirm a Naivas pickup store

1. Refresh Shopping Agent after updating the application. Close any older Naivas
   store windows first so they do not keep running the previous browser code.
2. Expand **Store status and optional location settings**. In the Naivas card, click **Select / change Naivas store**. A fresh manual Naivas session opens in
   the local browser window, or in the embedded store view when enabled.
3. On Naivas, choose **Pick at store**, select the required branch and click
   Naivas's **Confirm** button.
4. Back in Shopping Agent, click **I confirmed delivery in the store** in the same Naivas card. Confirmation succeeds
   only after the branch is displayed in the Naivas header and remains selected
   when navigating to its product search page.
5. The confirmed branch is shown in Shopping Agent and used for subsequent
   searches in that temporary session. Changing the branch clears older Naivas
   results and selections; choose products again using the refreshed results.

A later browser geolocation update preserves an explicitly selected manual
Naivas store. This confirms pickup context, not Naivas delivery coverage to the
customer's address. The separate configured pickup branch used for rider dispatch
must correspond to this store; no branch coordinates or dispatch mappings are
invented from a store name.

Verified on the public Naivas website using **GATEWAY MALL SYOKIMAU NAIVAS**:
the branch remains selected in the picker and appears in the storefront header.
Automated browser fixtures additionally check that a branch which changes after
navigation is rejected. The existing address-based flow remains supported.

The generic Nairobi label or the picker's default highlighted item alone is not
accepted as proof of a confirmed pickup branch. Cookies and store state remain
inside the temporary supermarket browser session.


## Reuse a saved store

When signed in, confirming a Naivas pickup store saves its public branch name on
your account. The five most recent distinct stores appear under **Saved Naivas
stores** in the Naivas settings card on future visits. Choose a branch and click
**Use saved store** to select and verify it in a fresh retailer session. If Naivas
cannot find or retain that branch, select it manually and confirm again.

Saved preferences do not count as an active location confirmation. Retailer
cookies and sessions are never persisted. At order review, a saved branch is
preselected only when its name exactly matches a configured dispatch branch;
otherwise choose the pickup branch explicitly. Anonymous visits do not save stores.

Deployments must run database migrations before serving the updated application.
