# Gift Tracker

Private gift tracker: people, gift ideas, what you bought (order link), and delivery tracking.

- App: https://mattkrnr.github.io/gift-tracker/
- Data: Supabase "Personal" — `gift_recipients`, `gifts`. Only Matt's account can read or write (`private.is_matt()`).

## Features
- People with optional budgets and notes (sizes, likes); spent-vs-budget bar.
- Gifts by year and occasion (Christmas, Boxing Day, Birthday, …). Tap the status chip to pick a status: Idea, Ordered, Shipped, Have it (stored as `delivered`: arrived, bought in a store, or printed), Wrapped, Done, Given.
- Filters: tap the tiles (not ordered / ordered / have it / done), plus person, occasion, year and Amazonable. They combine.
- Order link + tracking number; carrier guessed from the number, tracking link built for UPS / USPS / FedEx / DHL.
- **Live tracking:** edge function `gift-tracking` (in `supabase/functions/gift-tracking`) checks 17TRACK every 3 hours (pg_cron job `gift-tracking-sync`) and on the "Check tracking" button. It shows the latest carrier event and ETA, moves gifts to Shipped / Delivered on its own, and emails once when something is delivered.
- Per-person **History** across years; "Use again" turns an old idea into one for this year; "Save for next year" pushes an idea forward.
- **Amazonable** tag (`gifts.amazonable`): tick it on a gift, then use the Amazonable filter to see only what's quick to order.
- **Hide:** the Hide button (top of the page and of any open form) or `Esc` swaps everything for a blank "Notes" page, including the tab title. `H` or the Show button brings it back. It stays hidden after a reload.

## Setup
Supabase → Edge Functions → Secrets: `SEVENTEEN_TRACK_KEY` (17TRACK API key; new accounts get 200 free tracking numbers, one-time) and `RESEND_API_KEY` (for the delivered email; shared with Home Maintenance).
