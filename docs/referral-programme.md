# Referral programme and promo code

Implementation spec for this repository and `realunit.app`. The DFX API is
the decision authority. This app is a rendering layer.

## API contract (`api.dfx.swiss` / `dev.api.dfx.swiss`)

Authenticated routes use the existing Bearer session.

Live contract: `GET`/`POST /v1/realunit/referral/*` on `api.dfx.swiss` and `dev.api.dfx.swiss`
(70 REALU gate re-checked at credit,
quarterly cap 100, 3-month expiry, promo `redemptionCap` required, promo
`minBuyRealu` default 200, referral first-buy floor 200, KYC + late bind, CORS for `realunit.app`, NestJS drop-in
`RealUnitReferralController`). Credit is evaluated on Aktionariat
**settlement** (whole REALU shares) and again when KYC Level 30 is
reached — not on `PUT /v1/realunit/buy/{id}/confirm` (payment
instructions only). On mount, `ReferralAuthHydrateInterceptor` rewrites `req.user.id` to the
JWT wallet address so a numeric RealUnitLegal user id cannot miss
holdings or prize send.

Authenticated calls hydrate mail, firstName, live
`kyc.level` and Aktionariat `confirmedDate` from `GET /v2/user`,
`GET /v2/kyc` (`x-kyc-code` from `kyc.hash`, same as this app),
`GET /v2/user/profile` and `GET /v1/realunit/registration` with the same
Bearer this app already sends. First purchase (if the settlement hook
is not yet wired) is the earliest inbound mint from `0x0` on
`GET /v1/realunit/account/{address}/history`, paginated with `first=200`
and `after=pageInfo.endCursor`. A successful authenticated GET may
credit from that mint, and also when KYC Level 30 arrives on a wallet
that already has a recorded first purchase. The server persists before
the 200 so a retry cannot double-pay. A failed live holding lookup
does not credit from a stale snapshot (TB Ziff. 2). GET summary and
POST invites then return `503 { "code": "UNAVAILABLE" }` so this app
retries instead of showing «not eligible». Live `GET /v1/realunit/account`
404 `Account not found` is a known-zero holding (tile stays hidden), not
unknown. The `/v1/realunit/referral/*` routes are mounted on
`api.dfx.swiss`; should a deployment ever lack them,
public lookup returns NestJS `Cannot GET`, and the app maps that body
(and `503 UNAVAILABLE`) to the unavailable retry copy, not Nest internals. `onAccountMerge` /
`mergeWallets` is idempotent so a DFX `register/wallet` retry after
the dropped key is gone does not 404.

### `GET /v1/realunit/referral/summary`

```json
{
  "eligible": true,
  "termsAccepted": true,
  "minHolding": 70,
  "openCount": 1,
  "creditedCount": 2,
  "realuSum": 40,
  "chfSum": 55.2,
  "sharePriceLabel": "Aktienkurs",
  "sharePrice": 1.38
}
```

`eligible` is the dashboard/settings gate (KYC-verified, holding ≥ 70
REALU, not an employee). The app must not recompute
shareholder status or the 70 REALU holding locally.
A failed first load hides the tile; returning to the foreground or to
this route (pop back from Settings) retries the summary without a
loading flash so a later mount can open it, and a blip does not hide a
tile that is already shown. While that GET failed (unmounted Nest
`Cannot GET`, 503, timeout) the gate is also polled so the tile can
open without backgrounding the app. Polling runs only while this
route is current and the app is in the foreground. A 200 with
`eligible: false` is not polled.
`sharePrice` is the live Aktienkurs (`GET /v1/realunit/price` `chf`);
the total tile uses `realuSum * sharePrice` (running value). `chfSum`
is the sum of frozen payout CHF for history. `sharePriceLabel` is the
API token `Aktienkurs` (never «aktueller NAV»). The tile localizes it
(DE «Aktienkurs», EN «Share price»).

### `GET /v1/realunit/referral/terms`

```json
{
  "version": "2026-08-26",
  "markdown": "…",
  "markdownEn": "…"
}
```

The displayed text is `assets/legal/referral_terms_*.md`. The app renders
that in-app (`rootBundle`, like `LegalDocumentPage`). PUT accept version
`2026-08-26` matching the files.

