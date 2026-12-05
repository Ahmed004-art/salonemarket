# SaloneMarket v2: Wallet, Protected Payments and Delivery

Status: draft for discussion. Nothing in this plan has been built yet.
Date: 5 December 2026

## 1. What changes for each person

**Customer**
1. Tops up their SaloneMarket wallet with Orange Money or Africell through Monime. They get an in-app notification, a push notification and an email receipt.
2. Pays for products from the wallet. Delivery fees are not charged in the app; the customer pays them in cash to the rider.
3. Gets a 6-digit delivery code for each shop in the order. The code sits in a "My Delivery Codes" section, with a reminder: "Only give this code to the rider once you have your goods."
4. Can follow the rider on a map when the vendor shares live location.
5. Can cancel and get a refund to the wallet while the order is not yet delivered (rules in section 5).
6. After delivery, the app asks them to rate the vendor and review the products. They can skip and do it later from the order.

**Vendor**
1. Gets a push notification for every paid order, even when the app is closed.
2. Sees the customer's pinned location, address, phone and a WhatsApp button.
3. Taps "Start delivery", which offers to share live location, then enters the customer's code at the door.
4. When the code matches, the order is marked delivered. Then 95% moves to the vendor's available balance and 5% goes to the platform, with a notification showing the split.
5. Sets delivery fees per area, manages promo codes, uploads up to 5 photos per product, and turns products on or off.
6. Requests payouts to mobile money. The admin pays through Monime, and the vendor gets a receipt.

**Admin**
- Finance overview: money held in wallets, money held for undelivered orders, vendor balances, platform commission earned, and a check that these add up to what Monime holds.
- Payout queue: pay through Monime, send a receipt by in-app notification and email.
- Refund and dispute queue (section 5).
- Every wallet and ledger movement, searchable, with no edit or delete.
- Suspend users and shops, hide products and reviews, and view an audit log of admin actions.

## 2. How the money works

Every amount lives in one ledger. Nothing changes a balance directly; each movement is a pair of ledger entries written by one database function, inside one transaction, with a unique idempotency key so a retry can't apply it twice.

| Account | Holds |
|---|---|
| Customer wallet | Top-ups not yet spent, plus refunds |
| Escrow (per vendor order) | Money paid for an order that has not been delivered |
| Vendor available | 95% of delivered orders, minus payouts |
| Vendor payout pending | Amounts requested and not yet paid |
| Platform commission | 5% of delivered orders |

Flows:
- **Top-up:** Monime confirms the payment, then wallet +X. This reuses the Monime payment and webhook code that now works for checkout.
- **Checkout:** wallet −X, escrow +X, in the same transaction as stock reservation. It fails if the wallet is short, so a balance can never go negative.
- **Delivery code accepted:** escrow −X, vendor available +0.95X, platform +0.05X.
- **Refund:** escrow −X, wallet +X, and stock is returned.
- **Payout:** vendor available −Y, pending +Y; on Monime confirmation, pending −Y; on failure, it goes back to available.

The 5% is taken from what the customer actually paid for the products, after any promo discount. Delivery fees are never in the ledger.

**Daily reconciliation:** wallet + escrow + vendor available + vendor pending + platform commission must equal money collected by Monime minus money paid out. The admin dashboard shows a red alert if not.

## 3. Delivery codes

- One 6-digit code per vendor order, generated with a secure random source. It is stored in a separate table that only the customer can read, so the vendor and admins can't see it in the app. The customer can reopen it at any time until it is used.
- Shown only to the customer, with an optional QR code to make scanning at the door faster.
- The vendor gets 5 attempts. After that the code locks for 30 minutes, and the customer and admin are notified, which stops guessing.
- Once used, the code expires and disappears from the customer's list.
- If the customer refuses to give the code after receiving the goods, the vendor opens a dispute (section 5).

## 4. Delivery areas, location and live tracking

- **Area list:** all 16 districts, with detailed Freetown and Western Area neighbourhoods (Lumley, Aberdeen, Wilberforce, Congo Cross, Murray Town, Kingtom, Brookfields, Tengbeh Town, Hill Station, Regent, Gloucester, Goderich, Hamilton, Lakka, Juba, Spur Road, Signal Hill, Mountain Cut, Fourah Bay, Cline Town, Kissy, Wellington, Calaba Town, Allen Town, Jui, Hastings, Waterloo and more) and the main towns elsewhere (Bo, Kenema, Makeni, Koidu, Port Loko, Lunsar, Kabala, Kailahun, Moyamba, Bonthe, Pujehun, Kambia, Magburaka and more). Each area has a map position, and the coordinates need checking before launch.
- **Vendor fees:** the vendor taps a district or city, sees its areas, and sets a fee or "we don't deliver here". There is also a shortcut to set one fee for a whole district.
- **Customer location:** at checkout, the customer drops a pin (current location or drag on the map) or picks an area and types a landmark. The app suggests the nearest area for the customer to confirm, then shows each shop's fee as "Pay the rider in cash". If a shop doesn't deliver there, the app says so before payment.
- **Live tracking:** the vendor taps "Start delivery" and can turn on sharing. The customer gets a push notification ("Your order is on the way, tap to follow"). A delivery icon moves on the map, updated every 10–15 seconds. Sharing stops automatically when the code is accepted, the order is cancelled, or after 6 hours. Without sharing, the customer sees no map. If the vendor hasn't shared within 15 minutes of starting delivery, the app reminds them.
- **Privacy:** the rider's position is visible only to that order's customer while the delivery is active, and old positions are deleted afterwards.

