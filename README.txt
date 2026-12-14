CARRIACOU CONNECT MARKETPLACE v1.37 (static preview + optional Supabase accounts + TEST-MODE wallets + vendor analytics + plans + team accounts + multi-photo products + bulk upload + Standard analytics + platform analytics + advanced/premium analytics + admin customer management + tax and delivery fees + real vendor onboarding + live updates + storefront templates + Pizzeria template and deals + quicker Storefront access + several storefronts + storefront looks + Restaurant template and catering + Food Store template + vendor rename and business numbers + order board and dine-in tables/tabs + customer languages)
===================================================
ALL VENDORS AND PRODUCTS ARE SAMPLE DATA. NO REAL PAYMENTS.

Run locally:   cd site && python3 -m http.server 8000   then open http://localhost:8000
(A server is needed because products.json is loaded with fetch().)
Deploy:        GitHub Pages, serve the site folder as-is. No build step. All links are relative,
               so it works under a project path (user.github.io/repo/). .nojekyll included.

Files
  index.html    home: category grid, featured products, vendors
  browse.html   all products with search, category, vendor filter, price sort (?cat=, ?q=)
  vendor.html   ?id=v1  vendor name, tier badge, products, slots used vs tier limit
  product.html  ?id=p1  placeholder image gallery, description, EC$ price, add to cart
  cart.html     cart in localStorage (key cconnect_cart_v1), qty edit, remove, subtotal,
                placeholder Checkout (says Carriacou Connect Pay is coming; nothing is sent)
  app.js        all logic; style.css  Caribbean theme, mobile-first
  products.json SAMPLE data: tiers (limits), categories, vendors, products

Architecture notes
  - Plain HTML/CSS/JS. Page chosen by <body data-page=...>. Data read once from products.json.
  - Images are SVGs generated in JS from the product colour/name. No external assets.
  - Prices are XCD. Tier limits in products.json: Lite 10, Standard 25, Plus+ 50, Pro/Enterprise unlimited.
    The 6 sample vendors (2 Lite, 2 Standard, 1 Plus+, 1 Pro) respect these limits. No Enterprise sample yet.
  - Cart stores {productId: qty}; prices are always looked up from the data, never stored.

Next steps
  1. Review design and sample content; add real vendors/photos when available.
  2. Add backend (see ../Architecture_Plan.txt): accounts, vendor product management, orders.
  3. Carriacou Connect Pay (wallets, POS). Needs licensing/compliance review first.
  4. Vendor Dashboard enforcing tier limits server-side.


=====================================================================
v0.2: ACCOUNTS, VENDOR DASHBOARD, LIVE DATA (Supabase, free tier)
=====================================================================
Two modes, chosen automatically by config.js:
  SAMPLE mode  (config.js has the placeholder values): the marketplace reads products.json,
               login/signup pages say accounts are not switched on. The live site never breaks.
  LIVE mode    (config.js filled in): marketplace reads vendors/products from Supabase;
               signup, login, account, vendor and consumer dashboards work. If Supabase is
               unreachable the pages fall back to products.json.

New files
  config.js / config.example.js  Supabase URL + ANON key (public). Placeholders by default.
  cc.js            shared: config check, lazy supabase-js (pinned local copy, vendor/sbclient-2.120.0.umd.js), frame-buster, nav with login/logout state
  auth.js          signup, login, account, vendor dashboard, consumer dashboard logic
  signup.html login.html account.html dashboard-vendor.html dashboard-consumer.html
  supabase/schema.sql  tables, Row Level Security, tier-limit trigger, auto-profile on signup
  supabase/seed.sql    the 6 SAMPLE vendors / 20 SAMPLE products

SETUP, step by step
  1. Create a project: go to https://supabase.com, sign up (free), click New project, pick a name,
     a strong database password (save it somewhere safe; the website never needs it) and the
     nearest region (e.g. East US). Wait ~2 minutes.
  2. Run the schema: Dashboard > SQL Editor > New query. Paste the whole of supabase/schema.sql
     and click Run. You should see "Success". (Safe to run again.)
  3. Load the sample data (optional but recommended): new query, paste supabase/seed.sql, Run.
     Remove it later with:  delete from public.vendors where is_sample;
  4. Get your keys: Project Settings > API (or the Connect button). Copy the Project URL and the
     "anon" / publishable key.
  5. Edit config.js and paste both values between the quotes (copy of config.example.js).
     ONLY the anon/publishable key. NEVER paste the service_role / secret key or the database
     password anywhere in this site; config.js is public on GitHub Pages. The anon key is safe
     to publish because Row Level Security restricts what it can do.
  6. Enable email auth: Authentication > Sign In / Providers > Email must be ON. For quick testing
     you may turn OFF "Confirm email" (then signup logs in immediately); for real use leave it ON.
  7. Set URLs: Authentication > URL Configuration:
       Site URL:      https://williamsmasters-code.github.io/carriacou-connect/
       Redirect URLs: https://williamsmasters-code.github.io/carriacou-connect/**
                      http://localhost:8000/**     (for local testing)
     (Free tier built-in email is rate limited to a few emails per hour; fine for testing.
      Add custom SMTP later for launch.)
  8. Commit config.js and push to GitHub. Pages redeploys in a minute or two.
  9. Test: sign up as a Vendor (business starts on Lite), confirm email, log in, add products.
     The 11th product on Lite is rejected by the database. Sign up as a Consumer in another browser.
 10. Make an admin (optional): sign up, then in the SQL Editor run
       update public.profiles set role='admin' where id=(select id from auth.users where email='you@example.com');
     Change a vendor's tier (billing is not built yet), e.g.
       update public.vendors set tier='standard' where name='My Business';
       tiers: lite (10 products), standard (25), plus (50, shown as Plus+), pro and enterprise (unlimited).

Security notes
  - Row Level Security is ON for every table. Public can read vendors and ACTIVE products only.
    Owners can read/write only their own business and products. Users can't make themselves admin
    and can't change their own tier. The tier product limit is enforced in the database (trigger),
    not just in the browser.
  - Orders/order_items are read-only stubs in v0.2 (checkout and Carriacou Connect Pay come later).
  - Product images are uploaded to Supabase Storage (v0.3, see below).

Next steps (v0.3): checkout/orders without payment, order management, image uploads,
  tier upgrades, then Carriacou Connect Pay (test mode, after licensing review).


=====================================================================
v0.3: IMAGE UPLOADS + REDESIGN
=====================================================================
STORAGE SETUP (required once for image uploads)
  11. Dashboard > SQL Editor > New query. Paste the whole of supabase/storage.sql and Run.
      It creates the public bucket 'product-images' (2 MB limit, JPG/PNG/WebP only) and policies:
      anyone can read; a signed-in vendor can add/replace/delete files only inside the folder
      named with their own user id (<uid>/<file>). Safe to run again.
  Uploads: vendor dashboard > product form > Choose image. The browser resizes to max 1200px and
  compresses before uploading; preview, Replace and Remove are supported. The public URL is saved in
  products.image_url. Replacing/removing/deleting a product also deletes the old file.
  Without storage.sql the product save shows an upload error (the rest of the site still works).
  Fonts: Google Fonts (Fraunces, Plus Jakarta Sans) with Georgia/system fallbacks.
  Design: dark-sea and warm-sand palette, wave dividers, glass header, category tiles with inline SVG.
  Nav: "Log in" text link and "Sign up" pill button.


=====================================================================
v0.4: CONSUMER DASHBOARD + ORDERS / CHECKOUT (NO ONLINE PAYMENT)
=====================================================================
ORDERS SETUP (required once, after schema.sql)
  12. Dashboard > SQL Editor > New query. Paste the whole of supabase/orders.sql and Run. Expect "Success".
      Safe to run again. It: adds order columns (order_number CC-001001..., fulfilment, payment_method,
      contact + delivery details, subtotal/total in XCD), replaces the old status list with
      placed / confirmed / ready / out_for_delivery / completed / cancelled, creates order_status_history,
      locks down Row Level Security, and creates the place_order() function.
  Without orders.sql, checkout shows an error and the dashboards say orders.sql has not been run.

How ordering works
  - cart.html > Checkout (live mode only) > checkout.html. Not logged in? You are sent to login and brought back.
  - Choose Pickup (pay on pickup) or Delivery (pay on delivery, address required), phone, notes, then Place order.
    NO online payment. Carriacou Connect Pay comes later.
  - The browser calls the database function place_order(). It re-reads every price from the products table
    (the browser never sends prices), rejects the whole cart if any item is missing/inactive, and creates ONE
    order per vendor, each with an item snapshot (name, unit price, qty, line total) and a history row.
  - Consumers cannot insert orders directly; only place_order() creates them.

Security / rules (all enforced in the database, not just the browser)
  - Consumers read only their own orders; vendors read only orders for their own business; nobody can delete.
  - Clients can update ONLY the status column. A trigger enforces who may move where:
      consumer:  placed -> cancelled
      vendor:    placed -> confirmed | cancelled;  confirmed -> ready | cancelled;
                 ready -> completed (pickup) or out_for_delivery (delivery) | cancelled;
                 out_for_delivery -> completed | cancelled.  completed / cancelled are final.
  - Every status change is recorded in order_status_history (who, when) and updates status_updated_at.
  - Vendors cannot change totals, items, customer details.  Admin / SQL editor changes are unrestricted.

New / changed files
  checkout.html      new checkout page + confirmation (logic in app.js)
  dashboard-consumer.html (auth.js)  Orders tab (list, detail, timeline, cancel while placed), Profile tab
  dashboard-vendor.html   (auth.js)  Products tab + Orders tab (filter by status, NEW badge, status buttons)
  account.html       profile now includes delivery address
  cc.js              order helpers (status pills, timeline, safe "next" redirect); version text v0.4
  supabase/orders.sql  see above;  style.css  v0.4 additions (same look)
Sample mode (no Supabase): checkout / dashboards show a "not switched on" notice; nothing breaks.
Note: the 6 SAMPLE vendors have no owner account, so orders placed with them cannot be processed by anyone.
  Test with a real vendor account's products. Delivery fees are not calculated yet (always EC$0.00).
Testing done (outside the repo, /workspace/cconnect/test): orders.sql run twice against a local Postgres with
  the full permission matrix checked; headless Chrome flows at 390 and 1280 against a mocked Supabase.


=====================================================================
v0.5: TWO-WAY ORDER NOTES (VENDOR <-> CUSTOMER)
=====================================================================
NEW SQL STEP (required once, after orders.sql)
  13. Dashboard > SQL Editor > New query. Paste the whole of supabase/order_notes.sql and Run. Expect "Success".
      Safe to run again. It creates:
        order_notes        id, order_id, author_id, author_role (consumer|vendor), author_name, body (1-1000 chars), created_at
        order_note_reads   who last read the notes of which order (drives the "New note" badge)
        functions          is_order_party(), mark_order_notes_read(order), order_note_summary()
      Without it, the Notes box shows "Notes are not switched on yet" (nothing else breaks).