### `PUT /v1/realunit/referral/terms/accept`

Body: `{ "accepted": true, "version": "2026-08-26" }`. `version` is the
bundled terms version matching the files (`2026-08-26`).

### `POST /v1/realunit/referral/invites`

Personal body: `{ "guestName": "Alice" }`. Empty, whitespace-only, or
format-character-only names are **400** (`guestName required`). The
server applies the same folds as the app (ZWSP/bidi stripped, Unicode
spaces collapsed); the app caps the name at 80 characters, the API
accepts up to 256.

Impersonal body: `{ "kind": "Impersonal" }` with no `guestName`. The
server returns the account's one open impersonal code (get-or-create).

Response fields include `kind` (`Personal` or `Impersonal`) and
`prizeCount` (integer, the owner's own credited prizes for that invite,
not registrations). Absent `kind` means Personal. Absent `prizeCount`
means 0. Empty `guestName` is valid.

Response:

```json
{
  "code": "AB12CD",
  "url": "https://realunit.app/invite/AB12CD",
  "guestName": "Alice",
  "kind": "Personal",
  "prizeCount": 0,
  "copyText": "Hallo Alice\n\nKennst du die RealUnit App? … meinen Code AB12CD ein oder … diesen Link: https://realunit.app/invite/AB12CD\n\nDieser Inhalt ist Werbung. …",
  "copyTextEn": "Hi Alice\n\nDo you know the RealUnit app? … my code AB12CD … this link to download the app: https://realunit.app/invite/AB12CD\n\nThis is an advertisement. …",
  "inviterName": "Björn"
}
```

The server generates code, URL, and share text. `inviterName` is the
Empfehler display name. The share text is the wording approved by
RealUnit legal on 28.09.2026: greeting («Hallo Alice», or just «Hallo»
without a guest name), product description, invite code and link, and
the advertising and prospectus note as a fixed part of the text. A
missing `copyText` falls back to the same localised template (guest
name, code and invite URL), not a host-named «lädt dich ein» sentence.
A later
`GET /v2/user/profile` firstName (or Kontozusammenführung) rewrites
open-invite `copyText` / `inviterName` so a first invite created
while the name was still the wallet address is not stuck as
«Hey Alice, tritt RealUnit bei». Wallet and numeric ids stay out of
the prize-mail greeting too; unsent mail waits for a real `mail`
address instead of sending to `0x…`. The prize confirmation is HTML at
send (`html` / `htmlEn` from the plaintext Anzahl / Datum / frozen CHF);
Überwachung stays the compact plaintext body. The app renders
`copyText` / `copyTextEn` 1:1 except `http://`, protocol-relative
`//realunit.app`, `www.realunit.app`, and scheme-less
`realunit.app/…` are folded onto
`https://realunit.app` (`dev.realunit.app` is left unchanged). A scheme-less or `//` invite/promo URL keeps
its path (`/promo/…` is not rewritten to `/invite/`). Empty EN falls
back to DE. Guest names are a single line (newlines/tabs become spaces)
and capped at 80 characters in the app. Submit writes the sanitized
name back into the field before POST. The name field autofocuses and
accepts given-name autofill.

### `GET /v1/realunit/referral/invites`

List of the current user's invites (bare array or `{ "invites": [...] }`).
Each row includes `copyText` / `copyTextEn` / `inviterName`, `kind`
(`Personal` or `Impersonal`) and `prizeCount` (integer, the owner's
credited-prize count for that invite — not a list of people who
registered). Absent `kind` means Personal. Absent `prizeCount` means 0.
Empty `guestName` is valid. Personal and impersonal rows are listed
together. When the
server omits share text, overview copy/share uses the first-person
fallback (guest name, code and invite URL), not a host-named sentence.
The Empfehler list is **Open** or **Credited** only. Bound and Review
are folded to Open server-side so the Empfehler cannot see the invitee’s
registration or purchase progress (TB Ziff. 7). Admin relationships keep
the true status. `Deleted`, `Expired` and `Rejected` rows are omitted.
Counts of `Open` and `Credited` come from the summary. Open invites can be
copied and shared again (including a missing/blank
guestName as a nameless invite, and including a missing created
timestamp, and including a missing/blank status treated as Open).
If a backend still returns `Bound` or `Review`, the app treats them as
open so copy/share stay until Credited. An unknown non-terminal status
is treated as open so a new API spelling cannot hide copy/share;
credited/paid and deleted/expired/rejected are not open. Pending
Open/Bound/Review rows are **Deleted** after 90 days.
Invitee names stay hidden — never registration, verification, or purchases of
the invited person. If this list call fails, the app still shows the
summary tiles (open/credited/total) and omits the copy/share rows on
first load; a later reload keeps previous rows. Retry is shown for a
list error even when those rows stay on screen, and when the summary
open count has no matching rows. List Retry is keyboard-focused when
no open-invite rows are on screen. Retry reloads only the list so a
summary outage cannot hide the counts. List Retry stays on the
list-error copy in the loading state so a second tap is ignored
(the rows are not replaced with only the loading spinner). List Retry is ignored while an
overview refresh is in flight; a slower list GET is discarded so it
cannot roll back counts after create.