## 5. Refunds and disputes

| Order stage | What the customer can do | Result |
|---|---|---|
| Paid, vendor not yet started delivery | Cancel | Instant refund to wallet, vendor notified, stock returned |
| Delivery started | Request cancellation with a reason | Vendor accepts (instant refund) or declines (admin decides within 48 hours) |
| Vendor hasn't started delivery within 72 hours | Automatic | Order cancelled and refunded, vendor notified |
| Delivered (code accepted) | No refund in the app | Customer contacts support, and the admin can open a dispute |

Fraud protections:
- Refunds always go to the SaloneMarket wallet, never to a different phone number.
- A refund and a delivery confirmation can't both happen, because the same lock on the order decides which one wins.
- Each customer gets a limited number of cancellations per week, and repeated cancellations are flagged for the admin.
- Vendors who often decline or never deliver are flagged.

## 6. Promo codes

- Vendors create codes that apply only to their own products, with a percentage or fixed amount, maximum discount, minimum order, start and end dates, total uses and uses per customer. They can pause, edit or delete codes.
- The discount is applied in the database when the order is created, not just shown in the app. The vendor pays for the discount, and the 5% is taken from the discounted price.
- Today the app hides promo codes because the server never applied the discount, so this part is new.

## 7. Other features

- Up to 5 photos per product, with a swipeable gallery, thumbnails, and pinch-to-zoom full screen.
- Vendor ratings (only after a confirmed delivery, one per vendor order) and product reviews (one per product per purchase). Both show on product and shop pages with the average and count.
- Public profile pages for shops and customers (name, picture, rating, member since). A vendor sees customer contact details only for their own paid orders.
- WhatsApp buttons (customer to vendor for questions and tracking, vendor to customer for orders). Vendors can set a WhatsApp number separate from their payout number.
- Completed and cancelled orders can be hidden from the customer's list. Financial records are kept.
- Buttons near the bottom of the screen respect Android's navigation bar on all screens.
- A short "Your money is protected until delivery" explanation at checkout, on the order page and in a help screen.

## 8. Emails, notifications and sign-in

- **Push notifications:** Firebase Cloud Messaging (free). It needs a Firebase project linked to the Android app.
- **Email:** Supabase's built-in email is only for testing and has a very low hourly limit. Gmail can't be used as an unlimited sender: it has daily limits, and Google doesn't allow it for bulk app email. Use a transactional email service through Supabase's custom email settings:
  - Resend: free for 3,000 emails per month (100 per day). After that, about USD 20 per month for 50,000.
  - Brevo: free for 300 per day.
  - Amazon SES: about USD 0.10 per 1,000 emails, cheapest at scale but harder to set up.
  - All of these need a domain you own (about USD 10–15 per year) so emails don't go to spam.
- **Sign-in codes:** sign-up and password reset use a 6-digit email code instead of a link. Sign-in stays email and password, with an optional email code on a new device.
- Prices above may have changed; check them when buying.

## 9. Supabase plan

| | Free | Pro (USD 25/month) |
|---|---|---|
| Pauses after a week without activity | Yes | No |
| Daily backups | No | Yes (7 days) |
| Database size | 500 MB | 8 GB |
| Monthly active users | 50,000 | 100,000 |

Free is fine for development and the demo. Before real customers put real money in wallets, Pro is strongly recommended. Backups matter for financial records, and a paused project would block payments.

## 10. Security and scale

- All money movement is in database functions with row locks and idempotency keys. The app never writes balances.
- Row-level security on every table, rate limits on code entry, top-ups and refunds, and indexes for the new queries.
- Webhook signature checks are kept. Admin actions are logged.
- A few thousand users is well within what Supabase handles. The main load is live location, which is limited to active deliveries.

## 11. Things to check before a public launch

- Holding customers' money in wallets may count as e-money under Bank of Sierra Leone rules. Check with Monime and, if needed, a lawyer whether SaloneMarket needs a licence or should operate through a licensed partner.
- Google Play requires a developer account (USD 25 once), a privacy policy, and a declaration for location sharing while the app is in the background.

## 12. Build order

1. **Setup:** a separate Supabase test project, commit the current work, and set up the email domain and Firebase. The money features shouldn't be built and tested against the live project.
2. **Money core:** wallet, top-up, wallet checkout, escrow, delivery codes, 5% commission, refunds, promo codes, notifications and email receipts, plus the admin finance and refund screens.
3. **Delivery:** areas, vendor fees, customer pin and fee display, WhatsApp, profiles.
4. **Push notifications and live tracking.**
5. **Reviews, ratings, photo gallery, order hiding and layout fixes.**
6. **Email-code sign-in, security review, load test, full test pass, then the APK.**

Each phase ends with automated tests of the money rules (balances never negative, nothing paid twice, refund and delivery can't both happen) and a manual walkthrough on a phone.
