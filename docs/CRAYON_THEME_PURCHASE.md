# Crayon Session: optional paid appearance

Crayon Session is cosmetic only. Standard appearances, sounds, instruments, effects,
projects, and music production remain accessible without purchase. The theme setting
does not establish ownership. StoreKit's verified current entitlements establish
ownership; purchase updates refresh that source of truth and handle revoked purchases.

Product ID: `com.tabdnger.dawbreaker.theme.crayon` (Non-Consumable).

## Before App Store release

The product is not yet configured in App Store Connect. In the DAWBREAKER
application, create one Non-Consumable in-app purchase using the exact ID
above. Set the localized display name to Crayon Session, explain the appearance
only, choose the price and storefront availability with the owner, provide review
information/screenshot, and submit the IAP with the first version that offers it
following Apple's first-IAP instructions. Complete any required commerce agreements.
The app gets its localized price from StoreKit; no production price is hardcoded.

A release build installed from the production App Store starts locked unless
there is a verified entitlement. The theme is available as a preview in DEBUG
or if StoreKit verifies the app transaction's sandbox environment. Missing or
unverified information cannot grant release preview access. TestFlight purchases
use Apple's sandbox and are not real charges. Sandbox preview deliberately permits
trying the look before the product is approved; the purchase sheet can also
exercise purchase and restoration when the sandbox product is available.

## Native validation checklist (requires iPad/Xcode)

- Configure a local StoreKit test configuration in Xcode, adding a non-consumable
  with the exact ID above and a clearly test-only price. Select it in the Run
  scheme's StoreKit Configuration setting if testing locally.
- For a locked production test, launch without preview entitlement and check that
  the other themes, project editing, plugin access and all sounds still work.
- Select the locked Crayon card. Check that the price matches StoreKit and the
  purchase sheet explains a one-time cosmetic-only purchase.
- Purchase, dismiss, select another theme, reopen Crayon, terminate and relaunch.
- Decline/cancel a purchase and confirm no production unlock. Simulate pending
  approval, then approve and confirm automatic ownership update.
- Restore on a new install with the same purchasing account; confirm ownership.
- Simulate a refund/revoke, return to the app, and confirm fallback to the free
  standard appearance without project changes.
- Test offline (owned vs never purchased), unavailable product, bad StoreKit
  verification, different account, and absent sandbox verification.
- In TestFlight, confirm preview works without charging; once sandbox product
  metadata is ready, purchase and restore through the Apple sandbox. Test a
  production-environment build separately; preview is intentional in the sandbox,
  so it is not evidence that a production entitlement was granted.

## References

- [StoreKit current entitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements)
- [Transaction updates](https://developer.apple.com/documentation/storekit/transaction/updates)
- [App transaction environment](https://developer.apple.com/documentation/storekit/apptransaction/environment)
- [App Store sync](https://developer.apple.com/documentation/storekit/appstore/sync())
- [TestFlight purchase testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testing-subscriptions-and-in-app-purchases-in-testflight)
- [In-app purchase setup](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-in-app-purchases/)

Run `tools/crayonaccess/check.sh` for the portable policy tests. The Linux
runner cannot exercise StoreKit verification, purchase UI or the Apple account.