### `POST /v1/realunit/referral/bind`

Body: `{ "code": "AB12CD" }`. Binds an invite or promo code.

```json
{
  "kind": "Promo",
  "campaignText": "…",
  "campaignTextEn": "…",
  "minBuyRealu": 200,
  "validUntil": "2026-09-07T00:00:00Z",
  "redemptionCap": 100
}
```

Invite binds return `inviterName` / `inviteeName` (same fields as lookup)
so a late Universal-Link bind (after the confirmation, see Deeplinks) can
show the registration recognition copy. Promo `campaignText` is shown 1:1 in a dialog.

`kind` is `Invite` or `Promo`. If `kind` is omitted, campaign/action text
without an inviter name is treated as promo so the confirmation dialog
still appears. The API rejects self-referral, double-bind, and promo+invite
stacking. The inviter's referral prize is due only when the invitee's first
completed REALU buy is at least 200, checked on the server. Promo credit
uses the promo code's own `minBuyRealu` (default 200). A first buy below
the applicable floor creates no later claim.
`redemptionCap` is required — no unlimited option.

### `GET /v1/realunit/referral/code/:code` (public)

Landing payload for `realunit.app/invite/…` and `/promo/…`.
The server strips ZWSP/bidi, unwraps `/invite|promo/{code}` (including a
pasted `https://realunit.app/invite/…`), and upper-cases before lookup.
Empty after that fold is **400**. Bound, credited, rejected and
cap-spent codes are **410** `{ code: SPENT }` so the landing does not
greet with names after the invite is used. 90-day delete and disabled
promo are **410** `{ code: EXPIRED }`. Unknown is **404**. HTTP 400/404/409/410/422 mean the code is invalid or spent. 5xx, 401, 408
and 429 are transport failures — the registration field must not show
«invalid», and the landing shows «unavailable». Persist failure is
`503 { "code": "UNAVAILABLE" }` (retry, not expired). A NestJS 404 whose
message starts with `Cannot GET` / `Cannot POST` means the route is not
mounted yet: treat it as unavailable and keep a stashed code for retry.

### `GET /v1/realunit/referral/payouts`

Bare array or `{ "payouts": [...] }`. Each row carries `amount` (whole REALU;
a fractional API value is truncated, never rounded up),
`created`, and `chfValue` frozen at credit. The app never recomputes that
CHF amount from the live share
price. The API returns **Settled** rows only (Offerte Punkt 4) with public
fields (`id`, `amount`, `chfValue`, `created`, `kind`, `status`,
`txHash`). `userId` and `inviteId` stay off this list. Pending
and failed payouts stay out of history until the transfer
is confirmed. The server persists the broadcast `txHash` while the
row is still Pending and confirms that receipt on retry, so a
restart does not send a second 20 REALU. Non-settled rows are dropped if a payload includes them. Missing
status is treated as not settled (this list is Settled-only). Duplicate payout rows (same id or tx hash) are shown once, including
when history sync writes a payload that repeats an id or hash casing.
A settled row with neither id nor tx hash is dropped so it cannot
collide as `referral-payout-0`.
Frozen CHF
is stored as two decimals (`246.50`) when history
sync writes the row (amount is truncated, never rounded up). A locale-formatted
`chfValue` (`246,5`, `1'246.50`, `CHF 246.50`) still parses as a payout
row.

## App surfaces

