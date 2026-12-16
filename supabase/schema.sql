-- Gift Tracker schema (shared Supabase project). Applied as migration gift_tracker_shared.
--
-- The rule that matters: the person a wants list belongs to must never learn that something on it is taken.
--   * claims live in their own table, and you can only ever read your OWN claims directly
--   * gift_taken() is the only way to learn about other people's claims, and it skips your own wants list
--   * updates are limited to named columns, so nobody can flip is_self or move a wish to a list that reveals claims
create schema if not exists private;
grant usage on schema private to authenticated, service_role;

create table public.gift_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
comment on table public.gift_profiles is 'Gift Tracker: who can use the app. Created by gift_join() for people someone shared a list with.';

create table public.gift_lists (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 60),
  is_self boolean not null default false,
  created_at timestamptz not null default now()
);
comment on table public.gift_lists is 'Gift Tracker: wants lists. is_self = the owner''s own wants; otherwise a list they manage for someone else (a child).';
create unique index gift_lists_one_self on public.gift_lists(owner_id) where is_self;
create index gift_lists_owner on public.gift_lists(owner_id);

create table public.gift_list_shares (
  list_id uuid not null references public.gift_lists(id) on delete cascade,
  email text not null check (email = lower(trim(email)) and email like '%_@_%._%'),
  role text not null default 'view' check (role in ('view','manage')),
  created_at timestamptz not null default now(),
  primary key (list_id, email)
);
create index gift_list_shares_email on public.gift_list_shares(email);

create table public.gift_wishes (
  id uuid primary key default gen_random_uuid(),
  list_id uuid not null references public.gift_lists(id) on delete cascade,
  title text not null check (length(trim(title)) between 1 and 200),
  url text, price numeric, store text, notes text,
  amazonable boolean not null default false,
  created_at timestamptz not null default now()
);
create index gift_wishes_list on public.gift_wishes(list_id);

create table public.gift_recipients (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null, budget numeric, notes text, archived boolean not null default false,
  created_at timestamptz not null default now(), birthday date,
  list_id uuid references public.gift_lists(id) on delete set null
);
create index gift_recipients_user on public.gift_recipients(user_id);
create index gift_recipients_list on public.gift_recipients(list_id);

create table public.gifts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  recipient_id uuid not null references public.gift_recipients(id) on delete cascade,
  occasion text not null default 'Christmas',
  year integer not null default extract(year from now())::int,
  title text not null,
  status text not null default 'idea' check (status in ('idea','ordered','shipped','delivered','wrapped','done','given')),
  price numeric, store text, order_url text,
  carrier text check (carrier in ('ups','usps','fedex','amazon','dhl','other')),
  tracking_number text, tracking_url text, expected_date date, notes text,
  amazonable boolean not null default false,
  wish_id uuid references public.gift_wishes(id) on delete set null,
  from_wish boolean not null default false,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  tracking_registered boolean not null default false, tracking_status text, tracking_event text,
  tracking_event_at timestamptz, tracking_eta date, tracking_checked_at timestamptz,
  delivered_notified boolean not null default false
);
comment on table public.gifts is 'Gift Tracker: what each person is buying. Private to the buyer.';
create index gifts_user_year on public.gifts(user_id, year);
create index gifts_recipient on public.gifts(recipient_id);
create index gifts_wish on public.gifts(wish_id);

create table public.gift_claims (
  wish_id uuid primary key references public.gift_wishes(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  gift_id uuid not null unique references public.gifts(id) on delete cascade,
  created_at timestamptz not null default now()
);
comment on table public.gift_claims is 'Gift Tracker: one claim per wish. Deleting the buyer''s gift frees the wish. Never expose to the list owner.';
create index gift_claims_user on public.gift_claims(user_id);

create function private.gift_touch() returns trigger language plpgsql set search_path = '' as
$$ begin new.updated_at = now(); return new; end $$;
create trigger gifts_touch before update on public.gifts for each row execute function private.gift_touch();

-- ── helpers ──
create function private.gift_email() returns text language sql stable set search_path = '' as
$$ select lower(coalesce((select auth.jwt()) ->> 'email', '')) $$;

create function private.gift_member() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.gift_profiles where user_id = auth.uid()) $$;

create function private.gift_owns(l uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.gift_lists where id = l and owner_id = auth.uid()) $$;