How it works
  - Vendor dashboard > Orders tab: each order has a "Notes" section (click to open). Customer order page: a
    "Notes with <vendor>" section. Chat style, oldest first / newest at the bottom, shows name, role and time.
  - The note the customer typed at checkout is shown as the first message, marked "with the order".
  - Text box with a 0/1000 counter; Ctrl+Enter sends. The open thread refreshes every ~20 seconds and the
    badges refresh on the same timer. All text is HTML-escaped, so pasted markup shows as plain text.
  - A coral "New note" badge appears on an order (and a gold badge on the vendor's Orders tab) when the OTHER side
    wrote something you have not opened yet. Opening the thread marks it read.
  - Notes are allowed on every order status, including cancelled and completed.

Rules enforced in the database (not just the browser)
  - Only the order's customer and the owner of the order's vendor business can read or write its notes.
  - author_id must be you and author_role must match your side of that order. Name and time are set by the server.
  - Notes cannot be edited or deleted (no UPDATE / DELETE grant or policy).
  - Limits: 30 notes per order in total, and 10 notes per person per minute.
  - pg-safeupdate (Supabase): every UPDATE / DELETE in order_notes.sql has a WHERE clause.

Changed files: supabase/order_notes.sql (new), cc.js (notes widget, version text v0.5), auth.js (vendor + customer
  UI, badges), style.css (v0.5 notes styles), README.txt.
Testing (outside the repo, /workspace/cconnect/test): order_notes.sql run twice on a local Postgres 17 with a
  permission/limit test matrix (pgnotes.mjs); lint_safeupdate.js checks every UPDATE/DELETE has a WHERE;
  notes_flow.js + flows.js headless Chrome at 390 and 1280 against a mocked Supabase.


=====================================================================
v0.6: CARRIACOU CONNECT PAY, *** TEST MODE ONLY (PLAY MONEY) ***
=====================================================================
There is NO payment processor, NO card or bank details and NO real money anywhere in this version. Balances are
fake XCD "play money" created by a Test top-up button. Every Pay screen shows "TEST MODE - play money, not real funds".
Going live with real funds needs legal advice, licensing and Daniel's explicit approval: read ../Pay_Design_Notes.txt.

NEW SQL STEP (required once, after schema.sql, orders.sql and order_notes.sql)
  14. Dashboard > SQL Editor > New query. Paste the whole of supabase/pay.sql and Run. Expect "Success". Safe to run again.
      (orders.sql was also touched in v0.6: it now allows payment_method 'pay_with_wallet' and has the payment guard. You do NOT
       need to re-run it, pay.sql installs the same pieces. If you ever re-run orders.sql, re-run pay.sql after it.)
      Without pay.sql: the wallet page says "pay.sql has not been run", checkout hides the wallet option, nothing else breaks.
  To undo test data in the SQL editor: the ledger is append-only on purpose (see Pay_Design_Notes.txt, "Resetting test data").

What you get
  wallet.html  (logged-in consumers and vendors; nav "Wallet")  balance, wallet code CC-XXXX-XXXX with Copy, QR code of the code,
               Add test money (max EC$500 per top-up and per rolling 24h), Send to another wallet (by code or email, with a
               "send EC$x to <name>?" confirm step), Pay a shop charge (enter a PAY-XXXX-XXXX code), transaction history.
               Vendors also get a business wallet (tab), separate from their personal wallet.
  pos.html     (vendors; linked from the vendor dashboard)  pick products and/or a custom amount, create a charge: shows a code and
               QR that expire after 15 minutes; the screen flips to PAID when the customer pays; cancel anytime; recent charges.
               v1 flow: customer opens Wallet > "Pay a shop charge", enters the code (or scans the QR, which opens wallet.html?pay=CODE).
  pay.js       logic for wallet.html and pos.html;  vendor/qrcode.js  QR generator (qrcode-generator 2.0.4, MIT, runs in the browser)
  checkout     new "How do you want to pay?": pay the vendor yourself (as before) OR "Pay with wallet (test)": places the order(s) and
               pays them in one all-or-nothing database call. Orders show Paid / Unpaid / Refunded. An unpaid order can be paid later
               from its order page. Vendors see a Paid badge and a "Refund (test)" button. Cancelling a PAID order refunds it automatically.

Database (supabase/pay.sql)
  wallets        one per user, one per vendor business, plus one hidden system "test mint". balance_cents integer, never negative.
  transactions   APPEND-ONLY double-entry ledger (type topup_test | transfer | order_payment | refund | adjustment; from_wallet, to_wallet,
                 amount_cents > 0, status, order_id, test_mode must be true). Updates, deletes and truncate are blocked for EVERYONE.
                 Test top-ups are mint -> wallet, so SUM(user+vendor balances) = SUM(test top-ups) always.
  pay_requests   POS charge requests.   pay_attempts  failed lookups, for rate limiting.
  orders         + payment_status (unpaid | paid | refunded), paid_at; payment_method may now be pay_with_wallet. place_order() is unchanged.
  Functions (all SECURITY DEFINER, logged-in only): ensure_wallets, test_topup(cents,key,wallet), transfer_wallet(to,cents,note,key,from),
    wallet_preview(code), wallet_history(wallet,limit,before), pay_orders(ids,key), pay_order(id,key), refund_order(id),
    create_charge(cents,note,items), cancel_charge(id), charge_preview(code), pay_charge(code,key,from), pay_limits(), pay_reconcile() (admin).
  Reconciliation (SQL editor):  select public.pay_reconcile();   or   select * from public.pay_reconciliation;
    "ok": true means every wallet equals its ledger credits minus debits, none is negative and total balances = total test top-ups.

Rules enforced in the database (not just the browser)
  - Clients cannot INSERT/UPDATE/DELETE wallets, transactions or charges, and cannot change an order's payment columns. Money moves only inside the functions.
  - Each move locks both wallets in id order (no deadlocks, no double spend), refuses overdrafts, amounts < EC$0.01, over EC$2,000 per transfer / charge,
    balances over EC$100,000, and sending to your own wallet. Amounts are integer cents.
  - Idempotency: pass a key (the web pages do) and a repeated request returns the first result instead of moving money twice. Same key with a different
    request is refused. An order can only ever be paid once and refunded once (unique indexes), even under concurrent taps.
  - Privacy: Row Level Security shows you only your own wallets and transactions. Recipients are shown as a masked label ("Bob G." or the business name).
    Unknown recipient (code or email) always gives the same "not found" answer and is rate limited (10 misses per 10 minutes). Email lookup is accepted
    for sending but the preview step refuses email probing. 20 transfers per 10 minutes per user.
  - A refund comes out of the vendor wallet. If the vendor has moved the money away, the refund (and cancelling that paid order) is refused with a clear message.
  - pg-safeupdate: every UPDATE / DELETE in pay.sql has a WHERE clause.

Testing done (outside the repo, /workspace/cconnect/test)
  pgpay.mjs  (126 checks): pay.sql run twice on local Postgres 17, then balances/ledger invariants, 30 concurrent transfers, opposing transfers (deadlock),
             concurrent idempotent requests, concurrent top-up cap, concurrent pay_order and pay_charge, overdraft, zero/negative/null/huge amounts, self transfer,
             idempotency, RLS leak checks, refunds, auto-refund on cancel, POS charges (expiry, cancel, double pay), ledger immutability, reconciliation + tamper detection,
             re-running orders.sql then pay.sql.   pgupgrade.mjs: v0.5 database upgraded to v0.6 with an existing order.   lint_safeupdate.js: PASS.
  pay_flow.js (96 checks) + flows.js + notes_flow.js: headless Chrome at 390 and 1280 against a mocked Supabase, no JS errors. Screenshots in ../shots/.
  NOT tested against the real Supabase project yet (as with every earlier step): expect small fixes once pay.sql has been run there.

Changed files: supabase/pay.sql (new), supabase/orders.sql (payment constraint + guard), wallet.html, pos.html, pay.js, vendor/qrcode.js (new),
  cc.js (nav Wallet link, test banner, money helpers, v0.6 text), app.js (checkout), auth.js (order pages, vendor refund + POS link), style.css, README.txt.


=== v0.7: Order PDF export (no SQL changes, nothing to run in Supabase) ===
  Customers: "Download PDF" on the order detail page.  Vendors: "Download PDF" on each order in the Orders tab, plus
  "Export these N orders (PDF)" which makes a one-table summary of the orders currently shown (respects the status filter).
  File names: CC-001001.pdf (order number); summary = CC-orders-YYYY-MM-DD.pdf.
  PDF contents: header/logo text, order number, date, status, vendor, customer/contact, fulfilment, delivery address (or pickup place),
    order instructions, items table (qty, unit price, line total), subtotal, delivery fee, total in XCD, payment method + status
    (marked TEST MODE for wallet payments), status history, order notes thread, footer with generated time and page numbers, and a
    "Sample/Test data" note for wallet-paid orders or SAMPLE vendors. Long item lists and notes continue across pages.
  How: generated in the browser by jsPDF 4.2.1 (MIT) vendored in vendor/jspdf.umd.min.js (licence: vendor/jspdf-LICENSE.txt), loaded only when
    a PDF is requested. No CDN, no server, nothing uploaded. orderpdf.js holds the layout; buttons are wired in auth.js.
  Privacy: uses only rows the signed-in user can already read (orders, items, history, notes via Row Level Security). A vendor PDF includes
    the customer's order contact name/phone and delivery address (as the Orders tab already shows); a customer PDF has their own.
  Text is sanitized: control characters removed, characters outside the standard PDF font set (e.g. emoji, CJK) print as "?". No HTML is
    ever interpreted.
  Tests: test/pdf_flow.js (headless Chrome 390 and 1280, mocked Supabase: downloads, pdftotext checks, 6-page long order, no JS errors).
  Changed files: orderpdf.js (new), vendor/jspdf.umd.min.js + jspdf-LICENSE.txt (new), auth.js, dashboard-consumer.html, dashboard-vendor.html, style.css, README.txt.


=== v0.8: BASIC vendor analytics (every plan) + optional stock tracking ===
SQL TO RUN (Supabase > SQL Editor > New query, paste the whole file, Run; safe to re-run):
    supabase/analytics.sql
  Run order on a fresh project:  schema.sql > seed.sql > storage.sql > orders.sql > order_notes.sql > pay.sql > analytics.sql
  Existing project (v0.7): just run analytics.sql. Re-running orders.sql / pay.sql afterwards is safe (they never touch the stock
  triggers or analytics functions; place_order is unchanged). The website works without it, except the Analytics tab shows
  "Analytics is not switched on yet" and saving a product with a stock quantity is refused until the SQL has been run.

Vendor dashboard > new Analytics tab (analytics.js)
  Date range: Today / This week (Mon-Sun) / This month / Last 30 days / Custom. Days are Grenada days (America/Grenada, UTC-4).
  KPI cards: orders, revenue, average order, refunded, cancelled. Daily revenue bar chart (inline SVG, weekly bars over 92 days, no libraries).
  Best sellers and slowest sellers (active products with no sales count as slowest). Payment methods (pickup / delivery / wallet) with share,
  plus refunds. Wallet card (TEST MODE play money): balance, money awaiting payment, wallet-paid orders still open. Low-stock alerts with an
  "Update stock" shortcut. Transaction history (orders + wallet ledger rows) with Export CSV.
  Definitions (the three groups never overlap): refunded = payment_status 'refunded'; cancelled = cancelled and not refunded (excluded from
  sales); sales = everything else (placed to completed). Revenue = order totals of sales. Average = revenue / sales orders.
  CSV: UTF-8 with BOM (opens in Excel), RFC-4180 quoting, text cells starting with = + - @ tab or CR get a leading ' (formula-injection guard).
Stock tracking: products.stock_qty (blank/NULL = not tracked) and low_stock_threshold (default 5), in the product form.
  Placing an order takes stock out in the same database transaction; not enough stock rejects the whole order with a clear message
  (checked under 20 concurrent buyers: never oversold, no deadlocks). Cancelling an order (customer or vendor, paid or not) gives back exactly
  what was taken, once. A wallet refund WITHOUT a cancel does not restore stock (the goods were handed over). Orders placed before
  tracking was switched on never add stock back. POS charges (pos.html) are free-amount charges, not product orders, so they do not touch stock.
Database (supabase/analytics.sql): columns products.stock_qty, products.low_stock_threshold, order_items.stock_deducted; statement-level trigger
  on order_items (take stock; locks products in id order with FOR NO KEY UPDATE) and a trigger on orders (give back on cancel);
  functions vendor_sales_summary(from,to), vendor_top_products(from,to,limit), vendor_payment_breakdown(from,to), vendor_low_stock(),
  vendor_wallet_overview(), vendor_transactions(from,to,limit). All SECURITY INVOKER (Row Level Security applies) and additionally filtered to
  businesses owned by the caller (auth.uid()), so even an admin sees only their own business here. Logged-in only. Every UPDATE has a WHERE (pg-safeupdate).
Tests (outside the repo, /workspace/cconnect/test): pgan.mjs (75 checks: v0.7 -> v0.8 upgrade with existing orders, all SQL twice and in re-run orders,
  hand-computed totals, Grenada midnight edge cases, session-timezone independence, vendor isolation, anon denied, stock race, deadlock check,
  cancel/refund/multi-vendor rollback), pgfresh.mjs (fresh install, whole sequence twice), lint_safeupdate.js PASS,
  analytics_flow.js (headless Chrome 390 + 1280, mocked Supabase, CSV injection, stock form, empty/sample/missing-SQL states) plus the existing
  flows.js, pay_flow.js, notes_flow.js, pdf_flow.js all pass. Screenshots: ../shots/analytics_*.png, products_stock_*.png.
  NOT yet run against the real Supabase project.
Changed files: supabase/analytics.sql (new), analytics.js (new), auth.js (tab, stock field and column), dashboard-vendor.html, style.css, cc.js (version text), README.txt.
Not in this step: stock is not shown to shoppers yet (an out-of-stock item can be put in a cart; checkout then explains it); Standard/Advanced/Premium analytics.

==================================================================================================
v0.9: SUBSCRIPTION TIERS (TEST MODE, NO REAL BILLING) + STAFF ACCOUNTS AND PERMISSIONS
==================================================================================================
Run order in the Supabase SQL editor: schema -> orders -> order_notes -> pay -> analytics -> staff.sql (new, idempotent, safe to re-run).
  If you ever re-run an older SQL file after staff.sql, run staff.sql again (older files restore owner-only rules).
  The site still works without staff.sql (owner-only, v0.8 behaviour, built-in limits); Team tab and admin page need it.
Plans (supabase table tier_limits, UI in tiers.html): Lite (10 products, no team), Standard (1 owner + 2 staff), Plus (5 staff),
  Pro (5 staff + 2 sub-admins, unlimited products), Enterprise (variable seats via admin override). Prices are not announced: billing is NOT live.
  Vendors cannot change their own tier (trigger). They press "Request upgrade"; a platform admin approves in admin.html. Downgrades that would
  exceed the new limits are blocked with an explanation (remove X staff / products first).
Roles per business: Owner (vendors.owner_id, full access) / Sub-admin / Staff. Permission matrix:
  Staff     : view+update orders, order notes, POS, view products
  Sub-admin : staff + edit products, refunds/cancel paid orders, analytics (read-only view of business wallet)
  Owner     : sub-admin + team, plan, business profile, wallet spending
Invites (no email is sent): owner creates an invite bound to an email; a one-time link/code (CCI-XXXXX-...) is shown once and shared by hand.
  Stored only as a hash, expires in 7 days, single use, brute-force throttled. The invitee signs up/logs in with that email and opens
  accept-invite.html. Seat and sub-admin limits are enforced by DB triggers (not just the UI). Owner can pause, restore, change role, remove.
  Append-only audit log (activity log in the Team tab).
Platform admin: in the SQL editor run   update profiles set role='admin' where id='<user uuid>';   then open admin.html
  (list vendors, approve/decline requests, set tier, Enterprise seat overrides).
New files: supabase/staff.sql, team.js, tiers.html/.js, accept-invite.html/.js, admin.html/.js. Changed: cc.js, auth.js, pay.js, style.css, dashboard-vendor.html.
Tests (outside repo, /workspace/cconnect/test): pgstaff.mjs (285 checks: both SQL orders twice, v0.8 upgrade with data, fresh install, limits,
  every role x every action, escalation attempts, invite abuse, RLS isolation), pgfresh.mjs, lint_safeupdate.js, staff_flow.js (headless Chrome 390+1280),
  plus all earlier suites. Screenshots: ../shots/staff_*.png, tiers_*.png, admin_*.png.
Caveats: plans are test mode only; staff sign up as ordinary accounts; owner cannot also be staff elsewhere; no owner transfer; invites shared manually;
  multi-location, dedicated support and business analytics beyond Basic are flags only (not built); NOT yet run against the real Supabase.

=====================================================================
v1.0: PRODUCT PHOTOS BY PLAN + BULK PRODUCT UPLOAD
=====================================================================
SQL RUN ORDER (Supabase SQL editor, each file once, in this order):
  schema.sql, seed.sql, orders.sql, order_notes.sql, pay.sql,
  analytics.sql, staff.sql, storage.sql, then supabase/photos.sql (NEW).
photos.sql is safe to re-run. RE-RUN IT whenever schema.sql, staff.sql or
storage.sql is re-run (they redefine vendor_plan and the storage policies).

PHOTOS PER PRODUCT (tier_limits.max_photos)
  Lite 1, Standard 1, Plus 3, Pro 3, Enterprise 5.
  Enforced in the database (trigger), not just the page. products.image_url
  stays as the cover photo (first photo). Existing image_url values are
  migrated automatically. On a downgrade, extra photos are KEPT but no more
  can be added until the vendor removes some (a notice is shown).
  Product form: add several photos, reorder, set cover, remove.
  Product page: swipeable gallery with thumbnails.

BULK UPLOAD (Dashboard > Products > "Bulk upload / export")
  Who: owner and sub-admin (products_edit). Staff do not see it.
  Template: templates/products_template.csv (also a button on the page).
  Columns: sku, name, description, category, price_xcd, stock_qty,
           low_stock_threshold, cost_price, active, image_url
  Files: .csv (Excel CSV, UTF-8 BOM, ; or tab delimiters ok) and .xlsx.
         Old .xls is not supported (save as CSV). Max 20,000 rows / 8 MB.
  Preview shows each row's problems, duplicates, and the plan-limit check
  ("would exceed your plan limit by N": import only the first N, or nothing).
  Modes: add new only / update existing (match by sku, else name) / both.
  Update mode leaves blank optional cells unchanged.
  Imports in batches of 200 via bulk_upsert_products (SECURITY DEFINER,
  500 rows max per call, race-safe cap). Safe to re-run the same file.
  Error report CSV and a full product export (same format) are provided.
  image_url in a bulk file only applies to products that have no photos yet.
  cost_price is stored since v1.1 (private; see STANDARD ANALYTICS). Blank on
  update keeps the existing cost. If standard_analytics.sql has not been run,
  the cost column is ignored.

NEW FILES: photos.js, bulk.js, templates/products_template.csv,
           supabase/photos.sql


=====================================================================
v1.1  STANDARD ANALYTICS  (supabase/standard_analytics.sql)
=====================================================================
SQL RUN ORDER (each file is safe to re-run):
  schema.sql, seed.sql, storage.sql, orders.sql, order_notes.sql, pay.sql,
  analytics.sql, staff.sql, photos.sql, standard_analytics.sql
  RE-RUN standard_analytics.sql LAST whenever any earlier file is re-run
  (re-running schema.sql re-grants the products table, which would expose
  the private cost_price column again; the last file re-hides it).
  It never redefines place_order, create_charge, bulk_upsert_products,
  vendor_plan or role_perms, so re-running those files cannot undo it.

WHO: Standard, Plus, Pro, Enterprise. Lite sees 8 locked example cards and an
  Upgrade button. Enforced in every database function (vendor plan + analytics
  permission = owner or sub-admin), not only the page. Staff see nothing.
  Campaigns are available on every plan (owner/sub-admin).

FEATURES (Analytics tab, same date range as the basic analytics)
  Profit per product: revenue - cost, margin %. Cost is snapshotted per order
    line (order_items.unit_cost_xcd); old orders stay blank and are shown as
    "no cost". Product form has a private Cost price field; bulk upload and
    export carry cost_price. products.cost_price is hidden by column-level
    grants: shoppers and the page never read it (client never uses select *).
    Owner/sub-admin read it through vendor_product_costs().
  Sales trends: 12 months, month-over-month and year-over-year (like-for-like
    first N days when the current month is partial).
  Peak days/hours + heat map, Grenada time (America/Grenada, UTC-4).
  Seasonality: tourist season Dec-Apr vs off-season, revenue per day.
  Staff sales: orders accepted/completed/cancelled per team member (from the
    status history), POS charges per member (pay_requests.created_by), POS
    shift rows, and a daily cash-up (cash orders completed that day + POS
    wallet payments). Wallet money is TEST money; the test banner stays.
  Customers: new vs returning, repeat rate, top 10. Vendors only see people
    who ordered from them; phone shows only the last 4 digits.
  Campaigns: Campaigns tab (name, headline, code, % off, dates, featured,
    active, max uses, one use per customer). Featured + running campaigns show
    as a banner on the home page (code is never shown there). Shoppers enter
    the code at checkout; check_campaign_code previews, place_order_with_code
    places the order and the discount is applied inside the database insert
    (trigger), on that vendor's items only, rounded to cents. One code per
    order, no stacking. Expired/paused/unknown codes are refused; max uses is
    race-safe (row lock); code guesses are rate-limited. Campaign results
    report: orders, revenue, discount given, customers.
  Tax and license: owner sets rate %, inclusive flag, license number/expiry.
    The rate is snapshotted on each order; orders before a rate was set use the
    current rate. Inclusive: tax = total*r/(100+r); exclusive: total*r/100 (the
    checkout does not add tax). CSV and PDF (jsPDF) download. Label: "summary
    for your records, not official tax advice". License expiry reminders.

NEW FILES: analytics_std.js, campaigns.js, supabase/standard_analytics.sql
TESTS (test/): pgstd.mjs (upgrade from v1.0 with data, 215 checks),
  pgstd_fresh.mjs (fresh install + re-run orders), std_flow.js + mock_std.js
  (Chrome 390/1280), lint_safeupdate.js. All earlier suites still pass.
CAVEATS: test/pgtest.mjs (legacy) already failed before v1.1 (auth schema
  exists). Amounts are EC$; all wallet payments remain test mode.


=====================================================================
v1.2: PLATFORM-LEVEL ANALYTICS FOR THE OPERATOR (platform admin only, TEST MODE)
=====================================================================
Where: admin.html has three tabs: "Plans & requests" (as before), "Analytics" and "Settings". Deep links: admin.html#analytics, admin.html#settings.
Who:   only accounts with profiles.role = 'admin'. The database re-checks this inside every function; vendors, staff, consumers and
       logged-out visitors are refused ("Platform admins only"). The page itself also says "for platform admins only".

New files
  supabase/platform_analytics.sql  4 config tables + 10 SECURITY DEFINER functions (admin_pa_*), idempotent, ends with notify pgrst
  platform.js                      the Analytics and Settings views (inline SVG charts, CSV export)
  admin.html / admin.js / style.css  tabs + styles

SQL TO RUN (once, in Supabase SQL Editor, AFTER standard_analytics.sql; safe to re-run; re-running it keeps your settings)
  supabase/platform_analytics.sql
Run order for everything: schema, seed, storage, orders, order_notes, pay, analytics, staff, photos, standard_analytics, platform_analytics.
It redefines no earlier function. If you ever re-run an earlier file, run platform_analytics.sql last again anyway. Then refresh the site.

What the Analytics tab shows (choose This week / This month / Last 30 / Last 90 days / custom range; days are Grenada days, America/Grenada)
  Island GMV (orders), order count, average order, cancelled/refunded totals, daily GMV chart
  Wallet volume and the Platform fee ESTIMATE (see below) are shown only while wallet_mode is 'test'; hidden while the wallet is off
  Growth: businesses and consumers (total, new, active), 12-month charts of new businesses, new consumers, active businesses
  Plan mix and TEST-MODE subscription revenue estimate from placeholder prices; churn (downgrades, removed businesses, upgrades)
  Category demand: orders, units and revenue per product category
  Top businesses by GMV; low-activity businesses
  Fraud / anomaly flags (rule-based hints, not proof)
  A "Download CSV" button on each section (spreadsheet formula-injection safe, UTF-8 with BOM)

Definitions (so the numbers can be checked by hand)
  Sample businesses (is_sample) are left out of every figure.
  Sales = orders created in the range that are not cancelled and not refunded. GMV = sum of their total_xcd (after campaign discounts, includes delivery fee).
  Cancelled = status cancelled. Refunded = not cancelled but payment_status refunded. Shown separately, not in GMV.
  Wallet volume = order payments + POS charges + person-to-person transfers. Top-ups and refunds are not volume.
  Category revenue = line totals before campaign discounts, by the product's category; an order with two categories counts once in each; a deleted product shows as "Unknown".
  Active business / consumer = at least one sale in the range (months in the charts: that month).
  Churn: downgrades come from the audit log (tier_changed to a lower plan); removed businesses are audit-log vendor ids whose business row no longer exists,
  dated by their last audit entry (approximate). churn % = (downgraded + removed) / businesses that existed at the start of the range.

Platform fee (ESTIMATE ONLY, NOTHING IS CHARGED OR MOVED) — v1.22.1
  This is the old test-wallet fee estimate, not the live per-order fees (1% card / 2% pay on pickup, set on Funds & exits).
  While platform_flags.wallet_mode is 'off' (the live default since the customer wallet was parked), the Settings card and the
  analytics estimate / wallet-volume figures are hidden. When wallet_mode is 'test', Settings tab shows "Platform fee (test wallet)".
  Default 0%. Allowed 0 to 30, two decimals. Estimated per item as round(amount x rate in force when it was paid / 100, 2), then summed.
  Items = parked test-wallet paid orders (by paid_at, still paid, not refunded) + paid POS charges. Cash, card and pay-on-pickup orders
  are not counted. The rate in force comes from platform_fee_history (append-only), so changing the rate never rewrites earlier months.
  Nothing is written to orders, wallets or the ledger.

Subscription revenue estimate
  Settings tab > Plan prices. The defaults (Lite 0, Standard 30, Plus+ 60, Pro 120, Enterprise 300 EC$/month) are PLACEHOLDERS, shown with a "placeholder" label until you edit them.
  Estimate = businesses on each plan x price. There is no billing.

Fraud / anomaly flags (Settings tab > Flag thresholds; all thresholds editable within safe limits; value >= 2x threshold = high)
  large_order         one order total >= EC$1500
  order_velocity      one customer places >= 6 orders inside any 24-hour window (counts cancelled ones too)
  large_transfer      one person-to-person wallet transfer >= EC$1000
  transfer_velocity   one person makes >= 10 transfers inside any 24-hour window
  cancel_refund       one customer has >= 3 cancelled/refunded orders in the range AND >= 50% of their orders in the range
  failed_codes        one person has >= 6 failed code lookups (unknown wallet/charge code). pay.sql deletes these log rows after 1 day, so this rule only sees about the last 24 hours.
  Also: low activity = at most 0 orders in the range for businesses at least 14 days old (editable).

Privacy
  Aggregates and BUSINESS names only. Customers appear only as a masked id ("user-" + 8 hex characters of an md5 hash: stable, not reversible). Order numbers appear on large-order
  flags. No customer names, emails, phones or addresses are returned by any admin_pa_* function. Owner emails are not returned either.

Security notes
  Every admin_pa_* function: SECURITY DEFINER, search_path pinned, first line checks the platform admin, REVOKE from public and anon, GRANT to authenticated (needed so the admin's browser can call it).
  The four platform_* tables have RLS on, no policies and no grants: not even the admin can read or write them directly, only through the functions.
  Settings changes are audited in audit_log (platform_fee_changed, platform_tier_price_changed, platform_flag_changed).
  All UPDATE statements have a WHERE (Supabase pg-safeupdate).

Tests (supabase/*.sql on local Postgres + headless Chrome; see test/ folder)
  test/pgpa.mjs        upgrade from v1.1 with data, SQL twice, hand-verified numbers, timezone edges, flags, settings, access control
  test/pgpa_fresh.mjs  fresh install x2, each earlier file re-run then platform_analytics, empty database
  test/pa_flow.js      Chrome 390 and 1280 px with a mock: tabs, charts, CSV, settings, refusal for non-admins, no JS errors
  test/lint_safeupdate.js  every UPDATE/DELETE has a WHERE


=====================================================================
v1.3: ADVANCED (Pro and Enterprise) and PREMIUM (Enterprise only) vendor analytics
=====================================================================
SQL TO RUN (Supabase > SQL Editor > New query, paste the whole file, Run; safe to re-run):
  supabase/advanced_analytics.sql   (run it LAST)
Full run order: schema, seed, storage, orders, order_notes, pay, analytics, staff, photos, standard_analytics, platform_analytics, advanced_analytics, admin_customers (v1.4).
Until it is run, the dashboard shows "Advanced analytics is not switched on yet" instead of the reports. Refresh the browser afterwards.

Who can see what (enforced in the database, not only in the browser)
  Advanced: Pro and Enterprise plans.   Premium: Enterprise plan only.
  Owner and sub-admin can read the reports (staff cannot). Only the owner can add or delete expenses and save the dashboard layout.
  The plan comes from tier_limits.rank (Pro = 4, Enterprise = 5). A lower plan, a non-member, staff, a customer or a logged-out visitor gets an error
  ("PLAN_REQUIRED..." for plan, a permission error otherwise). The dashboard shows a locked list with an Upgrade button instead.
  This follows the plan in Analytics_Tier_Plan.txt, but with the tiers, not an add-on: there is no billing, so a paid add-on could not be sold yet.

Advanced reports (Analytics tab, below the Standard sections)
  Sales forecast and cash flow   weekday averages from the last 12 weeks, next 7 and 28 days, low/high range. Needs 14 days of history. A simple ESTIMATE.
  Profit and loss                by month: revenue, discounts, cost of goods (cost price saved on each order line), expenses, net profit. CSV + PDF.
  Expense tracking               owner enters rent, wages, utilities, transport, marketing, fees, equipment, other. Do NOT enter stock purchases (already counted as cost of goods).
  Inventory                      stock value at cost and selling price, turnover, days of stock, reorder suggestion (delivery days + days to keep). CSV + reorder PDF.
  Customer lifetime value        spend per customer, segments (champion, loyal, new, one-time, at risk, lapsed), phone-origin local/overseas as a PROXY only.
  Accounting export              QuickBooks, Xero and a generic journal CSV (layouts not tested against the live software).
Premium reports (Enterprise)
  Benchmarking                   median and middle-half range of similar businesses (same category). Needs at least 5 peers, so it may say "not enough" at first. Never shows another business.
  Pricing and discount insights  rules-based: raise price / discount / hold, plus a before-and-during check of each campaign. Not price elasticity.
  Fraud monitor                  refund rate, repeat cancellers, big first orders, shared phones, order bursts. Flags are prompts to check, not proof. No chargebacks exist (play money).
  Credit-readiness score         100-point checklist (history, steady sales, growth, clean orders, repeat customers, expense records, costs known, licence). NOT a real credit score.
  Data export                    all orders and order lines as CSV.
  Custom dashboard               choose, hide and re-order the 11 report cards (saved per business, owner only).
All CSV files are formula-injection safe (cells starting with = + - @ are prefixed with '). Dates and months use Grenada time (UTC-4). Charts are inline SVG.

NOT built (the data or infrastructure does not support it)
  Scheduled email reports (no email sending or scheduler), multi-location comparison (no locations in the data; staff comparison already exists in Standard),
  price elasticity (too little price variation), chargebacks (no card payments), API access (no API keys), buying the add-on (no billing).

Database (supabase/advanced_analytics.sql)
  Tables: vendor_expenses (RLS, 20,000-row cap, date and text checks), vendor_dashboard_prefs (Enterprise only, validated widget list).
  Functions (all SECURITY DEFINER, search_path pinned, REVOKE from public/anon, GRANT to authenticated): vendor_forecast, vendor_pnl, vendor_inventory_report,
  vendor_clv_report, vendor_accounting_export, vendor_benchmark, vendor_pricing_insights, vendor_fraud_monitor, vendor_credit_readiness, vendor_data_export.
  No existing function is redefined, so re-running earlier files does not undo it. Every UPDATE/DELETE has a WHERE (pg-safeupdate). Ends with notify pgrst, 'reload schema'.

Changed files: supabase/advanced_analytics.sql (new), analytics_adv.js (new), analytics.js, analytics_std.js, orderpdf.js (report builder), dashboard-vendor.html, style.css.
Tests (outside the site folder, test/):
  test/pgadv.mjs        289 checks, upgrade or fresh (MODE=fresh): tier x function gating matrix, non-member/staff/customer/anon denied, hand-verified numbers, Grenada midnight edges
  test/pgadv_fresh.mjs  fresh install, all earlier files re-run then advanced_analytics, and advanced_analytics twice
  test/adv_flow.js      Chrome 390 and 1280 px with test/mock_adv.js: locked states, Pro vs Enterprise cards, expenses, CSV injection, PDFs, customize, no JS errors


=====================================================================
v1.4: PLATFORM ADMIN CUSTOMER MANAGEMENT (admin.html > Customers tab)
=====================================================================
SQL TO RUN (Supabase > SQL Editor > New query, paste the whole file, Run; safe to re-run):
  supabase/admin_customers.sql   (run it LAST; adds nothing to earlier files, so re-running those does not undo it)
Full run order: schema, seed, storage, orders, order_notes, pay, analytics, staff, photos, standard_analytics, platform_analytics, advanced_analytics, admin_customers.
Until it is run, the Customers tab says "Customer management is not switched on yet". Refresh the browser afterwards.

What the platform admin (profiles.role = 'admin') can do
  List       searchable (name, email or phone; % and _ are plain characters), filter by status and by Customers / Vendor accounts / Everyone, 25 per page.
             Shows name, email, phone, status, joined, order count and wallet balance (play money, read-only). Admin accounts are never listed.
  Detail     profile, order history (latest 10 + totals), wallet summary (balance, received, sent, latest 10 transactions: READ-ONLY, no money movement),
             businesses owned, and the admin history of that person (who did what, when, why, before and after).
  Edit       name, phone, address and internal admin notes (notes are visible to admins only). A reason is required. Email is managed by sign-in and cannot be changed.
  Suspend / reactivate   with a reason. No one is deleted (no service_role key is used); suspending is the "deactivate" option. Anonymising is not offered.
  Role       switch between Customer (consumer) and Vendor account only. NOT possible from the website: granting admin, changing an admin (including yourself or the
             last admin: admin accounts are refused by every function), or making someone a customer while they own a business.

What suspension does (enforced in the DATABASE with triggers, so it also stops people who are already logged in, and a hand-made request)
  orders         BEFORE INSERT trigger: a suspended customer cannot place an order (place_order, place_order_with_code, anything else).
  transactions   BEFORE INSERT trigger: no top-up, transfer, wallet payment of an order or POS-charge payment when the logged-in user is suspended or the paying wallet
                 is theirs; nobody can top up or transfer INTO a suspended person's wallet. Refunds and other money owed back to them are still allowed.
  pay_requests   BEFORE INSERT trigger: a suspended person cannot create a POS charge.
  Error text starts with 'ACCOUNT_SUSPENDED:' (errcode 42501). The site shows: a red banner under the header on every page, a message on the login page after logging in
  (with a Continue button), and on checkout the message plus a disabled Place order button. They can still log in, browse and edit their own profile.
  The suspended person sees a generic message; the reason you typed stays internal (admin only). Reactivating removes the block at once.
  Not blocked on purpose: reading their own data, cash orders already placed (the vendor still sees them), vendor-side order handling by the vendor's other staff.
  Known side effect: a suspended vendor owner cannot cancel a wallet-paid order or refund it (that needs a ledger move). Reactivate first.

Privacy: the admin sees email and phone on this screen because they operate the platform. Everywhere else (platform analytics etc.) people stay masked, unchanged.
Audit: every change writes one row to audit_log (actor_id = the admin, target_user_id = the person, action customer_edited / customer_suspended / customer_reactivated /
  customer_role_changed, details = {reason, before, after}). The log is append-only. Only admins can read these rows (vendor owners cannot).

Database (supabase/admin_customers.sql)
  Table: profile_admin (status, reason, admin notes; RLS on, no policies, no grants).
  Functions, all SECURITY DEFINER with pinned search_path, REVOKE from public/anon, GRANT to authenticated: admin_cust_list, admin_cust_get, admin_cust_update,
  admin_cust_set_status, admin_cust_set_role (each starts with the platform-admin check; anyone else gets "Platform admins only"), and my_account_status (a person's OWN status only).
  Internal helpers and trigger functions are not callable by clients. Every UPDATE/DELETE has a WHERE (pg-safeupdate). Ends with notify pgrst, 'reload schema'.

Changed files: supabase/admin_customers.sql (new), customers.js (new), admin.html, admin.js, cc.js (suspension banner + CC.acctStatus), auth.js (login message), app.js (checkout),
  pay.js (message wording), style.css, README.txt.
Tests (outside the site folder, test/):
  test/pgcust.mjs       114 checks, upgrade or fresh (MODE=fresh): access matrix (vendor, staff, consumer, anon, no login) for every function, list/search/pagination/filters,
                        edit + audit before/after, suspension blocks place_order, place_order_with_code, pay_orders, top-up, transfers in and out, pay_charge, create_charge,
                        refunds still allowed, still enforced after re-running orders.sql, pay.sql, standard_analytics.sql, role rules, audit visibility, ledger reconciles
  test/cust_flow.js     Chrome 390 and 1280 px with test/mock_cust.js: refusal for non-admins, list/search/pages, detail, edit/suspend/role, login/banner/checkout, no JS errors

====================================================================
v1.5: TAX AND DELIVERY FEES AT CHECKOUT  (TEST MODE wallets, no real payments)
====================================================================
New file: supabase/tax_delivery.sql   >>> RUN tax_delivery.sql LAST <<<
Full run order: schema, seed, storage, orders, order_notes, pay, analytics, staff, photos, standard_analytics, platform_analytics, advanced_analytics, admin_customers, tax_delivery.
The file is idempotent. It redefines place_order, vendor_tax_report, vendor_pnl and vendor_accounting_export, so if you ever re-run orders.sql,
standard_analytics.sql or advanced_analytics.sql, re-run tax_delivery.sql afterwards (it is safe to re-run). Existing orders and sample data are untouched.

What it does
  Vendor dashboard > "Delivery & tax" tab (owner and sub-admin only; staff do not see it):
    pickup on/off (pickup is always free), delivery on/off, delivery fee (one flat fee, or per Carriacou area: Hillsborough, L'Esterie, Windward,
    Harvey Vale, Belair, Bogles, Mount Pleasant, Dumfries, editable), optional "free delivery over" amount, VAT registered yes/no, VAT rate
    (blank = platform default), prices include tax or tax added on top, VAT number.
  Admin > Settings > "Default VAT rate" (0 to 30, default 15, reason required, history, audit log 'platform_default_vat_changed').
  Checkout: per vendor the customer chooses pickup or delivery (and an area when the vendor uses areas) and sees Subtotal, Promo, Delivery fee, VAT, Total.
  The numbers shown come from the server (checkout_quote); the order is priced again by the server in place_order. The client never decides an amount.

Money rules (all computed in the database)
  subtotal = sum of round(price x qty, 2)       discount = promo discount           net = subtotal - discount
  delivery fee = 0 for pickup; for delivery the flat fee or the chosen area's fee, and 0 when "free over" is set and net >= that amount (checked AFTER the promo)
  base = net + delivery fee (the delivery fee is taxed like the goods)
  prices include tax:   tax = round(base x r / (100 + r), 2)   total = base
  tax added on top:     tax = round(base x r / 100, 2)         total = base + tax
  not VAT registered:   rate 0, tax 0
  Rounding: ONE rounding per order, on the whole base, numeric round half away from zero, to the cent. Order totals are what the wallet is charged,
  so pay_reconcile stays ok.
  Snapshot on each order: tax_rate_pct, tax_inclusive, tax_xcd, delivery_fee_xcd, delivery_area, vendor_vat_number. Later setting changes never alter past orders.
  Defaults: no settings row = pickup and delivery on, no fee, not VAT registered (tax 0).
Reports: Basic revenue and platform GMV = gross paid. P&L revenue = total minus recorded tax (plus a tax collected line). Tax report: recorded tax where
  saved (source 'recorded'), the old estimate for older orders (source 'estimate'), revenue before tax. Accounting CSV has a tax column and splits "Sales tax payable".
  Forecast, CLV, benchmark and other Advanced reports stay gross. POS charges carry no tax. Admin Analytics has a "Tax and delivery" card (sample vendors excluded).
If tax_delivery.sql is not installed the site falls back to the old single pickup/delivery choice and old place_order.

Tests (test/): pgtd.mjs 137 checks (MODE=fresh 134): hand-verified math, quote = order, wallet debit = total, reconcile, snapshots, access matrix, re-runs.
  td_flow.js Chrome 390 and 1280 with mock_td.js (116 checks, no JS errors). Screenshots shots/td_*.png.


=====================================================================
v1.6: REAL VENDOR ONBOARDING  (TEST MODE wallets, no real payments, NO EMAILS SENT)
=====================================================================
New file: supabase/vendor_onboarding.sql   >>> RUN vendor_onboarding.sql LAST (after tax_delivery.sql) <<<
Full run order: schema, seed, storage, orders, order_notes, pay, analytics, staff, photos, standard_analytics, platform_analytics, advanced_analytics, admin_customers, tax_delivery, vendor_onboarding.
Safe to re-run. If you ever re-run standard_analytics.sql, re-run vendor_onboarding.sql afterwards (standard_analytics.sql redefines public_featured_campaigns, the only earlier function this file redefines).
Everything else is additive: restrictive RLS policies, triggers, new tables, new RPCs. Ends with notify pgrst, 'reload schema'.

What it does
- Public page apply.html ("Sell" in the nav and footer, and on signup). The applicant must be logged in and becomes a PENDING vendor.
  Form: business name, category, island/parish/area, description, phone/WhatsApp, business type, VAT registered + number, ID/registration number (optional),
  pickup/delivery intent, starting tier (default Lite), terms checkbox. vendor-terms.html is a DRAFT FOR LEGAL REVIEW, not final terms.
- Status: pending, changes_requested, approved, suspended, rejected, each with a reason.
  Only APPROVED vendors (with at least one active product, the go-live rule) appear in marketplace, browse, search, product pages and can take orders. Enforced in SQL
  (restrictive RLS on vendors and products, BEFORE INSERT triggers on orders and pay_requests), not just in the browser.
  Owners, members, admins and customers who already ordered still see the vendor. Pending/rejected applicants can log in and edit and resubmit.
  Suspended vendors are hidden, get no new orders, but can still see existing orders.
- GRANDFATHERING: the new vendors.status column defaults to 'approved', so every existing vendor becomes approved on first run. Browser inserts are forced to pending by a trigger.
  Note the go-live rule applies to them too: a vendor with zero active products is not shown publicly.
- Admin > Applications tab: queue with search and status filters, detail view (applicant contact details are admin-only), approve / reject / request changes with reason and tier,
  suspend / reinstate with reason, assign or reassign owner by customer email, sample-vendor hide/show toggle (default visible), history. All audit-logged (actions start with onb_).
  All admin RPCs are SECURITY DEFINER, check _require_platform_admin() and are revoked from public/anon.
- Admin > Vendors tab (vendors.js, like the Customers tab): searchable list, 25 per page, filter by status and plan (columns: business, owner, category, area, status, plan, joined,
  products, orders, revenue). Detail view: profile and application fields, owner and team, products summary, orders summary (revenue excludes cancelled), delivery and tax settings
  (read-only), admin history. Admin can edit the profile (name, description, category, island/area, phone, WhatsApp, VAT registered + number, private admin notes), change plan,
  approve / reject / request changes / suspend / reinstate, assign or reassign the owner, and hide/show sample vendors. EVERY change needs a reason of 3-300 characters and
  writes audit_log with before/after/reason (actions vend_profile_edited, vend_tier_changed, onb_*). Database functions (admin-only SECURITY DEFINER, revoked from public/anon):
  admin_vend_list, admin_vend_get, admin_vend_update, admin_vend_set_tier, admin_vend_decide, admin_vend_assign_owner, admin_vend_set_hide_samples. Table vendor_admin_profile
  (no client access) holds admin notes and category/phone for businesses that have no application row. Admin notes are never visible to vendors or the public.
- SAMPLE vendors: admin "assign owner" converts a sample vendor to a real one.
- Vendor dashboard: onboarding checklist with progress bar (profile/logo, 1 product with photo, delivery and tax settings, pickup/delivery, payment info, staff invite).
  Payment info is text only, stored in vendor_private (owner/sub-admin and admins). No card or bank processing.
- Ownership transfer (Team tab): owner transfers to an existing active staff or sub-admin after typing the business name to confirm. Admin can reassign with a reason.
  Audited; a vendor is never left without an owner. The old owner becomes a sub-admin if a seat is free (otherwise loses access: see caveats).
- Invites: copyable accept link, optional "Email draft" button (opens your own mail app via mailto:), expiry shown, revoke.
- NOTIFICATIONS: the system sends NO email. Status changes are shown in-app. The table notification_queue is a hook only (rows are queued, sent_at stays NULL, nothing reads or sends them).
  A future email sender can poll it.

New / changed files: supabase/vendor_onboarding.sql, apply.html, apply.js, vendor-terms.html, onboarding.js, applications.js, vendors.js; changed admin.html, admin.js, auth.js,
dashboard-vendor.html, cc.js, app.js, team.js, style.css.

Tests (test/): pgonb.mjs 270 checks (upgrade and fresh): grandfathering, access matrix, lifecycle, visibility for anon and consumer, order enforcement, privacy,
  transfer edge cases, reruns. onb_flow.js and vend_flow.js (Vendors tab) Chrome 390 and 1280 with mock_onb.js (no JS errors). lint_safeupdate passes. All earlier suites pass.
  Screenshots shots/onb_*.png and shots/vend_*.png.

Caveats
- Tested on local Postgres 17 and a browser mock only, not on real Supabase. Logo upload (storage) is not covered by the mock.
- Terms are a draft. A suspended vendor's open POS charges cannot be paid; wallet transfers directly to a suspended vendor wallet are not blocked.
- A pending vendor created by a direct browser insert (not via apply) has no application row. Staff of a pending vendor only see a status notice.
- Seat limits can leave the old owner with no access after a transfer/reassign.


v1.7: LIVE UPDATES WITHOUT RELOADING (in-app notifications + Supabase Realtime, free tier)
==========================================================================================
New file: supabase/realtime.sql   >>> RUN realtime.sql LAST (after vendor_onboarding.sql) <<<
Full run order: schema, seed, storage, orders, order_notes, pay, analytics, staff, photos, standard_analytics, platform_analytics,
advanced_analytics, admin_customers, tax_delivery, vendor_onboarding, realtime.
Safe to re-run. It only ADDS a table, functions and AFTER triggers named *_rt_*; it does not redefine any earlier function, so re-running
earlier files never removes it (and re-running it never changes them).

What people see
- A bell in the header (after logging in) with the unread count, a dropdown (open a notification, mark one read, Mark all read),
  and pop-up toasts in the corner. The tab title shows "(3) ..." when there are unread notifications. Sound is OFF by default
  (tick "Sound" in the dropdown; remembered per browser). Toasts are in an aria-live region; the bell has aria-expanded and an
  aria-label with the unread count; Escape closes the dropdown.
- Pages refresh themselves when something changes, without a reload:
  * customer order page: status pill, timeline, payment box (paid / refunded); a note being typed is kept
  * customer order list: status changes, unread-note badges
  * vendor dashboard Orders tab: new orders appear highlighted with NEW, status changes by the customer or by another team member,
    payment and refund changes, note badges; unsent note text and scroll position are kept
  * order notes threads (both sides): new notes appear at once (the 20 s check stays as a fallback)
  * wallet: balance and history update when money arrives (transfer, refund, POS payment); the forms are not touched
  * POS: the charge screen shows PAID as soon as the customer pays (the 3 s check stays as a fallback)
  * admin: Applications list + tab badge, and the Upgrade requests list on Plans & requests (never redrawn while typing)
  * suspension banner appears/disappears when the admin suspends or reactivates the account

Who is told what (all written by database triggers; nobody is ever notified about their own action)
- New order -> business owner + active team members (orders permission). Text: order number, item count, total, pickup/delivery.
- Order status change by the vendor side -> the customer. Change by the customer (cancel) -> owner + team.
- Order paid from a test wallet -> owner + team. Refund -> the customer.
- New order note -> the other side (customer note -> owner + team; vendor note -> customer), with the first 120 characters.
- Money received in a wallet (transfer) -> the wallet owner (sender shown like the wallet history: "Alice A.").
- POS charge paid -> the team member who created it + the owner.
- Vendor application received / resubmitted -> platform admins. Approved / rejected / changes requested -> applicant (with the reason
  the admin wrote for them). Business suspended / reinstated, ownership given -> the owner.
- Upgrade request -> platform admins. Approved / declined -> the requester and owner (the admin's internal note is NOT shown).
- Staff invite accepted -> who sent it + owner.
- Admin suspends / reactivates / edits a person, or changes their account type -> that person (the admin's reason is NOT shown).
- "Silent" rows (not shown in the bell) only tell other open screens to refresh, e.g. another team member moved an order.

Privacy and security
- Table public.notifications: RLS on; people can only SELECT their own rows; no client insert / update / delete. Mark-read only via
  notif_mark_read(ids) / notif_mark_all_read(), which touch the caller's own rows only. Notification text never contains phone
  numbers, addresses, emails or wallet codes.
- Only public.notifications is added to the supabase_realtime publication. orders, order_notes, wallets, transactions and pay_requests
  are NOT published: the browser re-reads the changed record with the normal RLS-protected queries. Supabase Realtime checks RLS for
  every postgres_changes event, so a person only receives their own rows. Replica identity stays DEFAULT (primary key), which is enough
  for INSERT/UPDATE events (we do not use DELETE events).
- Every trigger catches its own errors: a notification problem can never block an order, a note or a payment.

Retention
- notifications_cleanup() deletes READ notifications older than 90 days and silent rows older than 2 days. It runs automatically at most
  once an hour, the next time anyone opens their notifications (notif_list). Unread notifications are kept.

Fallbacks (built in, nothing to set up)
- If Realtime cannot connect (blocked network, outage): the page asks the database for new notifications every 30 seconds and keeps
  trying to reconnect (2 s, 4 s, 8 s ... up to 2 minutes). The dropdown footer shows "Live" or "Checking every 30 s".
  When you come back to a hidden tab it catches up at once.
- If realtime.sql has not been run yet: no bell is shown, and order pages, the vendor Orders tab, the wallet and the admin queues
  quietly refresh every 30 seconds instead.

SUPABASE SETTINGS TO CHECK (one time)
1. Run supabase/realtime.sql in the SQL Editor (last). It adds the table to the supabase_realtime publication for you.
2. Verify in the dashboard: Database > Publications > supabase_realtime: "notifications" should be switched ON (and nothing else needs
   to be on for this site). If the publication shows 0 tables and the toggle is off, switch on public.notifications there.
   Or check with SQL:  select schemaname, tablename from pg_publication_tables where pubname = 'supabase_realtime';
   Expected: public | notifications
3. Realtime itself is on by default in every Supabase project (free tier: 200 concurrent connections, 2 million messages per month,
   far more than this site needs). Leave Realtime Settings > "Allow public access" at its default (ON): the site uses a normal
   channel, and RLS on the notifications table is what keeps each person's rows private. If that switch is turned off, the site
   still works but falls back to checking every 30 seconds.
4. Quick live test: log in as a customer in one browser and as the vendor in another (or a private window). Place an order: the vendor's
   bell and Orders tab update within a second or two. Accept it: the customer's order page changes to Confirmed without a reload.

New / changed files: supabase/realtime.sql, realtime.js (loaded automatically by cc.js after login); changed cc.js (event bus CC.live,
bell slot, notes widget listens), auth.js (consumer + vendor dashboards live), pay.js (wallet + POS live), admin.js and applications.js
(live queues), style.css (bell, dropdown, toasts, highlight). Tests: test/pgrt.mjs, test/mock_rt.js, test/rt_flow.js.

v1.18 SHOP GIFT CARD TRACKER + LIVE HOME PAGE COUNTS
New file: supabase/shop_gift_cards.sql   >>> RUN AFTER shop_layouts.sql (idempotent) <<<
- Vendor dashboard has a new "Gift cards" tab. Plus+, Pro and Enterprise: issue a card (the code is made by the database and is unique in the shop),
  look up by code, redeem part or all, correct or void the card (owner and sub-admins), see the history, and export a CSV. Staff can look up and redeem.
- Lite and Standard see a locked note with an upgrade button. A shop that drops below Plus+ keeps look-up, redeem and void for existing cards, but cannot issue new ones.
- Record keeping only: the shop sells and is responsible for its cards. Carriacou Connect never holds, sells or pays out money for them (wording in the tab and in Vendor Terms 7c).
- Optional: the owner can switch on a balance check on the shop page (balance, status and expiry only).
- Admin > Vendors > open a shop: read-only gift card summary and history.
- Home page: the hero now shows live counts of approved vendors and active items (public_market_counts RPC, two numbers only, samples excluded). If the fetch fails it shows a dash.
New / changed files: supabase/shop_gift_cards.sql, shop_giftcards.js; changed auth.js, app.js, vendors.js, index.html, dashboard-vendor.html, admin.html, vendor.html, vendor-terms.html, style.css.

v1.19 (22 Oct 2026)
- Slogan: "Shop the island, Online" (header, hero, meta/OG tags, manifest).
- Ratings and reviews: run supabase/reviews.sql AFTER supabase/shop_gift_cards.sql. Idempotent. Text and stars only; the server rejects image markup and image links.
- Real photos rule: vendors must tick "These are real photos of this product taken by my shop"; the confirmation and time are stored on the server (set_product_photos_confirmed). Customers can report "Photo doesn't match / stock photo"; admins can hide the image, hide the listing or dismiss.
- PWA: manifest.webmanifest, sw.js (v1.19.0, caches the shell and offline.html only, never Supabase or auth), Add to Home Screen button and iOS steps sheet.

v1.19.1 (22 Oct 2026) - photo labels replace the mandatory real-photos tick
- Run supabase/photo_labels.sql AFTER supabase/reviews.sql (idempotent; not yet run anywhere).
- Every product photo is labelled "Real photo" or "Stock photo" (vendor must choose for each photo, no default). Label, time and user stored per image.
- Shoppers see "Real photo" or "Stock photo – actual item may differ" on cards, the product gallery and the photo viewer.
- CSV-imported and old unconfirmed photos are "Stock photo" until the vendor relabels them; photos confirmed under the old tick become "Real photo".
- Report reason: "Photo labelled real but isn't / doesn't match". Admin can relabel, hide image, hide listing or dismiss.

v1.20 (10 Nov 2026) - financial structure + products grant fix
- Run supabase/financial_v2.sql LAST (after photo_labels.sql). One file, idempotent (tested twice in a row). Not yet run anywhere.
  If you ever re-run schema.sql, standard_analytics.sql, tax_delivery.sql or wallet_repurpose.sql, run financial_v2.sql again after them.
- Grant fix: grant select (image_label) on public.products to anon, authenticated. Without it the live site could not read
  products (42501) and fell back to the sample products.json. app.js now retries without image_label on 42501/permission
  errors and, in live mode, shows "Could not load products right now" instead of passing the sample catalogue off as real.
- Customers pay shops only two ways: pay on pickup (cash / card at the counter / other in person) or pay online by
  credit/debit card (shown, switched off until a card processor is live: platform_flags.card_payments_enabled).
  New RPC place_order_v2(..., p_payment 'pickup'|'card'). Customer wallet retired (wallet_mode forced 'off', wallet RPCs
  revoked, wallet rows refused by triggers). Bank transfer, wallet and gift cards refused as recorded payments.
- Delivery paused behind platform_flags.delivery_enabled (default false): checkout, checkout_quote, place_order*,
  vendor settings ("Pickup & tax" tab) and copy. Saved delivery settings are frozen and kept; pickup forced on.
- CC Points: earned only on platform orders - pay on pickup once the vendor marks the order completed, or card online
  once paid. Nothing for POS/in-person, transfers, sign-ups, the shop's own team, cancelled or refunded orders (reversed).
  Points cannot pay shops; Points Store shop gift cards closed (active cards converted back to points); the Carriacou
  Connect shop for points is "coming soon".
- CC Cash (was "Platform Funds"): vendors only, spent only on Carriacou Connect services/goods: subscription, fees,
  featured/ads, setup, custom layout (new kind 'layout'), Carriacou Connect goods (new kind 'cc_goods').
- Plan payments with CC Cash: vendor_subscription_quote(p_vendor, p_tier) and vendor_pay_subscription(p_vendor, p_tier, p_key).
  Owner only. Renewal (same plan, +1 month after paid-through) or upgrade (plan changes at once, new month from today).
  One transaction under the shop's funds lock: balance check, CC Cash debit, settled bill, plan change and
  vendor_subscriptions row together; too little CC Cash = refused, nothing taken; idempotent by key. UI: CC Cash page
  "Pay for your plan with CC Cash", links from Team & plan and the Plans page.
- Gift card tab: sgc_status(p_vendor) is asked first, so a locked shop with no cards no longer gets a 400 from sgc_list.
- Copy: banner/footer v1.20, home FAQ (#faq), tiers, vendor terms 6/7/7a/7b/7d, rewards, store, wallet, POS, onboarding, apply.
- Admin flags: Delivery switch; wallet test mode and shop gift cards locked off. Card checkout is switched by Payments mode (below).
- MOCK CARD PROCESSOR (TEST MODE - no real money): run supabase/payments_mock.sql AFTER financial_v2.sql. Not yet run anywhere.
  * platform_flags.payments_mode: 'off' (default, pickup only) | 'mock' (test gateway) | 'live' (real processor, not built yet).
    Card checkout shows only when the server mode equals config.js PAYMENTS_MODE (now "mock") and card_payments_enabled is on.
    Admin > Funds & exits > Card transactions: mode selector, Test/Real filter, list, "Wipe all TEST card payments"
    (admin_wipe_test_payments('WIPE TEST PAYMENTS')). 'mock' is refused once any real (non-mock) payment exists, so the
    mock can never become the live path; when WiPay or a bank gateway is added, implement it behind _pay_provider() and
    pay_gateway.js (CC.payments provider interface) and switch the mode to 'live'.
  * Test cards: 4242 4242 4242 4242 approved; 4000 0000 0000 0002 declined; 4000 0000 0000 9995 insufficient funds;
    4000 0000 0000 0069 expired (any past expiry is also refused). The browser turns the number into a test token;
    the full number and CVC are never sent or stored (the server refuses them: CARD_DATA). Stored: brand, last 4, expiry.
  * Server (SECURITY DEFINER): card_pay_orders (authorise + capture + simulated webhook; statuses pending/authorised/paid/
    failed/refunded/partially_refunded; idempotent; one paid payment per order), card_order_to_pickup (after a decline),
    vendor_refund_card (owner/sub-admin; full or partial; points reversed in proportion; full refund = order refunded),
    order_card_payment (receipt), admin_card_payments, admin_set_payments_mode, admin_wipe_test_payments.
    Every mock row is flagged is_test (card_payments) and orders.payment_is_test. Tables card_payments, card_payment_events.
  * UI: checkout card form with TEST MODE banner, decline screen (try another card / pay on pickup instead), vendor order
    card status + "Refund to card", customer order page and order PDF show card brand, last 4, refunds and TEST MODE,
    vendor analytics "Card (online)" method + Card payments block (captured, refunded, net, awaiting, declined).
- Tests (outside the repo): test/pgfinancial.mjs (81 checks), test/pgpaymock.mjs (53 checks), test/fin2_flow.js + mock_fin2.js,
  test/paymock_flow.js + mock_paymock.js (browser customer/vendor/admin card journeys, 390 and 1366).

v1.21 (10 Nov 2026) - login landing by role, one review per completed order, account cart
- Default landing after sign-in (email login, already signed in on the login page, and after
  signup-confirm / session restore). A safe ?next= target (CC.safeNext) still wins when present.
    * platform admin -> Admin Panel (admin.html). Admin takes priority if the person also has a
      vendor or customer role.
    * vendor account, and vendor staff with shop access (my_vendor_access) -> Vendor Dashboard
      / Studio (dashboard-vendor.html).
    * ordinary customer -> Marketplace (browse.html).
  New vendor sign-up still goes to apply.html until the Sell application is filled in.
- One shop / buying-experience review per completed order. Run supabase/order_reviews.sql AFTER
  reviews.sql (and after payments_mock.sql on a v1.20 database). Idempotent. Not yet run anywhere.
    * Only the customer who owns the order can review, and only when status is 'completed'
      (pickup marked collected, or a paid card order marked completed). Exactly one review per
      order (unique on order_id). Editable for 24 hours from the original posting. Text and stars only; photos and image
      links are rejected by the same server rule as product reviews (_rv_noimg).
    * Vendor owner or sub-admin can post one public reply (and edit it). Vendors cannot delete
      reviews. Rate limits are shared with product reviews (10 new/hour, 30 edits/day).
    * Product reviews stay as they are: one per order item, on the product page. An order review
      does not create product reviews, and product reviews do not count as the order review.
      shop_service_rating now includes order-review stars in service_avg / service_count;
      product_avg and review_count still come only from product reviews. New fields: order_avg,
      order_count.
    * Customer order history and the order receipt show "Leave a review" for completed unreviewed
      orders, and "Reviewed ★n" (with Edit for 24 hours from posting) after. Vendor Reviews tab has an
      "Order reviews" section above product reviews.
    * RPCs (SECURITY DEFINER, RLS on the new tables, no direct writes): order_review_get,
      order_reviews_for_orders, order_review_submit, vendor_order_reviews, vendor_order_review_reply.
- Cart badge fix: the header count was including stale or unloadable lines (deleted or inactive
  products, leftover sample ids, keys like "undefined"/"null", invalid quantities) that the cart
  page skipped, so the badge could read 1 when the cart said empty. After a successful product
  load (cart, checkout, home, browse, product, shop), those lines are removed and the badge is
  refreshed. The badge itself also ignores junk keys and non-positive quantities. A product-list
  load error does not wipe the cart.
- Account cart: the signed-in cart follows the account across devices. Run
  supabase/account_cart.sql AFTER order_reviews.sql. Idempotent. Not yet run anywhere.
    * Table account_carts (user_id, product_id, qty 1-99, updated_at). RLS: a user can SELECT
      only their own rows. No direct inserts, updates or deletes. Clients use SECURITY DEFINER
      RPCs: cart_get(), cart_set(product_id, qty) (qty 0 removes the line), cart_replace(jsonb),
      cart_merge(jsonb) (sums with the existing cart; used on sign-in), cart_remove(ids) (after
      a successful order). Qty is clamped to 99 and to stock_qty when that column is present
      and not null. Missing or inactive products are ignored, and cart_get prunes them.
    * When signed in, the server cart is the source of truth. localStorage cconnect_cart_v1 is
      the guest cart and a cache. On sign-in, the guest cart is merged into the account (quantities
      are summed, then clamped) and the guest copy is replaced with the server result. On logout,
      the local cache is always cleared so the next person on the device does not see it; the
      guest cart then starts empty. The header badge, cart page, checkout and add-to-cart all
      go through CC.cart. After a successful order, the purchased product ids are removed from
      the server cart (other lines stay). Stale-product pruning also writes through to the server
      cart when signed in. Writes are debounced (400ms). If a write is offline or the RPC fails,
      the local cart is kept and retried on the next load (as a replace or set, not a second
      merge, so quantities are not doubled).
- Version label v1.21 in the banner, footer and service worker (superseded by v1.21.1 below).
- Tests (outside the repo): test/pgorderreview.mjs, test/pgaccountcart.mjs, test/orderreview_flow.js,
  test/cart_prune_flow.js, test/cart_account_flow.js, plus test/cart_flow.js regression.
  mock_reviews.js has the order-review RPCs; mock.js has the cart RPCs and sign-in looks up the
  profile by email.

v1.21.1 (10 Nov 2026) - card expiry auto-slash, card number grouping
- On the mock card checkout form (and any other form that uses CC.payments.formHtml, including
  the "try another card" retry form), the Expiry Date field auto-inserts a slash after the month
  as you type (1228 becomes 12/28). Digits only, maxlength 5, inputmode=numeric, placeholder
  MM/YY. A first digit of 2-9 is padded to 0X/. Backspace over the slash drops it and does not
  immediately put it back. Paste of 1228, 12/28 or 12 / 2028 normalises to 12/28. Validation
  still rejects month 00 and 13+ in the browser ("Enter the expiry as MM/YY."); a past expiry
  is still declined by the gateway as expired. tokenize() / pay_gateway.js still receive a
  valid MM/YY (spaces are stripped from the card number). The card number field groups digits
  in 4s as you type or paste.
- Version label v1.21.1 in the banner, footer and service worker (cache bumped).
- Review edit window is 24 hours from the original created_at (not the last edit), for both order
  reviews and product reviews. Run supabase/review_edit_window.sql AFTER order_reviews.sql
  (idempotent, not run on live in this commit). order_reviews.sql and reviews.sql also use the
  24-hour rule so a fresh database is correct before that file is applied. The RPCs reject a late
  edit with "Reviews can only be edited within 24 hours of posting". The UI hides the Edit control
  after 24 hours and shows "Editable until <time AST>" while the window is open. Vendor reply rules
  are unchanged.
- Tests (outside the repo): test/card_expiry_flow.js (390px), plus a re-run of test/paymock_flow.js;
  test/pgorderreview.mjs and test/orderreview_flow.js (23h allowed / 25h rejected).

v1.22 (14 Nov 2026) - Storefront templates, Phase 1 (foundation)
- Built exactly as Phase 1 of Storefront_Templates_Plan v6. The 9 small details Daniel accepted are
  built in (see the plan, section "Small details: decided"). Nothing is run on live Supabase in this
  commit and nothing is pushed.
- NEW SQL: supabase/storefront_templates.sql. Run it AFTER review_edit_window.sql. Idempotent (safe
  to run more than once). Re-run it after shop_layouts.sql or financial_v2.sql if either is ever
  re-run. Full fresh-database run order, end of the list:
    ... wallet_repurpose, shop_layouts, shop_gift_cards, reviews, photo_labels, financial_v2,
    payments_mock, order_reviews, account_cart, review_edit_window, storefront_templates.
  Also changed for a fresh database (no need to re-run on live, storefront_templates.sql makes the
  same changes): shop_layouts.sql (the custom-slug check only applies to custom mode) and
  financial_v2.sql ('template' added to the CC Cash ledger, bill, spend and service-charge kinds).
- Three kinds of shop page: default, template (new) and custom. Only the platform admin switches a
  template on, through the approval queue. A custom layout always wins and pauses the template
  (the template and its settings are kept). shop_layout() returns mode 'template' with the key and
  any grace date; shop_layout.js draws it with storefront.js and falls back to the default layout
  on any problem (file missing, script error, SQL not run).
- Fees (admin settings, all EMPTY until set in Admin Panel > Template requests > Template fees):
  a setup fee per template (Pizzeria, Restaurant / Food Services, Automotive Parts, Building
  Supplies, Food Store), the Pro discount % and the change fee. Enterprise: included, changes free.
  Pro: setup fee and change fee less the Pro discount. Plus+: full fee. Lite / Standard: locked
  preview only. A request whose fee is not set can only be approved with Waive fee (reason needed).
- Requests: the shop owner asks from Studio > Storefront (one waiting request at a time; can cancel
  it). Admin Panel > Template requests: Approve (optional note, optional Waive fee with reason) or
  Deny (reason required, the shop sees it; the shop can ask again straight away). Approving
  re-checks the plan and custom layout, re-quotes, and bills through the CC Cash service-charge flow
  (bill kind 'template'). Fully covered by CC Cash or EC$0 (Enterprise, waived, restore): the
  template switches on now. Not covered: the rest is invoiced and the template switches on when the
  bill is paid, either by the shop from CC Cash (Pay button, template_invoice_pay) or at the office
  (admin "Mark paid", admin_template_invoice_mark_paid). Approved but unpaid after 30 days: the
  request is cancelled ("Payment not received"), the bill is cancelled and any CC Cash taken for it
  is returned (checked whenever the queue or the Studio is opened; no scheduled job).
- Plan changes (trigger on vendors.tier): moving below the plan that covers the template starts a
  30-day grace period (template stays on, banner in the Studio, one in-app notice); after it the
  shop shows the default layout. Returning to a covering plan at any time switches it back on free.
  Enterprise dropping to Pro or Plus+: same 30 days, and the shop can request the template again to
  pay the add-on (setup price for its plan) and keep it. Pro to Plus+: nothing to pay. Moving up to
  Enterprise: no refund. Old template settings are kept on a change.
- Template building blocks (Phase 1): banner and logo (https links), tagline, accent colour, opening
  hours (up to 3 ranges a day) and special dates with an Open now / Closed badge (Carriacou time),
  ready time and busy mode, "Take orders while the shop is closed" (default off), shop sections
  (menu sections, category tiles or aisles, up to 30) with products assigned to them and an
  "Other items" group, regular fixed-price items added to the normal cart, and a printable /
  shareable menu with a QR code (bundled vendor/qrcode.js; nothing is sent anywhere).
- Orders on a live template shop (trigger before insert on orders, so every place-order path is
  covered): if the shop is closed and does not take orders while closed, the order is refused with
  "SHOP_CLOSED: <shop> is closed right now and is not taking orders until it opens (<day time>).
  Please try again then." (the prefix is stripped at checkout). Otherwise orders.ready_estimate_at is
  set to now (or the next opening time) plus the ready minutes, and shows on the order timeline as
  "Ready around ... AST". Shops with no hours set are never limited. Shops without a live template
  are not affected at all.
- New tables (RLS on; public read for the shop-page tables, no direct writes; template_requests is
  readable by the shop owner / sub-admins and the admin only): template_fees, template_requests,
  vendor_template_settings, vendor_hours, vendor_hours_exceptions, shop_sections. New columns:
  vendor_layouts.template_key / template_cover / template_fee_bill_id / template_grace_until /
  template_live_at, platform_flags.template_pro_discount_pct / template_change_fee_cents,
  products.section_id, orders.ready_estimate_at. vendor_bills status can now be 'cancelled'.
- RPCs (SECURITY DEFINER, search_path public, pg_temp). Vendor: template_fee_quote,
  my_template_requests, template_request_submit, template_request_cancel, template_invoice_pay,
  vendor_template_settings_save, vendor_hours_save, vendor_sections_save, vendor_product_sections.
  Public: shop_storefront, shop_hours. Admin (each checks is_admin() and writes the audit log):
  admin_template_requests, admin_template_request_approve, admin_template_request_deny,
  admin_template_invoice_mark_paid, admin_set_template_fees, admin_set_vendor_template.
- New files: storefront.js (template shop page), storefront_studio.js (Studio > Storefront tab, for
  the owner and sub-admins), admin_templates.js (Admin Panel > Template requests). Changed:
  shop_layout.js, auth.js, admin.html, admin.js, app.js, cc.js, rewards.js, admin_funds.js,
  vendor.html, dashboard-vendor.html, style.css, sw.js.
- Not in Phase 1 (later phases, as planned): item options and the Pizza Builder, configured cart
  lines, deals, pickup slots, the "Waiting for opening" vendor list, scheduled grace reminders
  (7 days and 1 day before the end) and overnight opening hours (past midnight).
- Version label v1.22 in the banner, footer and service worker (superseded by v1.22.1 below).
- Tests (outside the repo): test/pgtemplates.mjs (local Postgres, whole run order, file run twice),
  test/templates_flow.js with test/mock_templates.js (390px screenshots in screens/v1_22/), plus
  regression runs of the existing suites.

v1.22.1 (15 Nov 2026) - hide the stale test-wallet platform fee while the wallet is off
- The Admin Panel Settings "Platform fee" card and the Analytics "Platform fee (estimate)" /
  "Wallet volume" / "Wallet activity" figures were written for the old customer wallet
  (wallet-paid orders and POS charges). That wallet has been parked behind
  platform_flags.wallet_mode since v1.16 and is 'off' on live; the live per-order fees are
  fee_card_pct / fee_direct_pct (1% / 2%), set on Funds & exits.
- While wallet_mode is 'off' (and when flags() falls back to its legacy default, also 'off'),
  those Settings and Analytics blocks are hidden. The per-order card/direct fees are unchanged.
- When wallet_mode is 'test', the Settings card comes back with plain wording: it applies only
  to the parked test wallet's wallet-paid orders and POS charges, is an analytics estimate only
  (nothing is deducted or moved), and is separate from the per-order card and pay-on-pickup fees.
- Front-end only (platform.js). No SQL changes.
- Version label v1.22.1 in the banner, footer and service worker (cache bumped).
- Tests (outside the repo): test/pa_flow.js covers both wallet modes and takes 390px screenshots
  in screens/v1_22_1/.


v1.23 (26 Nov 2026) - Storefront templates, Phase 2 (item options, cart line ids, checkout)
- New SQL: supabase/storefront_options.sql. Run it ONCE, AFTER storefront_templates.sql. No other live
  file needs to be re-run. It is idempotent. If account_cart.sql, tax_delivery.sql, standard_analytics.sql
  or orders.sql is ever run again, run storefront_options.sql again afterwards, because it redefines some
  of their functions (see the header of the file).
- Item options (template shops only): vendors build option groups in the Studio (Storefront tab, Item
  options panel): Size, Crust, Toppings, Extras and so on. Each group can be:
  - required or optional, with a fewest and most number of picks;
  - given free picks, and the vendor chooses which picks are free: the cheapest, the first chosen, or the
    options marked Included;
  - allowed to take left half / right half choices. A half topping costs the full price;
  - priced once for every size, or with a price for each size.
  Options are archived, not deleted, so past orders keep their names and prices. The Sold out button
  works even while the template is paused.
- Items: the vendor ticks the groups an item uses and sets a preset: none, editable, or a locked "set menu"
  item that adds to the cart in one tap. The vendor can also allow special instructions (up to 200
  characters). Options never count toward the plan's product limit; each dish or preset is one product.
- Customers: on a template shop page an item with options shows Choose and a "from" price. The product page
  shows Choose options. A basic configurator (options.js) lists the groups, the whole / left / right buttons,
  Free and Included badges, the instructions box, the quantity and a live price. The price shown always comes
  from the server (price_configured_item). The full drawn Pizza Builder is Phase 3.
- Prices are worked out only on the server (_opt_price): checkout_quote and place_order price every line
  again and ignore any price the browser sends.
- Cart: every account cart row now has a line id. The same configuration merges into one line; different
  configurations (or different instructions) are separate lines. Plain items keep using the v1.21 cart
  RPCs, so older cached app versions keep working. Configured lines use the new RPCs (cart_lines,
  cart_add_line, cart_update_line, cart_remove_lines, cart_merge_lines, cart_replace_lines). Guest
  configured lines are kept in localStorage cconnect_cart_lines_v1 and move to the account when the
  customer signs in. In the cart each configured line shows its choices and note, with Edit, quantity and
  remove.
- Orders: the configuration is copied onto order_items (selections with names and charged prices,
  options_summary, line_note, base_price_xcd, options_price_xcd). unit_price_xcd stays the final unit price,
  so stock, reports, card refunds and CC Points work as before. Receipts, the customer order page, the
  vendor order view and the printable order show the choices (Left / Right halves too) and the note.
- Deals and codes never stack: the checkout keeps whichever saves the customer more and says so
  (orders.discount_source / discount_label). The deals themselves come in a later phase; until then the
  deal hook returns nothing and codes work exactly as before.
- When a shop's template is paused (custom layout, or the plan grace period has ended), items with options
  cannot be ordered, but plain items keep selling.
- Pickup only and card payments in mock mode, as before.
- Version label v1.23 in the banner, footer and service worker (cache bumped; options.js is cached).
- Tests (outside the repo): test/pgoptions.mjs (Postgres) and test/options_flow.js (browser, 390px
  screenshots in screens/v1_23/).

v1.24 (27 Nov 2026) - Storefront templates, Phase 3 (Pizzeria template and deals)
- New SQL: supabase/storefront_pizzeria.sql. Run it ONCE, AFTER storefront_options.sql. It is idempotent.
  If storefront_options.sql is ever run again, run storefront_pizzeria.sql again afterwards: it redefines
  _opt_price (adds the Sold out today check) and _deal_discount (the real deals engine; the v1.23 version
  returns nothing).
- Pizza Builder (Pizzeria shops): a step-by-step builder (pizza.js) on the shop, product and cart pages:
  Size, Crust, Sauce, Cheese, Toppings, Review. A drawn pizza shows the size, crust, sauce, cheese and each
  topping on its half (whole, left or right). A topping on one half costs the same as on the whole pizza.
  The price always comes from the server. Other templates, locked set items, and shops where the new SQL is
  not installed keep the v1.23 configurator.
- Studio, Storefront tab, "Pizzeria tools" panel (pizzeria_studio.js), above Item options:
  - Pizza Builder setup: one button creates Size (Small/Medium/Large), Crust, Sauce, Cheese and Toppings
    (15 toppings, halves allowed, a price for each size), plus an optional "Build your own pizza" item in a
    Pizzas section. The vendor then edits prices and names in Item options. Groups that already exist are
    kept. Running it again adds nothing twice.
  - Preset pizzas: made from the build-your-own pizza (same groups, base price and section), editable (opens
    in the builder filled in) or locked (one tap). The From price is worked out by the server. Each preset
    is one product; option groups never count toward the product limit.
  - Sold out today for whole items: back by itself at 4 AM Carriacou time (toppings keep the v1.23 chips).
    Works on every shop, even while the template is paused.
  - Insights (owner and sub-admins with analytics): top toppings and extras, size mix, half-and-half count,
    build-your-own versus presets versus regular items, deals used (last 30 days).
- Deals (every template shop; the panel is called "Deals and specials" on the other templates): combo deals
  such as "2 large pizzas + 2 drinks for EC$75". Up to 4 parts, each with how many, the items that count and,
  optionally, the sizes. Extra toppings stay charged unless the vendor ticks "Extras included". Uses per
  order (default 5), optional start and end dates, on/off switch (deals are switched off, not deleted).
  No code is needed: checkout applies the deal when the cart has the items. The server picks the deals that
  save the customer the most, and deals and campaign codes never add up: checkout keeps whichever saves
  more and says why. Each deal used is recorded in order_discounts.
- Specials strip: up to 12 items or deals, each with an optional label and dates, shown at the top of the
  shop page with the running deals. The shop page also shows a "Build your own pizza" card on Pizzerias,
  and the printed menu lists option prices and deals.
- Cart: shows the deals the cart gets for each shop (cart_deal_preview, display only) and a "Deals" line in
  the summary.
- Vendor orders: a "Waiting for opening" pill on orders placed while the shop was closed
  (orders.placed_while_closed), and a Kitchen view (kitchen.js): one large ticket per open order, oldest
  first, with Whole / Left half / Right half lists, notes, ready time and deal; Print button. View only:
  status is still changed on the order cards.
- Pickup only, card payments in mock mode, wallet off, as before. No catering deposits.
- Version label v1.24 in the banner, footer and service worker (cache bumped; pizza.js is cached).
- Tests (outside the repo): test/pgpizzeria.mjs (Postgres) and test/pizzeria_flow.js (browser, 390px
  screenshots in screens/v1_24/).

v1.24.1 (30 Nov 2026) - Quicker access to the Storefront (Multiple storefronts plan, Phase A)
- No SQL. Nothing to run on Supabase for this release; it only changes the site files.
- Storefront link: shop owners and sub-admins get a "Storefront" item in the top nav (in the Menu sheet on phones), and the
  vendor badge (role chip) in the header becomes a link to it. It opens dashboard-vendor.html#storefront (a sub-admin's link
  carries ?v=<business>). Staff (no Storefront permission), customers and the platform admin do not get it. The link is cached
  with the role (cc_role_v1.sf) so it paints at once; owners only see it once the business is approved (or suspended).
- Deep links: dashboard-vendor.html#<tab> (for example #storefront) opens that tab and scrolls the page so the tab row sits right
  under the site header. Clicking the Storefront link again while it is open just scrolls back to it.
- Vendor dashboard layout (auth.js): the tab row now comes straight after the shop header (name, plan, CC Cash / Plans buttons,
  role note) and stays stuck under the site header while scrolling (style .dtabs.vtabs, top = --hdr-h, measured from the header;
  scroll-padding-top keeps anything scrolled into view clear of the header and tab row). On phones it is one line that scrolls
  sideways, and the open tab is scrolled into view. The product counter, photos-per-product line, Carriacou Connect notices
  (stock-photo labels) and the Setup card moved to the top of the Products tab (class .ptop); the team-seat line moved to the top of
  the Team & plan tab (team.js now mounts into #tab-team-body). Team members without the Products tab still see the notices and
  Setup card above the tabs. On desktop the nav spacing tightens slightly (body.has-sf) so the extra item does not add a header line.
- Shop page (vendor.html, app.js): the shop's owner and active sub-admins see an "Edit storefront" bar above the shop, with
  Edit storefront (opens the Storefront tab for that business) and Vendor dashboard buttons. It uses my_vendor_access; it is
  skipped for signed-out visitors and for accounts cached as customer or platform admin.
- Version label v1.24.1 in the banner, footer and service worker (cache bumped). No new files.
- Test: ../test/sf_access_flow.js (mocked Supabase, 1366px and 390px screenshots in screens/v1_24_1/).

v1.25 (30 Nov 2026) - Several storefronts (Multiple storefronts plan v2, Phases B and C)
- SQL: run supabase/storefronts.sql in Supabase AFTER storefront_options.sql and storefront_pizzeria.sql (idempotent, safe to re-run).
  Re-run it after storefront_templates.sql, storefront_options.sql, storefront_pizzeria.sql or analytics.sql if any of those is
  ever re-run, because it replaces a few of their functions (listed at the top of the file). Not yet run on the live database.
- Every shop now has a main storefront (#1). Existing shops are moved in unchanged: same page, same address (vendor.html?id=...),
  same template. New shops get theirs automatically. The main storefront's name follows the shop name until it is renamed.
- Tier limits (tier_limits.max_storefronts, checked in the database, not only on screen): Lite, Standard and Plus+ 1, Pro up to 3,
  Enterprise up to 20. Waiting requests count toward the limit. Dropping to a plan with fewer storefronts: the newest extra
  storefronts over the limit stay open for 30 days, then close to shoppers until the shop upgrades again (nothing is deleted).
- Each extra storefront has its own name, web address (vendor.html?s=<address>), location name, address, phone, pickup note and
  page type: the standard shop page or any template, including the same template as another storefront.
- Fees (admin settings, Admin Panel > Template requests > Storefront fees): a one-off setup fee per extra storefront, plus the
  template fee for a template the shop does not have yet, or the cheaper template copy fee for one it already has. The Pro
  discount applies to the template part. Enterprise: no fees. Both fees start "not set"; such requests can only be approved with
  Waive fee. Billed like template fees (CC Cash first, the rest invoiced; vendor_bills kind 'setup'); unpaid after 30 days the
  request is cancelled and any CC Cash taken is returned. Payments stay in mock / test mode.
- Shop owner (Storefront tab, new panel storefronts.js at the top): list of storefronts with a switcher, "Add a storefront" form
  with the limit and the fee worked out by the server, cancel a waiting request, pay an invoice from CC Cash, pause / reopen an
  extra storefront. Owner and sub-admins: details, which products each storefront shows (one shared product list; all products
  or a chosen list), and on Enterprise the stock count at that location. Staff do not have the Storefront tab.
- Platform admin (admin_storefronts.js, under the Template requests tab): queue with what each request would bill now,
  approve (optional note, waive with a reason) or deny (reason required), mark an invoice paid at the office, set the fees.
- Shoppers: vendor.html?s=<address> shows that storefront (its name, location, page type and products). A shop with several
  storefronts shows a row of storefront links above its page, with the pickup details of the one you are on.
- Checkout: for a shop with several storefronts the shopper picks the storefront (default: the one last looked at, else the main
  one). Storefronts that do not sell everything in the cart are greyed out. The server checks it again (STOREFRONT: messages).
  The order keeps the storefront's name and address (orders.storefront_id, storefront_name, storefront_address).
- Stock: one shared stock count per product as before. Enterprise storefronts can keep their own count for chosen products;
  orders there take from it and a cancelled order puts it back. Products left empty use the shared count.
- Vendor dashboard Orders tab: a Storefront filter (all storefronts or one, remembered per shop) when a shop has more than one;
  each order shows its storefront. Staff see all storefronts. Kitchen view follows the filter. The Storefront panel shows the
  last 30 days of orders and sales for each storefront.
- Shop-wide for now: opening hours, deals, sections, item options and the template look settings are shared by all storefronts.
  A shop whose main storefront has no template but an extra storefront does can use the template tools (for example the
  Pizza Builder setup for a Pizzeria storefront).
- No HTML or CSS customisation. Phase D (looks per storefront) is not built yet.
- Version label v1.25 in the banner, footer and service worker (cache bumped). New files: storefronts.js, admin_storefronts.js,
  supabase/storefronts.sql.
- Tests: ../test/pgstorefronts.mjs (Postgres), ../test/storefronts_flow.js with mock_storefronts.js (mocked Supabase,
  1366px and 390px screenshots in screens/v1_25/).

v1.26 (30 Nov 2026) - Storefront look: themes and layouts per storefront (Multiple storefronts plan v2, Phase D)
- SQL: run supabase/storefront_looks.sql in Supabase AFTER storefronts.sql (idempotent, safe to re-run). If storefronts.sql is
  ever run again, run storefront_looks.sql again after it (it adds the "look" to the storefront data). Not yet run live.
- Themes and layouts only. There is NO vendor HTML or CSS anywhere. A look is a theme, two fonts and a layout picked from fixed
  lists, a banner on/off switch, optional tagline and https photo links (as in v1.22), and a section order. The page turns these
  into CSS classes and CSS variables itself (look.js); colours are set with style.setProperty only after a #rrggbb check.
- Each storefront has its own look (table storefront_looks, one row per storefront). No row = Classic: the storefront looks
  exactly as in v1.25, so every existing shop keeps its current appearance until the owner changes it.
- Colour themes: Classic, Ocean, Lagoon, Sunset, Spice, Forest, Sand, Midnight (dark), High contrast, and Custom colours.
  Custom: an accent and a background from a safe palette, the colour picker or typed hex (#rrggbb only, checked in the page and
  in the database). Text and button text are always near-black or white, whichever is clearer.
- Contrast (high contrast as Daniel asked; checked live in the editor and again in the database, which refuses a failing look):
  text on the background at least 7:1 (WCAG AAA), button text on the accent at least 4.5:1, accent on the background at least
  3:1. Every preset theme passes. A failing custom look shows a red warning with the numbers and cannot be saved.
- Layouts: Automatic (as now), Photo grid, List, Large photos, Compact. Fonts (headings and text separately): Site fonts,
  Modern sans, Classic serif, Friendly, Elegant, Typewriter (web-safe font lists, nothing downloaded).
- Template storefronts (Pizzeria, Restaurant and the rest) keep their own design, menu, deals, Pizza Builder and ordering; the
  look adds its colours, fonts and item layout on top (Photo grid and Large photos show each item's photo), its own tagline,
  banner and logo if set (else the shop's), banner on/off, and its own order for the menu sections. Custom layouts (the paid
  bespoke service) ignore the look.
- Standard storefronts: the look can add a banner photo and a tagline above the products.
- Storefront tab: a Look box for the chosen storefront (owner and sub-admins see it; only the owner can save, as with the v1.22
  look settings) with a live preview that updates before saving, Save look and Back to Classic. Available on every plan.
- vendor.html?id=<shop> now loads the shop's main storefront first (its look and, if set, its chosen product list); if that
  fails the page shows as before.
- Version label v1.26 in the banner, footer and service worker (cache bumped). New files: look.js, supabase/storefront_looks.sql.
- Tests: ../test/pglooks.mjs (Postgres), ../test/looks_flow.js with mock_looks.js (mocked Supabase, 1366px and 390px
  screenshots in screens/v1_26/).

v1.27 (30 Nov 2026) - Restaurant template (Storefront templates plan v8, Phase 4) and Pizzeria half-and-half prices
- SQL: run supabase/storefront_restaurant.sql in Supabase AFTER storefront_looks.sql (idempotent, safe to re-run). Not yet run live.
  Re-run dependencies: it redefines _opt_price (last set by storefront_pizzeria.sql), _opt_group_json (storefront_options.sql)
  and orders_template_hours_trg (storefront_templates.sql). If any of those three files is ever run again, run
  storefront_restaurant.sql again after it. Without it the site works as v1.26 (the Restaurant tools say they are not switched on).
- Reuses the Pizzeria pieces: the item options engine, sections, hours and ready time, deals, sold out today, Kitchen view and
  insights. Works with several storefronts (v1.25) and storefront looks (v1.26); new text on the menu keeps 7:1 contrast.
  Pickup is the default; payments stay in mock (test) mode, nothing is charged.
- Studio (Storefront tab, shown when the main storefront uses the Restaurant template):
  - Dish options setup: one tap adds Portion (Regular included, Large +EC$10), Sides (pick up to 2, 2 free) and Add-ons
    (extra meat, extra sauce, fried egg, cheese) to the dishes ticked, and turns on the special instructions note. All of it
    can then be changed in Item options like any other option group.
  - Menus by time of day (up to 8): name, days, start and end time (Carriacou time) and the sections or dishes on it. A dish
    can be on more than one menu; dishes on no menu can be ordered whenever the shop is open.
  - Dietary tags (vegetarian, vegan, spicy, gluten-free, dairy-free, contains nuts) on dishes and options, and Catering only
    trays (not sold on the menu, only through quotes).
  - Sold out today (dishes and options, with Undo), Catering settings (on/off, notice in hours set by the shop, minimum people,
    minimum order, days accepted, note to customers; no deposit), Catering requests inbox with priced quotes, and Restaurant
    insights (top dishes per menu, popular sides and add-ons, catering requests, quotes and orders).
- Shop page: opens on the menu being served now, with tabs for the other menus. Dishes from a menu not being served can be
  browsed but show Not served now with the times. Dietary marks with a filter (for example Vegetarian only). Catering-only trays
  show Catering only. The server refuses dishes from a menu not being served (checked in the price check and at checkout), and
  the order remembers which menu it was placed on.
- Catering: Plan a catering order (date and time, people, budget, contact phone, details) -> request in the shop's inbox (notice
  to the team, in-app only) -> messages both ways -> the owner or a sub-admin sends a quote (dishes, quantities, prices, notes,
  open until) -> the customer accepts in one tap -> a normal order (normal place order path) scheduled for the event, at the
  quoted prices, pay on pickup. Catering orders show a Catering pill in Orders and their own group in the Kitchen view.
  Staff (no Storefront tab) see the catering requests in the Orders tab and can reply or decline but not send quotes.
- Pizzeria half-and-half prices (Pizzeria studio > Half-and-half prices, per topping group, owner or sub-admin):
  (a) Half price: each half topping costs half the topping price. THE DEFAULT (Daniel, 1 Dec 2026), also for existing
      pizzerias: running the SQL moves every topping group the shop has not set to half price (up to v1.26 a half topping cost
      the full price). A choice the shop saves is kept when the SQL is run again (option_groups.half_mode_set).
  (b) Full price: each half topping costs the full price (how it worked up to v1.26).
  (c) Paired halves: one half topping on each side are paired and charged as one topping at the higher or the lower of the
      two prices (the shop chooses); an unpaired half is charged at half or full price (the shop chooses).
  (d) Custom: the shop types a half price for each topping; a blank one is half price.
  The server works out the price (price check, cart, checkout and the order total). The builder shows the half price on each
  topping (half and custom) and, in every mode, a per-half breakdown with the pairs on the Review step.
- Version label v1.27 in the banner, footer and service worker (cache bumped; restaurant.js added to the offline shell).
  New files: restaurant.js, restaurant_studio.js, supabase/storefront_restaurant.sql.
- Tests: ../test/pgrestaurant.mjs and ../test/pgpizzeria.mjs (Postgres), ../test/restaurant_flow.js and
  ../test/pizzeria_flow.js with mock_restaurant.js (mocked Supabase, 1366px and 390px screenshots in screens/v1_27/).

v1.27.1 (1 Dec 2026) - Tighten the shared template check so it is never unknown
- SQL: run supabase/storefront_template_check.sql in Supabase AFTER storefront_restaurant.sql (idempotent, safe to re-run). Not yet run live.
  Re-run dependencies: it redefines _shop_has_template (last set by storefronts.sql). If storefronts.sql is ever run again, run
  storefront_template_check.sql again after it. storefronts.sql itself now has the same safe helper, so a fresh install is safe;
  the new file is what existing shops need, because storefronts.sql has already been run on live.
- The bug: _shop_has_template used "the main storefront's template = this key, or an extra storefront has it". For a shop with no
  layout row (or no live primary template), "unknown = 'pizzeria'" is unknown in SQL, and "unknown or no" is still unknown.
  Callers such as "if this is not a Pizzeria shop, refuse" did not refuse when the answer was unknown. A standard shop, or a shop
  whose only live template was on an extra storefront of a different kind, could be treated as if it had the template (Pizza
  Builder setup; Restaurant tools and catering before the v1.27 coalesce, which is kept as a second check).
- The fix: the helper now always answers yes or no. No template, or unknown, means a standard shop: no template tools, menus or
  template-only order rules. _template_live already returned no template for those shops; its callers already used safe checks
  (is null / is not null / is distinct from) and did not need a change.
- Version label v1.27.1 in the banner, footer and service worker (cache bumped). New file: supabase/storefront_template_check.sql.
- Tests: ../test/pgstorefronts.mjs, ../test/pgpizzeria.mjs and ../test/pgrestaurant.mjs (Postgres, including a check that the old
  helper is repaired by this file).

v1.28 (1 Dec 2026) - Food Store template (Storefront templates plan, Phase 5)
- SQL: run supabase/storefront_foodstore.sql in Supabase AFTER storefront_template_check.sql (idempotent, safe to re-run).
  Not yet run live. Order: ... storefront_restaurant.sql, storefront_template_check.sql, storefront_foodstore.sql.
  Re-run dependencies: this file redefines _opt_price (last set by storefront_restaurant.sql), _cart_priced and
  place_order (storefront_options.sql), _deal_discount, vendor_promos and shop_promos (storefront_pizzeria.sql),
  and _cart_lines_json / cart_replace_lines (storefront_options.sql). If any of those files is ever run again,
  run storefront_foodstore.sql again after it. Do not redefine _shop_has_template here; keep the strict true/false
  helper from storefront_template_check.sql.
- Food Store tools (shown when the shop's main storefront uses the Food Store template): starter aisles (Produce,
  Meat and Fish, Dairy, Bakery, Dry Goods, Drinks, Household), sell by the item or by weight (lb or kg, with a
  step, min and max), pack label, local / chilled / frozen, optional best-by date, stock display (hidden, exact, or
  in stock / low / sold out), a limit per order, a shop cap on how much a packed weight can go over the estimate
  (default 10%, optional per-item override), pickup time slots (off until the shop turns them on), multi-buy
  deals for items sold by the unit ("3 for EC$10" or "buy 2 get 1 free"), a packing board, and simple insights.
  Combo deals stay in Deals and specials; multi-buys are listed only in Food Store tools and applied at checkout.
- Shop page: aisle tiles, badges, a weight stepper, Buy again (signed in), and saved shopping lists.
- Checkout: if pickup slots are on, the customer must choose a time; if the cart has items sold by weight, they
  must agree that the price is an estimate. The packed weight is settled later: a heavier pack is capped and any
  extra on a card order is due on pickup; a lighter pack or an item that is out is taken off / refunded. There
  are no substitutes — the shop contacts the customer in-app if something is out at packing.
- Defaults change no existing live prices or behaviour: products stay sold "each"; stock display stays hidden;
  pickup slots are off until the shop turns them on; chilled/frozen and pack labels are display only; best-by
  is optional (no default, not required) and vendor-set (not auto-expiry; a blank date does not imply the item
  is perishable — only the chilled/frozen labels mean that); quantity price breaks are not in this release.
- Client: foodstore.js (vendor, product, cart and checkout pages), foodstore_studio.js (vendor dashboard),
  hooks in storefront.js, storefront_studio.js, app.js and cc.js, styles in style.css.
- Vendor rename and permanent business numbers (supabase/vendor_rename.sql): run AFTER storefront_foodstore.sql.
  The two files do not redefine the same functions. Re-run vendor_rename.sql after storefronts.sql if that file
  is ever applied again (it redefines storefront_update and storefront_public). Each shop gets an immutable
  number (V-000001 …) in a private table. Vendors request a name change; platform admin approves, rejects, or
  renames directly. Duplicate names are allowed. Applicants can still edit the name until the shop is approved.
  There is no cooldown after a rejection. Orders snapshot the shop name and number; later renames do not change
  receipts. The number is not on public shop pages or public APIs.
- Version label v1.28 in the banner, footer and service worker (cache bumped; foodstore.js added to the offline
  shell).
- Tests: ../test/pgfoodstore.mjs (Postgres) and ../test/foodstore_flow.js with mock_foodstore.js (mocked
  Supabase, 1366px and 390px screenshots in screens/v1_28/). Existing storefront / Pizzeria / Restaurant /
  looks / options suites re-run with this file last in the fresh run order.

v1.29 (2 Dec 2026) - Building Supplies template (Storefront templates plan, Phase 6, section 5.4)
--------------------------------
A hardware and building materials shop: sell units (each, bag, sheet, length, ft, m, cubic yard, ton),
cut-to-length priced per foot or metre, bulk quantity price breaks, contractor/trade prices (a separate
price per product, no credit), yard pickup slots (the same pickup rules as the Food Store; required once
the shop turns them on), an optional heavy-item delivery fee (off by default; not charged while platform
delivery is still coming soon; flat, by vehicle size, or by weight), materials calculators (blocks, cement,
paint) marked as estimates, quotes from a materials list, and optional product specs (grade, gauge,
dimensions). Tools only work when the live template is Building Supplies. Existing products stay sold each
at the same price until a shop turns a tool on.

SQL: storefront_building.sql, run after storefront_foodstore.sql and vendor_rename.sql. If those files,
storefront_restaurant.sql, storefront_options.sql, storefront_pizzeria.sql or financial_v2.sql are run
again, run storefront_building.sql after them. Do not redefine _shop_has_template.

Client: building.js, building_studio.js. Service worker VERSION v1.29.

This version is built and tested locally. It has not been pushed, and storefront_building.sql has not been
run on live Supabase.


v1.31 SECURITY FIXES (Security_Review M1, M2, M3, M5; M4 deferred until go-live)
  M1  supabase-js is no longer loaded from jsDelivr. The exact version 2.120.0 (MIT) is in vendor/sbclient-2.120.0.umd.js (note: vendor/sbclient-LICENSE.txt),
      cc.js loads it from this site, and sw.js precaches it so the site still starts offline. The file name avoids the word "supabase" on purpose
      (sw.js ignores URLs that contain it). To upgrade: download an exact version, replace the file, change the name in cc.js and sw.js, run the suites.
  M2  Order throttle: at most 10 orders per 10 minutes per shop, all customers together (place_order, place_order_plan, place_order_with_code, plus a trigger
      on orders). The customer sees "<shop> is very busy right now... try again in a few minutes". Every block is logged and raises one open HIGH alert per shop
      with a counter and a bell notification to every platform admin; Admin Panel > Security alerts lists and acknowledges them (admin_security.js).
  M3  Storage: only a shop owner / team member with products_edit (of a shop that is not an open application), or an applicant uploading a logo
      (<uid>/logo-<number>.<jpg|png|webp>), may write to product-images. Customers are refused. Public read and existing images are untouched.
  M5  Frame-buster: the first lines of cc.js and a one-line script at the top of every page's <head> hide a framed page and try to break out of the frame.
  SQL: supabase/security_v1_31.sql (migration name security_v1_31). Run it LAST, after storefront_automotive.sql. If you ever re-run orders.sql,
      tax_delivery.sql, standard_analytics.sql, storefront_options.sql, storefront_foodstore.sql, storefront_building.sql, storefront_automotive.sql
      (place_order functions) or storage.sql / photos.sql (storage policies), run security_v1_31.sql again afterwards.
  Tests: test/pgsecurity.mjs and test/security_flow.js (+ mock_security.js). Browser tests now bypass the service worker (it would serve the real library).

v1.32 ORDER BOARD (Pizzeria plan, Phase 1)
  board.html + board.js: a tablet-first screen for taking orders, opened from the "Order board" button on the Orders tab (the old Kitchen view
      is still there as "Kitchen view", and the board's Print button opens it). Left rail New / Preparing / Ready (+ Done, last 12 hours);
      the chosen ticket on the right: name, Pickup or Delivery, phone, items with Whole / Left half / Right half, notes, payment.
      New order: suggested wait = the shop's ready time (Storefront, default 20 min) + 3 min per ticket already being made, at most +30
      (the owner can change both under "Wait settings"); Accept with that wait or change it (-5/+5/+10 or type it). Preparing: +5/+10/-5 or
      Set..., then Ready. Ready: Collected (or Out for delivery, then Delivered). Decline / Cancel with a reason (too busy, sold out, cannot make
      it, customer asked, other) and an optional note of up to 140 characters; the customer sees both on the order page and in the notification.
      Phones: one stacked list with filter chips; tap a ticket to open it. Wide screens: "Columns" switches to a three-column board.
      Sound + flash for new orders: the sound starts only after "Start the board" is tapped (browser rule), with a mute button; the screen
      is kept awake where the browser allows it. Live through the notification bell's realtime channel, plus polling every 20 s when
      realtime is down; taps made while offline are queued (kept on the device) and retried, and a banner says so.
  Customer order page: the "Ready around" time updates live when the shop changes it ("about N min from now"), and a declined order shows why.
  SQL: supabase/order_board_v1_32.sql (migration name order_board_v1_32). Run it LAST, after security_l4_v1_31.sql (needs orders, staff,
      realtime, storefront_templates). Safe to re-run. Adds orders.cancel_reason / cancel_note, two board settings on vendor_template_settings,
      vendor_board, vendor_board_settings_save, vendor_order_accept, vendor_order_set_eta, vendor_order_decline (owner or team member with
      orders_update; settings: owner only). Without it the board says the database update is needed; the order cards keep working.
  t180u: the Order Board (button, board.html and the accept / wait / decline RPCs) is only for a shop that has a live
      Pizzeria or Restaurant storefront template (the main shop or any extra storefront). A mixed shop only shows those
      storefronts' orders on the board. Other templates keep the Kitchen view and the usual order cards, including cancel.
      Customer order pages still show a live ready time and a decline reason when those fields are set.
  Customer-facing pizza/item-options builder: a sold-out option is labelled "Currently unavailable" (the vendor control is still Sold out).
  Optional custom price on preset pizzas (products.preset_price_xcd). When set, the shop charges that price plus listed extras
  for toppings added beyond the defaults; removing a default topping does not reduce it. Unset = the current build-your-own computation.
  "You saved EC$X (regular EC$Y)" on the cart, checkout, customer order page and receipt/PDF whenever savings are greater than zero
  (preset vs build-your-own, promo codes, combo deals, quantity price breaks, trade prices). Hidden when savings is 0. The server
  stores regular_subtotal_xcd and savings_xcd at place_order (not client-trusted). Sitewide, because those discounts exist on every
  template. SQL: supabase/storefront_preset_savings_v1_32.sql (run last, after order_board_v1_32.sql).
  Not in this release (Phase 2/3): dine-in, tables, QR menus, kiosk, walk-in channels, throttle changes.
  Tests: test/pgboard.mjs, test/pgpizzeria.mjs, test/board_flow.js + mock_board.js, test/pizzeria_flow.js (screenshots in screens/v1_32).

v1.32.1 OPEN ORDER BOARD ENTRY POINTS (local follow-up; not pushed until Daniel says so)
  A prominent "Open Order Board" card or button, using the same Pizzeria / Restaurant live-storefront gating as the
  Orders-tab "Order board" button (Kitchen view is unchanged). Shown near the top of the Vendor dashboard; at the top
  of the Vendor Studio storefront setup for a live Pizzeria or Restaurant; on the Storefront tab editor card for those
  storefronts; and as a small owner-only link on the public shop page (in the existing team bar, never shown to customers).
  A live "N new" count is included when the dashboard has already loaded new orders (no new migration). Service worker VERSION v1.32.1.

v1.33 ORDER BOARD PHASE 2: TABLES AND DINE-IN TABS (local; not pushed or applied live until Daniel says so)
  Order board (Pizzeria / Restaurant shops) gets an "Orders | Tables" switch. Tables view: a grid of the shop's tables
  (Free, Seated, Cooking, Food ready) with party, running total and items still to serve. Tap a free table to open a tab
  (party name and guests optional); one open tab per table. "Tables setup" (owner or sub-admin) adds, renames, sets seats,
  orders and archives tables (quick add "Table 1 to N"); a table with an open tab cannot be archived. Up to 200 tables.
  Rounds: "+ Add items" opens the menu; plain items add in one tap, items with options / Pizza Builder open the usual builder
  ("Add to round"). "Send to kitchen" sends the round through place_order, so the server prices it (presets, deals, VAT,
  You saved) exactly like an online order. Each round is a normal kitchen ticket: fulfilment dine_in, no customer, labelled
  "Table N · R#" on the board ("Table N (round #)" on kitchen tickets), accepted straight into Preparing. A dropped connection never sends a
  round twice (retry key per round).
  Served ticks: a big "Served" button per line (or "Served all N" and "+1"), "Serve whole round", and Undo (toast, or the
  Undo button for 2 minutes). Serving does not change the ticket's status; the board's "Served · clear" button completes a
  Ready dine-in ticket. Ticks are polled (no realtime push).
  Close & pay: allowed when no round is New or Preparing. Shows the total and "You saved"; paid by Cash or Card at the counter
  (recorded with vendor_record_payment, oldest round first); part payments allowed, overpaying refused. Connect Pay is not
  offered on tabs (wallets are parked and a tab has no customer account). Closing completes Ready rounds and stores a snapshot.
  The closed tab shows a receipt with a PDF (existing receipt code, Tab_<T-number>_<table>.pdf); "Bill (PDF)" while open.
  Access: shop staff and sub-admins work tabs; owners / sub-admins manage tables; customers and other shops cannot see any of
  it. All writes go through SECURITY DEFINER RPCs; the tables themselves are select-only for the shop team.
  Dine-in ignores opening hours and "pickup off"; the platform's direct fee applies; no CC points; customer reports skip tabs.
  Order throttle split: online orders 10 per 10 min per shop, dine-in / staff 40 per 10 min. Both block over the limit and raise
  a HIGH alert (one open alert per shop per channel). Inserts made through the API with no signed-in user (anon) are now counted
  and blocked too; only database-console / service sessions are skipped.
  SQL, in this order, after storefront_preset_savings_v1_32.sql: supabase/tables_tabs_v1_33.sql, then
  supabase/order_throttle_split_v1_33.sql. Both safe to re-run. Without them the board hides the Tables switch and works as v1.32.
  Not in this release (Phase 3): QR menus at the table, kiosk, customer self-ordering, realtime push for served ticks.
  Service worker VERSION v1.33 (adds tabs.js and orderpdf.js to the shell).
  Tests: test/pgtabs.mjs (90), test/tabs_flow.js + mock_tabs.js (screenshots in screens/v1_33).

v1.34 CUSTOMER LANGUAGES (local; not pushed or applied live until Daniel says so)
  Customers can use the site in English (default), Español, Français, Português (Brasil), Deutsch or Italiano.
  Translated: header / nav / footer, home, Marketplace, shop and storefront pages as shoppers see them, product pages,
  item options and the Pizza Builder, cart, checkout, customer account, My dashboard and order status, rewards / points
  store, sign in / sign up and the offline page. Stays English: vendor dashboard, Studio, Order Board, Kitchen, Tables,
  admin, every receipt and PDF, and messages raised by the database (SQL raise texts).
  Picker: flag + language name (in its own language) in the top-right of the header; opens a menu of the six languages
  with UK / Spain / France / Brazil / Germany / Italy flags (inline SVG, no external requests). Keyboard: arrows,
  Home / End, Enter, Escape. The choice is saved on the device (localStorage cc_lang), sets <html lang> and reloads the page.
  A browser set to one of the five other languages sees a one-time "View this site in Español?" bar; nothing switches by itself.
  How it works (i18n.js, loaded before cc.js on customer pages only): i18n/<lang>.json are flat key -> text files
  ({name} placeholders); en.json is the source. The page's English UI strings (text, placeholder, aria-label, title, alt,
  alert / confirm) are matched against en.json and swapped, including text drawn later (MutationObserver); numbers, EC$
  amounts and dates must look like numbers / money / dates to match a template. A missing key shows the English.
  CC_I18N.t(key, vars) is there for new code. EC$ amounts and the AST label stay as they are; dates and month names follow
  the language. Dictionaries are cached on the device (and precached by the service worker) so a switch is instant offline.
  Vendor-written text: elements marked data-tr="product:<id>:name|description" ask listing_translations_get for the chosen
  language and keep the English in data-tr-en; missing or stale translations show the English.
  SQL: supabase/listing_translations_v1_34.sql (run after order_throttle_split_v1_33.sql; safe to re-run; no data seeded).
  Table listing_translations (kind, source_id, field, lang, text, source_hash = md5 of the English, translated_by);
  public read only for visible items (RLS); writes only through listing_translations_save (admin / service role), which
  refuses rows whose hash no longer matches. listing_translations_todo(lang, limit) lists missing / stale items for a
  translation job; listing_translations_prune() removes rows for deleted items.
  Editing the dictionaries: change the master tables (kept outside the repo in /workspace/cconnect/i18nwork/master) and run build_i18n.py (checks columns and placeholders), or
  edit the JSON directly and run test/i18n_check.mjs. Bump DICT_V in i18n.js and the _v in every JSON when strings change.
  Service worker VERSION v1.34 (adds i18n.js and the six dictionaries to the shell).
  Tests: test/i18n_check.mjs (every key in all languages, placeholders kept), test/i18n_flow.js + mock_i18n.js
  (picker, suggestion, cart / checkout in Spanish, translated product name and English fallback; screenshots in screens/v1_34),
  test/pgi18n.mjs (table, RLS and RPCs on scratch Postgres).

v1.34.1 OPTION PRICE TABLE HEADER FIX (local; not pushed until Daniel says so)
  Vendor Studio > Storefront tab > Item options > Edit group: the option price table (table.ops-opts) header row was dark grey
  text (#4a6670, from .ops-opts th) on the dark teal band (th { background: var(--deep) }), contrast 1.97:1, unreadable.
  The table also used the global display:block table rule, so its rows and header band only spanned the content width; the
  cream table background showed to the right, including beside the delete (x) column.
  Fix: header text white (#fff, 12.08:1). The table is wrapped in <div class="tablewrap"> and set to display:table with
  min-width 100%, so the header band and cream body span the full width, including the delete column; on phones the wrapper
  scrolls sideways as before. The Tables setup list (table.tb-set) had the same short band and is fixed the same way.
  Service worker VERSION v1.34.1. Banner/footer version labels v1.34.1. Dictionary _v / DICT_V 1.34.1 (banner strings only).

v1.35 VENDOR SPANISH (local; not pushed until Daniel says so)
  Daniel (pt195u): "The menu options for the vendor should also be available in Spanish, since there are plans to have Spanish
  vendors. The other languages aren't necessary for vendors, only customers."
  The vendor side is now available in English and Spanish (Español), using the same translator and the same saved choice
  (localStorage cc_lang) as the customer languages of v1.34.
  Vendor pages: dashboard-vendor.html (Vendor Studio: Products, Orders, Analytics, Campaigns, Pickup & tax, Reviews, Storefront,
  Gift cards, Team & plan), board.html (Order Board, Tables and dine-in tabs, Kitchen view), pos.html, apply.html (vendor signup),
  tiers.html (plans), accept-invite.html (team invite). i18n.js is loaded on these pages too.
  Dictionaries: i18n/vendor_en.json and i18n/vendor_es.json (3,154 keys, flat key -> text, {placeholders}; key = v.<sha1 of the
  English text>). On vendor pages they are merged on top of the customer dictionaries en.json / es.json, so shared strings
  (header, footer, banner) are translated once. Dictionaries are cached on the device (cc_i18n_vendor_en / cc_i18n_vendor_es)
  and precached by the service worker. Built from the master tables in /workspace/cconnect/i18nwork/vmaster with build_vendor.py.
  Picker: on vendor pages the language menu lists only English and Español. If the saved choice is fr, pt, de or it, vendor pages
  show English and the saved choice is kept, so customer pages still show that language. Choosing English on a vendor page while
  fr/pt/de/it is saved changes nothing.
  Stays English: admin pages (no translator), customer receipts, tab receipts (the receipt itself; the buttons around it are
  translated), order PDFs and receipt PDFs, and printed kitchen tickets (Print writes the English tickets into a separate hidden
  page and prints that). Vendor-entered text (product names, notes, table names, shop descriptions) is shown as entered.
  Table status "Free" is shown as "Libre" (an element marked data-i18n-ctx="tbl"), because a price that is free is "Gratis".
  Translator: "A · B" strings whose parts each have an entry use those parts before any loose template; a few templates that were
  too generic (they could also match vendor-entered text) were dropped and replaced by typed ones ({n} = number).
  Layout: in Spanish the Studio tab strip uses tighter tabs and wraps to a second row from 761 px, so it no longer pushes the page
  wider at 1024.
  Service worker VERSION v1.35. Banner/footer version labels v1.35. Dictionary _v / DICT_V 1.35.0.
  No SQL.
  Tests (outside the repo, /workspace/cconnect/test): test/vendor_i18n_flow.js (picker offers only en and es on vendor pages,
  fr/pt/de/it fallback, admin stays English), test/vendor_es_flow.js (Spanish content on dashboard, Studio tabs, Order Board,
  Tables and tabs; receipt, receipt PDF and printed kitchen tickets stay English; layout at 390, 1024 and 1280).

v1.36 ORDER BOARD PAYMENT TRACKING (local; not pushed or applied live until Daniel says so)
  Daniel (pt196u): "The Order Board should also have the buttons for tracking payment of the orders, not just ready and picked up."
  Every ticket on the Order Board now shows Unpaid, Part paid or Paid, and has a Payment panel under the Ready / Collected buttons.
  Tracking only: it records money the customer paid in person (cash, card at the counter, or other). No money moves in the app.
  What was already there (nothing was rebuilt): orders.offline_status / amount_paid_xcd / offline_paid_at and the append-only
  order_payments ledger (offline_payments.sql, v1.13), vendor_record_payment, vendor_void_payment, and orders.payment_status for
  orders paid online by card (or the retired test wallet). The dashboard order cards already had "Paid in full / Paid partially".
  Board buttons: Paid · Cash, Paid · Card, Paid · Other. Each asks "Mark as paid?" first (amount and method shown). Marking records
  the whole balance through vendor_record_payment (after a part payment made on the dashboard it records only the rest). The ledger
  keeps who (recorded_by) and when (created_at); the board shows "Recorded 9:21 PM AST by Sam Staff".
  Undo: one button on a Paid ticket, with a confirm step. It voids the cash / card / other rows of that order (the rows stay in the
  history, marked void with who and when; the order is Unpaid again; the customer, if any, is told the record was corrected).
  Owner and sub-admin: any time. Staff: only within 15 minutes of recording. Never for orders paid online by card or the old test
  wallet (those are refunded from the dashboard), and never once the table tab of a dine-in ticket is closed.
  Orders already paid online or with the old test wallet show Paid by themselves, with no buttons. The payment buttons are never
  shown for them and the server refuses a second payment (no double counting, no wallet or transaction change).
  Unpaid filter chip (open and Done orders that still owe money) and an "Unpaid n · EC$x" button in the top bar that opens it.
  Dine-in tickets have the same panel; a ticket paid here lowers the table tab balance, and the Tables view still takes a whole bill.
  Receipts, PDFs and printed kitchen tickets stay English. Vendor Spanish: Pagado, Sin pagar, Pago parcial, Efectivo, Tarjeta,
  Otro, Deshacer (vendor dictionaries 3,191 keys, built from i18nwork/vmaster/g4_paytrack.psv).
  SQL (new, run after offline_payments.sql, order_pay_requests.sql and tables_tabs_v1_33.sql): supabase/order_payment_tracking_v1_36.sql
  (idempotent; two functions, no new columns): vendor_board_payments(vendor, orders[]) (who, when, can_undo) and
  vendor_board_undo_payment(order). Both SECURITY DEFINER, checked with vendor_perm on the order's own shop, authenticated only.
  Without it the board still marks paid and shows the history; Undo is hidden and the board says it needs the v1.36 update.
  Service worker VERSION v1.36. Banner and footer v1.36. Dictionary _v / DICT_V 1.36.0.
  Tests (outside the repo, /workspace/cconnect/test): pgpaytrack.mjs (scratch Postgres), board_pay_flow.js (browser, English and Spanish,
  tablet and phone; screens in /workspace/cconnect/screens/v1_36).

v1.36.1 PIZZA SECTION ORDER + BUILDER PIZZA GRAPHIC (local only; not pushed)
  Daniel (pt197u): "Lets make the minor change of the order of areas of customization for pizzas. First should be size, then crust,
  then cheese, then sauce, then toppings." Added scope: spread the toppings on the builder's drawn pizza evenly instead of in the centre.
  Section order: the stored option-group link positions decide it (live read-only check: "Custom Pizza" is stored as Cheese, Crust,
  Sauce, Size, Toppings). Instead of changing the database, a fixed rank sorts on the client: Size, Crust, Cheese, Sauce, Toppings,
  then any other group in its stored order (cc.js PZ_RANK, pzSortGroups, pzSortSel, pzSortSummary; English and Spanish group names).
  Applied in the customer Pizza Builder steps, the options dialog, the vendor Item options checklist and Studio Pizza Builder setup,
  and in the cart, order, receipt / PDF and kitchen-ticket summaries (saved order text is re-ordered when shown; nothing stored changes).
  No SQL and no migration. Prices are unchanged (the free-pick rule counts per group).
  Builder pizza graphic: toppings are placed on a sunflower (Fibonacci) spiral with sqrt radius, a little jitter and random rotation,
  all inside the crust, out to about 88% of the sauce radius. The randomness is seeded from the chosen toppings, halves and size, so the
  same pizza always looks the same. Pieces are pushed apart so they do not overlap, and they stay off the centre line of a half.
  Several toppings are dealt round-robin into one spiral so each covers the whole pie. Left / right toppings stay in their own half.
  Pieces per topping grow with the pizza size, and a topping called Extra or Double gets 1.6 times as many. Sauce and cheese stay
  discs under the toppings (unchanged). The dashed Left / Right line and labels appear only when at least one topping is placed on a half (Daniel, 10:17 AM AST);
  the drawing keeps the same size and viewBox either way, so the pizza does not move.
  Service worker VERSION v1.36.1. Banner and footer v1.36.1. Dictionary _v / DICT_V 1.36.1.
  Tests (outside the repo, /workspace/cconnect/test): pizza_order_flow.js (stored live order forced in the mock, builder steps and legend,
  summaries, kitchen ticket, topping spread / overlap / halves / stability), pizzeria_flow.js, cart_flow.js, options_flow.js,
  tabs_flow.js, vendor_es_flow.js, i18n_check.mjs. Screens in /workspace/cconnect/screens/v1_36_1/.

v1.37 STOREFRONT QR CODE (local only; not pushed)
  Daniel (pt199u): "For storefronts, lets have a QR code that can direct people directly to their storefront page."
  Links (the ones the site already uses):
    Main storefront: https://williamsmasters-code.github.io/carriacou-connect/vendor.html?id=<shop id>. The shop id (uuid) never changes,
      also not when the shop is renamed.
    Extra storefront: https://williamsmasters-code.github.io/carriacou-connect/vendor.html?s=<web address>. If the web address is changed,
      the old one keeps working (storefront slug aliases, vendor_rename.sql), so printed codes keep working.
    The link is built from the folder of the current page, so it is the live address on GitHub Pages.
  Library: qrcode-generator 2.0.4 by Kazuhiko Arase, MIT license (http://www.opensource.org/licenses/mit-license.php), vendored unchanged as
    vendor/qrcode-generator-2.0.4.js (dist/qrcode.js + dist/qrcode_UTF8.js, plus a line that sets window.qrcode). No CDN. The MIT license allows
    use, copying and distribution with the copyright and license notice, which is kept at the top of the file.
    Error correction Q, quiet zone of 4 modules, black on white.
  storefront_qr.js: the "Storefront QR code" card: QR preview, storefront name, the link with Copy link, Download PNG (1025 x 1025 px,
    file named after the shop, e.g. Gadgets-of-Carriacou-storefront-qr.png), Print sign, and Share on phones that support the Web Share API
    (shares the PNG file when the phone allows it, otherwise the link). The library loads only when a card is drawn.
    Print sign: a new page with the shop name, the QR, "Scan to shop / order online", a small Spanish line "Escanea para comprar / pedir en línea",
    the link and Carriacou Connect. A5 on small screens, A4 on wide screens. It opens the print dialog by itself; a Print button stays for later.
  Where: vendor dashboard, under the tab row (auth.js); Storefront tab (Studio), at the end of the "Your storefronts" section, for the
    selected storefront (storefronts.js). Extra open storefronts: a picker on the dashboard card (read with shop_storefronts, read-only).
    An extra storefront that is not open yet shows "The QR code is shown once this storefront is open."
  All tiers (Lite to Enterprise). The tier document (Carriacou_Connect_Basic_Doc.txt) says nothing about QR codes or sharing links.
  Shown to the whole shop team, staff included. Shown only while the shop is approved.
  No customer Share / QR button on the public storefront: the storefront templates already have their own layouts, and a button there would add clutter.
  No database change.
  Vendor Spanish: i18nwork/vmaster/g6_storefrontqr.psv (vendor dictionaries 3,208 keys).
  style.css: QR card styles; html scroll-padding-top so controls scrolled into view stay clear of the sticky site header.
  Service worker VERSION v1.37; caches vendor/qrcode-generator-2.0.4.js and storefront_qr.js. Banner and footer v1.37. DICT_V and dictionary _v 1.37.0.
  Tests (outside the repo, /workspace/cconnect/test): qr_flow.js (jsQR decoding, PNG download, 200 px phone-camera size, print sign, EN and ES,
  extra storefronts, Lite, staff, logged-out phone, service worker), storefronts_flow.js, sf_access_flow.js, vendor_es_flow.js, i18n_check.mjs.
  Screens in /workspace/cconnect/screens/v1_37/.
