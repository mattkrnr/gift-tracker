# Gift Tracker

Track gifts you're giving, and share what you'd like so family and friends can pick from it without doubling up or spoiling it.

- App: https://mattkrnr.github.io/gift-tracker/
- Data: the shared Supabase project (WheelOfWhimsy). Schema and security rules: `supabase/schema.sql`. Google sign-in.

## Giving (private to each person)
- People with optional budgets and notes; gifts by year and occasion, with price, store, order link and tracking.
- Change a gift's status from the dropdown on its row (saves right away); tap the gift for everything else. Statuses: Idea, Ordered, Shipped, Have it (stored as `delivered`: arrived, bought in a store, or printed), Wrapped, Done, Given.
- Filters combine: the tiles (not ordered / ordered / have it / done), person, occasion, year, Amazonable.
- History per person, "Use again", and "Save for next year".

## Wants
- Everyone has one wants list and picks who sees it, by Google email. The app sends no email, so text people the link.
- Sharing a list with someone's email is also their invite. Nobody else can get in.
- **I'll get this** copies the item to your gifts and marks it taken. Others see "Taken", not who. One claim per item; deleting your gift frees it.
- **The list's owner never finds out.** `gift_taken()` skips your own list, other people's claims can't be read, and columns that could be used to work around that can't be edited.
- If the owner removes a taken item, the buyer keeps the gift with a note that it came off the list.
- **Lists I manage:** for a child. The people managing it do see what's taken, and the owner can let someone else edit it too.

## Hide
The Hide button or `Esc` swaps everything for a blank "Notes" page. `H` or Show brings it back. It stays hidden after a reload.

## Package tracking
Edge function `gift-tracking` checks 17TRACK every 3 hours (pg_cron `gift-tracking-sync`) and on "Check tracking". Needs the secret `SEVENTEEN_TRACK_KEY` (Supabase → Edge Functions → Secrets). New 17TRACK accounts get 200 free tracking numbers, one-time, shared by everyone using the app. Optional `RESEND_API_KEY` emails Matt when one of his is delivered.