create function private.gift_is_self(l uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select coalesce((select is_self from public.gift_lists where id = l), true) $$;

create function private.gift_can_edit(l uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select private.gift_member() and (private.gift_owns(l) or exists (
     select 1 from public.gift_list_shares s join public.gift_lists x on x.id = s.list_id
     where s.list_id = l and s.email = private.gift_email() and s.role = 'manage' and not x.is_self)) $$;

create function private.gift_can_see(l uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select private.gift_member() and (private.gift_owns(l) or exists (
     select 1 from public.gift_list_shares s where s.list_id = l and s.email = private.gift_email())) $$;

create function private.gift_my_recipient(r uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.gift_recipients where id = r and user_id = auth.uid()) $$;

-- ── row security ──
alter table public.gift_profiles enable row level security;
alter table public.gift_lists enable row level security;
alter table public.gift_list_shares enable row level security;
alter table public.gift_wishes enable row level security;
alter table public.gift_recipients enable row level security;
alter table public.gifts enable row level security;
alter table public.gift_claims enable row level security;

revoke all on public.gift_profiles, public.gift_lists, public.gift_list_shares, public.gift_wishes,
  public.gift_recipients, public.gifts, public.gift_claims from anon, authenticated;
grant all on public.gift_profiles, public.gift_lists, public.gift_list_shares, public.gift_wishes,
  public.gift_recipients, public.gifts, public.gift_claims to service_role;
grant select on public.gift_profiles, public.gift_claims to authenticated;
grant select, delete, insert (name), update (name) on public.gift_lists to authenticated;
grant select, delete, insert (list_id, email, role) on public.gift_list_shares to authenticated;
grant select, delete, insert (list_id, title, url, price, store, notes, amazonable),
  update (title, url, price, store, notes, amazonable) on public.gift_wishes to authenticated;
grant select, delete, insert (name, budget, notes, birthday, list_id), update (name, budget, notes, birthday, archived, list_id)
  on public.gift_recipients to authenticated;
grant select, delete,
  insert (recipient_id, occasion, year, title, status, price, store, order_url, carrier, tracking_number, tracking_url, expected_date, notes, amazonable,
    tracking_registered, tracking_status, tracking_event, tracking_checked_at, delivered_notified),
  update (recipient_id, occasion, year, title, status, price, store, order_url, carrier, tracking_number, tracking_url, expected_date, notes, amazonable,
    tracking_registered, tracking_status, tracking_event, tracking_checked_at, delivered_notified)
  on public.gifts to authenticated;

create policy "own profile" on public.gift_profiles for select to authenticated using (user_id = (select auth.uid()));

create policy "see lists shared with me" on public.gift_lists for select to authenticated using (owner_id = (select auth.uid()) or private.gift_can_see(id));
create policy "add managed list" on public.gift_lists for insert to authenticated with check (owner_id = (select auth.uid()) and not is_self and private.gift_member());
create policy "rename own list" on public.gift_lists for update to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));
create policy "delete managed list" on public.gift_lists for delete to authenticated using (owner_id = (select auth.uid()) and not is_self);

create policy "editors see shares" on public.gift_list_shares for select to authenticated using (private.gift_can_edit(list_id) or email = private.gift_email());
create policy "editors share" on public.gift_list_shares for insert to authenticated
  with check (private.gift_can_edit(list_id) and (role = 'view' or (private.gift_owns(list_id) and not private.gift_is_self(list_id))));
create policy "editors unshare, or leave" on public.gift_list_shares for delete to authenticated using (private.gift_can_edit(list_id) or email = private.gift_email());

create policy "see wishes" on public.gift_wishes for select to authenticated using (private.gift_can_see(list_id));
create policy "add wishes" on public.gift_wishes for insert to authenticated with check (private.gift_can_edit(list_id));
create policy "edit wishes" on public.gift_wishes for update to authenticated using (private.gift_can_edit(list_id)) with check (private.gift_can_edit(list_id));
create policy "delete wishes" on public.gift_wishes for delete to authenticated using (private.gift_can_edit(list_id));

create policy "own people" on public.gift_recipients for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and private.gift_member());
create policy "own gifts" on public.gifts for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and private.gift_member() and private.gift_my_recipient(recipient_id));
create policy "own claims only" on public.gift_claims for select to authenticated using (user_id = (select auth.uid()));

-- ── calls the app makes ──
-- Lets you in if you're already a member or someone shared a list with your email; sets up your own wants list.
create function public.gift_join() returns boolean language plpgsql security definer set search_path = '' as $$
declare nm text;
begin
  if auth.uid() is null then return false; end if;
  if not exists (select 1 from public.gift_profiles where user_id = auth.uid()) then
    if private.gift_email() = '' or not exists (select 1 from public.gift_list_shares where email = private.gift_email()) then return false; end if;
    insert into public.gift_profiles(user_id) values (auth.uid()) on conflict do nothing;
  end if;
  nm := split_part(trim(coalesce(auth.jwt() -> 'user_metadata' ->> 'full_name', '')), ' ', 1);
  insert into public.gift_lists(owner_id, name, is_self)
    values (auth.uid(), left(coalesce(nullif(nm, ''), split_part(private.gift_email(), '@', 1)), 60), true)
    on conflict (owner_id) where is_self do nothing;
  return true;
