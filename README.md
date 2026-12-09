# Gifts

Private gift tracker: people, gift ideas, what you bought (order link), and delivery tracking (UPS/USPS/FedEx/DHL links are built from the tracking number; Amazon uses the order link).

- App: https://mattkrnr.github.io/gift-tracker/
- Data: Supabase "Personal" — `gift_recipients`, `gifts`. Row-level security allows only Matt's account (`private.is_matt()`), not the shared allowed-users list.
- Status flow: Idea → Ordered → Shipped → Delivered → Wrapped → Given (tap the chip to advance).

Roadmap: Phase 2 — automatic delivery status from a tracking API; gift history by person ("what did I get Mom last year?").