- Dashboard card and settings entry only when `summary.eligible`.
  A second eligibility load while the summary GET is in flight is
  ignored, so a slower retry cannot hide the card after a later success.
  A timed-out eligibility GET is not retried, so a hung summary cannot
  occupy the dashboard for two 15s budgets.
  Gate and create-invite not-eligible screens offer Close
  (keyboard-focused). Gate, overview, and create-invite summary
  failures put keyboard focus on Retry, as does a terms-markdown
  load failure. A timed-out summary, create, or list GET shows the
  unavailable copy, not the TimeoutException string. Retry on a summary
  failure stays on the error copy in the loading state so a second tap
  is ignored (the screen is not replaced with a blank spinner). Create-invite
  Retry from needs-terms stays on that copy the same way.
- Terms page (markdown selectable, only http(s) links open in the in-app
  browser; root-relative `/…` paths open as `https://realunit.ch/…`;
  protocol-relative `//host/…` opens as https; mailto and other schemes stay in the markdown); the accepted-terms checkbox is shown only after the
  markdown has loaded; a later load (language change or Retry)
  discards an earlier in-flight result. A missing or empty locale asset
  shows Retry. Retry stays on the load-failed copy in
  the loading state so a second tap is ignored (the screen is not
  replaced with a blank spinner). create-invite button after checkbox
  «Ich habe die Teilnahmebedingungen gelesen und akzeptiert».
  Accepting terms opens the name-entry screen. A second accept while
  the PUT is in flight is ignored. A failed accept
  focuses Create so it can be retried. A second accept stays on that
  error copy in the loading state so the page is not replaced with only
  the accepting spinner. After create, the
  personalised share text is shown under «Persönlicher Einladungslink»
  for copy and share. Share is keyboard-focused. A failed create
  POST focuses Create (the name field autofocus is cleared). A second
  create stays on that error copy in the loading state so the form is
  not replaced with only «Einladung wird erstellt…». Guest-name
  paste collapses Unicode spaces (nbsp, em/thin/ideographic) to ASCII
  spaces as they are typed and on submit so a messenger name stays one line. A second
  submit while create is in flight is ignored. Copy confirms with «Kopiert» for two seconds
  only after a successful clipboard write (announced only then,
  including the share text). A failed clipboard write keeps «Einladungslink
  kopieren» in the error state for two seconds and stays tappable. A
  second tap while the clipboard write is in flight is ignored — Copy
  is in the loading state and not tappable. A hung
  write is treated as a failure after two seconds so copy is not stuck.
  A second tap copies again and restarts the
  two-second timer. A new share text clears the Kopiert state and does
  not confirm or error a write that started on a previous invite. Share uses that label as the share-sheet
  title and email subject, and anchors the iOS/Mac popover on the share
  button (screen origin if the button has no size). A failed share
  (throw or unavailable) keeps «Einladungslink versenden» in the error
  state for two seconds and stays tappable. A second tap while the
  sheet is open is ignored. If the share sheet never returns, resuming
  the app clears loading so Versenden is tappable again. A new share text while the sheet is open
  does not show that error on the new invite. Dismissing the sheet does not. Open invite rows are
  keyed by invite id and code so two nameless rows with a missing id
  cannot share a key, and copy/share state cannot jump to another guest.
- Overview: open / credited counts, total REALU (truncated to a whole
  token, never rounded up), CHF, label «Aktienkurs»
  (empty or «NAV» API labels fall back to the localized Aktienkurs copy).
  Count tiles are announced as «3 Offen» / «2 Gutgeschrieben»; the total
  tile is one name (REALU, CHF at the current share price, Aktienkurs).
  Open invites show the personalised share text (API copyText 1:1,
  otherwise the localised template) and can be copied and shared again,
  including when the guest name is blank («Ihre Einladung», share text
  without «Hey ,»);
  credited names stay hidden. Copy and share behave as after create.
  With no open-invite rows and no list error, Create is keyboard-focused.
  A second overview refresh while the summary GET is in flight is ignored,
  so a slower failure after create cannot hide the tiles.
  A second tap while create is already open is ignored. The create-route
  lock is released when that screen pops, and overview refresh after
  create is not awaited, so a hung summary GET cannot block Create.
  The overview title and Settings → Legal documents (last tile) open
  the Teilnahmebedingungen read-only (in-app Markdown from assets) so
  Ziff. 2–11 stay reachable after the checkbox.