end $$;

-- What's taken, for every list I can see EXCEPT my own wants. Doesn't say by whom.
create function public.gift_taken() returns table (wish_id uuid, mine boolean) language sql stable security definer set search_path = '' as $$
  select c.wish_id, c.user_id = auth.uid()
  from public.gift_claims c join public.gift_wishes w on w.id = c.wish_id join public.gift_lists l on l.id = w.list_id
  where private.gift_can_see(l.id) and not (l.is_self and l.owner_id = auth.uid())
$$;

-- "I'm getting this": copies the wish to my gifts and locks it, all or nothing.
create function public.gift_claim(p_wish uuid, p_recipient uuid, p_new_name text, p_occasion text, p_year int) returns uuid
language plpgsql security definer set search_path = '' as $$
declare w public.gift_wishes; l public.gift_lists; r uuid := p_recipient; g uuid;
begin
  select * into w from public.gift_wishes where id = p_wish;
  if w.id is null or not private.gift_can_see(w.list_id) then raise exception 'That item is no longer on the list'; end if;
  select * into l from public.gift_lists where id = w.list_id;
  if l.is_self and l.owner_id = auth.uid() then raise exception 'This is your own list'; end if;
  if r is null then
    insert into public.gift_recipients(user_id, name, list_id) values (auth.uid(), left(coalesce(nullif(trim(p_new_name), ''), l.name), 60), l.id) returning id into r;
  else
    if not private.gift_my_recipient(r) then raise exception 'Pick someone from your list'; end if;
    update public.gift_recipients set list_id = l.id, archived = false where id = r;
  end if;
  insert into public.gifts(user_id, recipient_id, occasion, year, title, price, store, order_url, notes, amazonable, wish_id, from_wish)
    values (auth.uid(), r, coalesce(nullif(trim(p_occasion), ''), 'Christmas'), p_year, w.title, w.price, w.store, w.url, w.notes, w.amazonable, w.id, true)
    returning id into g;
  insert into public.gift_claims(wish_id, user_id, gift_id) values (w.id, auth.uid(), g);
  return g;
exception when unique_violation then raise exception 'Someone else is already getting this one';
end $$;

-- People who shared their own wants with me, and whether I've shared mine back.
create function public.gift_shared_back() returns table (list_id uuid, shared boolean) language sql stable security definer set search_path = '' as $$
  select l.id, exists (select 1 from public.gift_lists m join public.gift_list_shares s on s.list_id = m.id join auth.users u on u.id = l.owner_id
                       where m.owner_id = auth.uid() and m.is_self and s.email = lower(u.email))
  from public.gift_lists l where l.is_self and l.owner_id <> auth.uid() and private.gift_can_see(l.id)
$$;

create function public.gift_share_back(p_list uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  if private.gift_owns(p_list) or private.gift_is_self(p_list) is not true or not private.gift_can_see(p_list) then raise exception 'Not available'; end if;
  insert into public.gift_list_shares(list_id, email)
    select m.id, lower(u.email) from public.gift_lists m, public.gift_lists l join auth.users u on u.id = l.owner_id
    where m.owner_id = auth.uid() and m.is_self and l.id = p_list on conflict do nothing;
end $$;

revoke execute on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated, service_role;
revoke execute on function public.gift_join(), public.gift_taken(), public.gift_claim(uuid,uuid,text,text,int), public.gift_shared_back(), public.gift_share_back(uuid) from public, anon;
grant execute on function public.gift_join(), public.gift_taken(), public.gift_claim(uuid,uuid,text,text,int), public.gift_shared_back(), public.gift_share_back(uuid) to authenticated;

-- ── tracking schedule (migration gift_tracking_schedule) ──
create extension if not exists pg_cron;
create extension if not exists pg_net;
select vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'gift_cron_secret','Gift Tracker: lets the scheduled job call the gift-tracking function');
create function public.gift_check_cron_secret(p_secret text) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from vault.decrypted_secrets where name = 'gift_cron_secret' and decrypted_secret = p_secret) $$;
revoke execute on function public.gift_check_cron_secret(text) from public, anon, authenticated;
grant execute on function public.gift_check_cron_secret(text) to service_role;
select cron.schedule('gift-tracking-sync','23 */3 * * *',$job$
  select net.http_post(
    url := 'https://bkhhcsmbpnlgsnbzblov.supabase.co/functions/v1/gift-tracking',
    headers := jsonb_build_object('Content-Type','application/json','x-cron-secret',(select decrypted_secret from vault.decrypted_secrets where name='gift_cron_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 30000);
$job$);