- Registration: dedicated optional step (skip allowed) with the same
  field for invite and promo. A pasted RealUnit link (`http(s)` on
  `realunit.app`, `www.realunit.app` or `dev.realunit.app`,
  `realunit-wallet:`, and the app carriers `intent:`, `android-app:`,
  `ios-app:`) is read with the shared link rule
  ([`referral-link-rule.md`](referral-link-rule.md)): a malformed or
  ambiguous link (an encoded slash, more than one path segment, a code in
  the fragment, two different codes, a nested link of another kind,
  invalid percent escapes, more than 2048 characters from the kind to the
  end of the query) carries no code, and nothing is guessed; the kind is
  exactly `invite` or `promo` in lower case. Other
  pasted text is cleaned up first (quotes, HTML entities, fullwidth
  characters, line breaks and spaces from mail clients, messenger and
  mail wrappers such as Facebook `l.php?u=`, Google `url?q=`, Outlook Safe
  Links and Proofpoint URL Defense); a RealUnit link found in it is again
  read with the rule. What remains must be a code of the rule (R1,
  `^[A-Z0-9][A-Z0-9_-]{2,31}$` after upper-casing ASCII letters): text
  longer than 32 characters is rejected, never cut. The field refuses an
  edit or paste that would make its text longer than 2048 characters as a
  whole instead of cutting it. Format characters
  that messengers inject (zero-width, LRM/RLM, bidi) and spaces are
  stripped as they are typed. The field never reads the clipboard on its
  own: only a tap on the paste control reads it (a clipboard of only
  format characters, a RealUnit link with no code, or a read failure is
  ignored), nothing from the clipboard is looked up before Continue, Done
  or an edit, and nothing from it is stored before Continue. An empty field is prefilled with a code from a deeplink; a
  typed code is not overwritten. A typed or pasted code is written to the
  pending store only when the user presses Continue, and then counts as
  confirmed by the user (so does a deeplink code shown prefilled and
  accepted with Continue); leaving the step with back, clearing the field
  or closing the page stores nothing. A second paste while the clipboard
  read is in flight is ignored — the paste control is not tappable until
  that read finishes. A hung clipboard read is ignored after two seconds
  so paste and Next are not stuck. Paste after Skip (field locked, or an
  in-flight clipboard read that finishes after Überspringen) is
  discarded. Next awaits that in-flight paste before commitLookup. The
  Play install referrer is read with the same rule (R8: a referrer without
  `=` but with `%3D` is decoded once; `invite=`, `promo=` and `code=` and
  the wrapper keys of R4 count; a referrer that cannot be read carries no
  code and never stops the app). A hung Play Install Referrer read is
  timed out after 4s so app setup cannot stall; then, and after a null
  read, the consumed flag is left unset. Any other read failure, and every
  referrer that was read, sets it, so a broken referrer cannot fail every
  app start. While lookup is in flight the field shows «Code wird
  geprüft…» and hides the previous result. A later lookup of the same
  code (Done, paste, Retry) discards an earlier in-flight result so a
  slower 4xx cannot overwrite a later 200. Next/Skip lock the field
  until they finish and cancel a pending lookup debounce (Next still
  awaits commitLookup and joins an in-flight lookup of the same code,
  or skips a second GET when that code already has a terminal result;
  Skip does not put Next into loading). Skip stays tappable while Next
  is awaiting lookup so a hung GET cannot trap the user; Skip then
  discards that in-flight lookup and does not let Next also advance.
  A 5xx /
  401 / 408 / 429 lookup or an unmounted NestJS route is not «invalid»:
  the field keeps the code, shows the unavailable copy, and offers
  Retry (secondary, so Next stays the primary action). A hung lookup
  GET is unavailable after 15s so Next is not stuck. Retry stays on the
  unavailable copy in the loading state so a second tap is ignored
  (the field is not replaced with only the checking spinner). Done still looks up a newly typed
  code while a previous lookup is in flight. Skip drops a typed code immediately and leaves a
  deeplink stash in place. Skip also discards an in-flight paste or
  lookup so a late clipboard write or GET cannot store a code after
  Überspringen, and takes back a code this page stored with Continue. After lookup the invite recognition copy or
  the promo campaign dialog is shown. The campaign text is informational,
  not a consent gate: a barrier tap or the system back button leaves it, and
  Close is keyboard-focused. The boot and deeplink bind dialogs stay modal.
  A 4xx bind (stacking, self-referral,
  spent) shows the matching copy once (spent: «Code bereits eingelöst»;
  already-registered: «Nur für neue Kundinnen und Kunden»;
  already-bound: «Bereits ein Code eingelöst»;
  self-referral: «Eigene Einladung»;
  unknown/expired stay «Link ungültig oder abgelaufen»).
  Handbook slots `291` (expired/unknown) and `292` (already-registered)
  are the dashboard overlay goldens. Close
  is focused, not barrier-dismissible.
  If the navigator is not attached yet (dashboard boot bind), the promo,
  invalid, or unavailable dialog is shown on the next frame instead of
  dropped.
  A second bind while a confirmation or the POST is in flight waits for
  the running one instead of starting another. A retryable
  bind failure does not overwrite a newer stashed code. A retryable bind
  (Dart timeout, transport error, 5xx, 401, 408, 429, 504, or an unmounted
  NestJS route) restashes the confirmed code and shows the unavailable
  copy once (Retry focused, Close beside it, not barrier-dismissible).
  Retry stays on that dialog in the loading state and binds the same
  confirmed code again without waiting for the next dashboard landing,
  never a newer code that arrived meanwhile; Close is not tappable while
  that POST is in flight. After the POST
  finishes, a leftover stash is handled next (a confirmed one is bound,
  an unconfirmed one is offered first).
- History: referral payouts with amount, date, frozen CHF, announced as
  one name (title, date, frozen CHF, +20 REALU). Dashboard prize rows
  use the same name. A frozen CHF string with a decimal comma
  (`246,5`), Swiss thousands apostrophes (`1'246.50`), or a `CHF`
  prefix formats as two decimals (`246.50`).
- Deeplinks: `realunit-wallet://invite|promo/{code}` and
  `https://realunit.app/invite|promo/{code}`. Release Universal Links
  associate `realunit.app` and `www.realunit.app` only; Debug entitlements
  add `applinks:dev.realunit.app?mode=developer` (and the same query on
  apex/www) so Universal Links can be tested while production AASA is
  still 404. iOS Profile/Release use App Store signing without
  `?mode=developer`.
  An invite or promo deeplink of any kind only hands over the code: it
  never opens a screen, the running app stays where it is, and a cold start
  runs the normal boot with the PIN prompt. Which code a link carries is
  decided by the shared link rule
  ([`referral-link-rule.md`](referral-link-rule.md)). The code is stashed
  unconfirmed, together with the kind the link names. Nothing is bound and
  no prompt is shown while the app is locked: every bind trigger
  (dashboard landing after unlock, restore, KYC exit, a warm link) goes
  through one entry that waits for the unlock. Then the app shows the code
  in the confirmation «Code einlösen?» / «Redeem code?», naming an
  invitation code, a promo code, or — for an install referrer with
  `code=` — an invitation or promo code (handbook slots 483–485), and binds
  only after the customer taps Einlösen / Redeem. Nicht jetzt / Not now
  binds nothing; the code stays stored and is offered again at the next
  prompt (next unlock landing, KYC exit or next link). A newer code that
  arrives while the prompt is open is not bound by its Redeem; it gets its
  own prompt. A code confirmed with Continue on the registration step is
  bound without a second prompt. A code stored by an earlier app version
  counts as unconfirmed.
  Invite bind is silent on
  success; promo bind shows the campaign dialog (Close only,
  keyboard-focused), including when bind returns before the navigator
  has a context. The clipboard is never read on its own; see
  Registration.

## Website

`realunit.app/invite/{code}` and `/promo/{code}` look up the public code
route, greet by name or show the promo action text, open the app via the
custom scheme, and show App Store / Play Store badges (the matching store leads on iOS/Android).
Which code the
address carries is decided by the shared link rule
([`referral-link-rule.md`](referral-link-rule.md)), the same rule the app
applies and tests against the same cases: a malformed or ambiguous
address shows the invalid state, and the fragment (`/invite#CODE`) never
carries a code. The landing shows the
code with copy (tap / long-press) during lookup so iOS users can enter
it during registration after a fresh install. `format-detection` is
`telephone=no, date=no` so Safari does not turn that code or the
Aktionstext date into a phone or calendar link. `#ok-code` and `#ok-body`
also set `x-apple-data-detectors="false"` because lookup JS writes those
strings after load. Desktop can copy the
canonical link while lookup runs; the in-app CTA is mobile-only and
stays hidden until lookup finishes. iOS Smart App Banner `app-argument`,
`og:url`, `rel=canonical`, `twitter:url`, `og:title`, `twitter:title`, `og:description`,
`twitter:description`, `og:image:alt`, `twitter:image:alt`, `og:locale`, `og:site_name`, Play install
referrer, android-app / ios-app
alternate links, Facebook App Links (`al:ios:url` / `al:android:url`
are `realunit-wallet://…`; `al:android:class` is
`swiss.realunit.app.MainActivity`; `al:web:url` is the HTTPS landing), and Twitter
App Card `twitter:app:url:iphone` / `twitter:app:url:ipad` /
`twitter:app:url:googleplay` (same custom scheme; `twitter:app:country` is CH)
are injected into the HTML bytes from the request URL so
Safari, Play, WhatsApp, X, and share crawlers can snapshot them before JS. `?lang=en`
sets English title/description/alt and `og:locale=en_GB`.
(`/js/invite-banner.js` in `<head>` is the CSP-safe fallback because
Cloudflare Pages CSP blocks inline `<script>`). Invalid lookup strips those
handoff attributes. `www.realunit.app/invite|promo` is HTTP 200 (not a 301 to the apex) so
Universal Links and the Smart App Banner keep the associated host.
An App Store / Play / CTA tap copies the code (user gesture) so an iOS
badge install can still be pasted at registration. Copy confirmation
is announced only after a successful copy (a failed clipboard write
keeps «Code kopieren» / «Link kopieren» in the error style for two
seconds, and the code control is status red). A second tap while
writeText is in flight is ignored — Code and Link kopieren are each
disabled (`aria-busy`) with their own in-flight guard, and the code
control is `aria-disabled` so a tap on the code does not stack another
write. A hung writeText falls back to execCommand
after two seconds so copy is not stuck. Confirmation is via the existing status hint
(not aria-live on the button); the code control's name
becomes «Kopiert {code}». The document title, Open Graph, Twitter
tags, and the standard description meta follow loading, invite/promo,
invalid, and unavailable — including a path with no code, which is
invalid and offers «Zur Startseite» to the apex
(`https://realunit.app/`; `/` on local preview), with keyboard focus
on that link (with a visible focus ring). `og:locale` is `de_CH` or `en_GB`; `og:locale:alternate` is
the other. Invalid heading and body use status red; `theme-color`
matches (`#E02523` invalid, `#1988C6` otherwise). Unavailable puts
keyboard focus on Retry (visible ring) and offers «Zur Startseite» beside it
(same apex homepage URL). Invalid and unavailable copy is a live
region; Retry and Zur Startseite sit outside it. Retry looks up again without a full page
reload; Retry stays on the unavailable copy, disabled (`aria-busy`), so
a second tap is ignored and the section is not replaced with only the
checking hint. A hung
lookup is marked unavailable when the 15s budget elapses even if fetch
abort is a no-op, so Retry is not stuck. If the previous control is hidden, focus moves to the
checking hint. Retry is described by the unavailable body. When the
retry succeeds, focus moves to the result heading; if lookup is still
unavailable, focus returns to Retry. Retry and Zur Startseite keep
focus if they already have it when the same state is shown again.
On first Android launch the
app reads the Play referrer once and stashes the code; after unlock it is
offered for confirmation and bound only after Redeem. The landing also tells iOS users to tap the link again (Play
Install Referrer covers Android).

## Out of this repository

The HTTP contract is the DFX API (`api.dfx.swiss` / `dev.api.dfx.swiss`,
`GET`/`POST /v1/realunit/referral/*`, including
`POST /v1/realunit/referral/promo/batch`). Prize-wallet keys (`PRIZE_WALLET_KEY`,
`ETH_RPC_URL`) and the Play app-signing SHA256 are mount/release
config, not app code.
