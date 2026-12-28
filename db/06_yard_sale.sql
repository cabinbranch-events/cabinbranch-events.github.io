-- Community yard sale: seller sign-up, donation pickup requests, and the shoppers' map. Additive only: uses the residents' accounts from 01_portal.sql.
-- Exact addresses leave the database only through portal_sale_list(), and only while the map is on, from 7 days before the sale until the end of sale day.
-- Until "visible" is switched on, only organizers can see or use any of it.
create table public.portal_sales (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null unique references public.portal_events(id),
  is_current boolean not null default true,
  sale_date date not null,
  rain_date date,
  opens time not null default '08:00',
  closes time not null default '14:00',
  deadline date not null,                        -- last day to sign up, change a listing, or (neighbors who aren't selling) request a pickup
  seller_pickup_until time not null default '15:30',  -- sellers request a pickup on sale day until this time
  pickup_max int check (pickup_max >= 0),        -- null = no limit
  charity text not null default '',
  note text not null default '' check (length(note) <= 400),   -- announcement at the top of the page
  visible boolean not null default false,        -- residents can see the yard sale page
  signup_open boolean not null default false,    -- sellers can sign up and pickups can be requested
  map_open boolean not null default false,       -- the map with exact addresses is public
  moved boolean not null default false,          -- the sale moved to the rain date
  check (rain_date > sale_date), check (deadline <= sale_date), check (opens < closes)
);
create unique index portal_sales_current on public.portal_sales(is_current) where is_current;
create table public.portal_sale_sellers (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.portal_sales(id),
  resident_id uuid not null references public.portal_residents(id),
  full_name text not null, phone text not null, contact text not null check (contact in ('text','call','email')),
  address text not null, lat double precision not null, lng double precision not null,
  place text not null check (place in ('front','rear','driveway','other')),
  directions text not null default '' check (length(directions) <= 200),
  opens time not null, closes time not null check (closes > opens),
  rain_ok boolean not null,
  categories text[] not null check (cardinality(categories) between 1 and 30),
  keywords text[] not null default '{}' check (cardinality(keywords) <= 5),
  featured text[] not null default '{}' check (cardinality(featured) <= 3),
  notes text not null default '' check (length(notes) <= 400),
  donate_maybe boolean not null default false,
  status text not null default 'on' check (status in ('on','cancelled','hidden')),   -- hidden = taken down by an organizer
  agreed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (sale_id, resident_id)
);
create unique index portal_sale_one_per_home on public.portal_sale_sellers(sale_id, public.norm_address(address)) where status <> 'cancelled';
create index portal_sale_sellers_resident on public.portal_sale_sellers(resident_id);
create table public.portal_sale_photos (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.portal_sale_sellers(id),
  path text not null unique,                     -- file name without "-s" and ".jpg"
  removed boolean not null default false,
  created_at timestamptz not null default now()
);
create index portal_sale_photos_seller on public.portal_sale_photos(seller_id);
create table public.portal_sale_pickups (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid not null references public.portal_sales(id),
  resident_id uuid not null references public.portal_residents(id),
  full_name text not null, phone text not null, email text not null, address text not null,
  notes text not null default '' check (length(notes) <= 300),
  status text not null default 'on' check (status in ('on','cancelled')),
  picked_up boolean not null default false,
  agreed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (sale_id, resident_id)
);
create index portal_sale_pickups_resident on public.portal_sale_pickups(resident_id);
alter table public.portal_sales enable row level security;
alter table public.portal_sale_sellers enable row level security;
alter table public.portal_sale_photos enable row level security;
alter table public.portal_sale_pickups enable row level security;
revoke all on public.portal_sales, public.portal_sale_sellers, public.portal_sale_photos, public.portal_sale_pickups from anon, authenticated;

-- ---------- helpers (not callable from the browser) ----------
create function public.portal_sale_clock() returns timestamp language sql stable set search_path to '' as $$ select now() at time zone 'America/New_York' $$;

-- The current sale, if this visitor may know about it.
create function public.portal_sale_row() returns public.portal_sales language sql stable security definer set search_path to '' as $$
  select s from public.portal_sales s where s.is_current and (s.visible or public.is_admin()) limit 1
$$;
create function public.portal_sale_day(s public.portal_sales) returns date language sql immutable set search_path to '' as $$ select case when s.moved then s.rain_date else s.sale_date end $$;

-- While the page is still hidden an organizer can try everything, whatever the switches say.
create function public.portal_sale_can_sign_up(s public.portal_sales) returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((s.visible and s.signup_open and public.portal_sale_clock()::date <= s.deadline) or (not s.visible and public.is_admin()), false)
$$;
create function public.portal_sale_map_public(s public.portal_sales) returns boolean language sql stable set search_path to '' as $$
  select coalesce(s.visible and s.map_open and public.portal_sale_clock()::date between s.sale_date - 7 and public.portal_sale_day(s), false)
$$;
-- '' = this resident can request a pickup now; otherwise the reason why not.
create function public.portal_sale_pickup_block(s public.portal_sales, r uuid) returns text language plpgsql stable security definer set search_path to '' as $$
declare t timestamp := public.portal_sale_clock(); d date := public.portal_sale_day(s); full_up boolean; selling boolean;
begin
  full_up := s.pickup_max is not null and (select count(*) from public.portal_sale_pickups p where p.sale_id = s.id and p.status = 'on' and p.resident_id is distinct from r) >= s.pickup_max;
  if not s.visible and public.is_admin() then return case when full_up then 'full' else '' end; end if;
  if not s.visible or not s.signup_open then return 'closed'; end if;
  selling := exists (select 1 from public.portal_sale_sellers x where x.sale_id = s.id and x.resident_id = r and x.status = 'on');
  if selling then
    if t::date < d then return 'sale_day'; end if;
    if t::date > d or t::time > s.seller_pickup_until then return 'closed'; end if;
  elsif t::date > s.deadline then return 'closed'; end if;
  return case when full_up then 'full' else '' end;
end $$;

-- ---------- everyone ----------
create function public.portal_sale() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident(); m public.portal_sale_sellers%rowtype; k public.portal_sale_pickups%rowtype;
begin
  if s.id is null then return null; end if;
  select * into m from public.portal_sale_sellers x where x.sale_id = s.id and x.resident_id = me and x.status <> 'cancelled';
  select * into k from public.portal_sale_pickups x where x.sale_id = s.id and x.resident_id = me and x.status = 'on';
  return to_jsonb(s) - 'is_current' - 'pickup_max' || jsonb_build_object(
    'day', public.portal_sale_day(s), 'over', public.portal_sale_clock()::date > public.portal_sale_day(s),
    'can_sign_up', public.portal_sale_can_sign_up(s), 'map_public', public.portal_sale_map_public(s),
    'homes', (select count(*) from public.portal_sale_sellers x where x.sale_id = s.id and x.status = 'on'),
    'pickup_block', public.portal_sale_pickup_block(s, me),
    'pickup_max', case when public.is_admin() then s.pickup_max end,
    'mine', case when m.id is not null then to_jsonb(m) - 'sale_id' - 'resident_id' - 'agreed_at' || jsonb_build_object('photos',
      (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'path', p.path) order by p.created_at), '[]'::jsonb) from public.portal_sale_photos p where p.seller_id = m.id and not p.removed)) end,
    'pickup', case when k.id is not null then to_jsonb(k) - 'sale_id' - 'resident_id' - 'agreed_at' - 'picked_up' end);
end $$;

-- The homes on the map. No names, phones or emails, ever. Empty for residents until the map is on; organizers can check it before that.
create function public.portal_sale_list() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row();
begin
  if s.id is null or not (public.portal_sale_map_public(s) or public.is_admin()) then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'address', btrim(split_part(x.address, ',', 1)), 'lat', x.lat, 'lng', x.lng, 'place', x.place, 'directions', x.directions,
      'opens', x.opens, 'closes', x.closes, 'categories', x.categories, 'keywords', x.keywords, 'featured', x.featured, 'notes', x.notes,
      'photos', (select coalesce(jsonb_agg(p.path order by p.created_at), '[]'::jsonb) from public.portal_sale_photos p where p.seller_id = x.id and not p.removed)) order by x.address), '[]'::jsonb)
    from public.portal_sale_sellers x where x.sale_id = s.id and x.status = 'on' and (x.rain_ok or not s.moved));
end $$;

-- ---------- residents ----------
create function public.portal_sale_words(j jsonb, most int, longest int) returns text[] language sql immutable set search_path to '' as $$
  select coalesce(array(select left(btrim(w), longest) from jsonb_array_elements_text(case when jsonb_typeof(j) = 'array' then j else '[]'::jsonb end) with ordinality t(w, n) where btrim(w) <> '' order by n limit most), '{}')
$$;
create function public.portal_sale_check_address(ad text) returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if exists (select 1 from public.portal_addresses) and not exists (select 1 from public.portal_addresses where norm = public.norm_address(split_part(ad, ',', 1))) then raise exception 'ADDRESS_NOT_FOUND'; end if;
end $$;

-- Signs a home up, or changes its listing. The address is always the one on the account, so nobody can list a neighbor's home.
create function public.portal_sale_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident(); r public.portal_residents%rowtype; old text; v uuid;
  nm text := btrim(coalesce(p->>'full_name','')); ph text := btrim(coalesce(p->>'phone','')); la double precision := (p->>'lat')::double precision; ln double precision := (p->>'lng')::double precision;
  o time := coalesce(nullif(p->>'opens','')::time, s.opens); c time := coalesce(nullif(p->>'closes','')::time, s.closes); cats text[] := public.portal_sale_words(p->'categories', 30, 60);
begin
  if me is null then raise exception 'Please sign in again to sign up.'; end if;
  if s.id is null then raise exception 'The yard sale is not open yet.'; end if;
  if not public.portal_sale_can_sign_up(s) then raise exception 'Sign-ups and changes are closed. You can still take your home off the list.'; end if;
  select * into r from public.portal_residents where id = me;
  perform public.portal_sale_check_address(r.address);
  select status into old from public.portal_sale_sellers where sale_id = s.id and resident_id = me;
  if old = 'hidden' then raise exception 'An organizer took this listing down. Please contact the Social Committee.'; end if;
  if length(nm) not between 3 and 100 then raise exception 'Please enter your full name.'; end if;
  if length(regexp_replace(ph, '\D', '', 'g')) not between 10 and 15 or length(ph) > 30 then raise exception 'Please enter a phone number with area code.'; end if;
  if coalesce(p->>'contact','') not in ('text','call','email') then raise exception 'Please choose how we should contact you.'; end if;
  if coalesce(p->>'place','') not in ('front','rear','driveway','other') then raise exception 'Please choose where shoppers will find your sale.'; end if;
  if cardinality(cats) < 1 then raise exception 'Please choose at least one kind of item.'; end if;
  if la is null or ln is null or la not between 39.2125 and 39.2275 or ln not between -77.3075 and -77.2785 then raise exception 'Please mark your home on the map. The spot has to be in Cabin Branch.'; end if;
  if o < s.opens or c > s.closes or c <= o then raise exception 'Please choose hours within the sale hours.'; end if;
  if (p->>'rain_ok')::boolean is null then raise exception 'Please tell us about the rain date.'; end if;
  if (p->>'agreed')::boolean is not true then raise exception 'Please check the box to agree before you sign up.'; end if;
  begin
    insert into public.portal_sale_sellers as x (sale_id, resident_id, full_name, phone, contact, address, lat, lng, place, directions, opens, closes, rain_ok, categories, keywords, featured, notes, donate_maybe)
    values (s.id, me, nm, ph, p->>'contact', r.address, la, ln, p->>'place', left(btrim(coalesce(p->>'directions','')), 200), o, c, (p->>'rain_ok')::boolean, cats,
      public.portal_sale_words(p->'keywords', 5, 60), public.portal_sale_words(p->'featured', 3, 120), left(btrim(coalesce(p->>'notes','')), 400), coalesce((p->>'donate_maybe')::boolean, false))
    on conflict (sale_id, resident_id) do update set full_name = excluded.full_name, phone = excluded.phone, contact = excluded.contact, address = excluded.address, lat = excluded.lat, lng = excluded.lng,
      place = excluded.place, directions = excluded.directions, opens = excluded.opens, closes = excluded.closes, rain_ok = excluded.rain_ok, categories = excluded.categories, keywords = excluded.keywords,
      featured = excluded.featured, notes = excluded.notes, donate_maybe = excluded.donate_maybe, status = 'on', agreed_at = now(), updated_at = now()
      where x.status <> 'hidden'
    returning id into v;
  exception when unique_violation then raise exception 'Your home is already signed up from another account in your household.';
  end;
  return v;
end $$;

-- Always possible, even after the deadline. Returns the photo files so the page can delete them.
create function public.portal_sale_cancel() returns jsonb language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident(); v uuid; files jsonb;
begin
  if me is null then raise exception 'Please sign in again.'; end if;
  update public.portal_sale_sellers set status = 'cancelled', updated_at = now() where sale_id = s.id and resident_id = me and status <> 'hidden' returning id into v;
  if v is null then return '[]'::jsonb; end if;
  with gone as (update public.portal_sale_photos set removed = true where seller_id = v and not removed returning path) select coalesce(jsonb_agg(path), '[]'::jsonb) into files from gone;
  return files;
end $$;

create function public.portal_sale_photo_add(p_path text) returns uuid language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident(); x uuid; v uuid;
begin
  if me is null then raise exception 'Please sign in again to add photos.'; end if;
  if s.id is null or not public.portal_sale_can_sign_up(s) then raise exception 'Changes to listings are closed.'; end if;
  select id into x from public.portal_sale_sellers where sale_id = s.id and resident_id = me and status = 'on' for update;
  if x is null then raise exception 'Please sign up your home first.'; end if;
  if (select count(*) from public.portal_sale_photos where seller_id = x and not removed) >= 3 then raise exception 'You can show up to 3 photos.'; end if;
  if split_part(coalesce(p_path,''), '/', 1) <> auth.uid()::text or (select count(*) from storage.objects o where o.bucket_id = 'portal-sale-photos' and o.name in (p_path || '.jpg', p_path || '-s.jpg')) <> 2 then
    raise exception 'The photo did not upload. Please try again.'; end if;
  insert into public.portal_sale_photos (seller_id, path) values (x, p_path) returning id into v;
  return v;
end $$;

create function public.portal_sale_photo_remove(p_photo uuid) returns text language plpgsql security definer set search_path to '' as $$
declare v text;
begin
  update public.portal_sale_photos p set removed = true where p.id = p_photo and (public.is_admin()
    or exists (select 1 from public.portal_sale_sellers x where x.id = p.seller_id and x.resident_id = public.portal_current_resident())) returning path into v;
  if v is null then raise exception 'You can only take down your own photos.'; end if;
  return v;
end $$;

create function public.portal_sale_pickup_save(p jsonb) returns text language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident(); r public.portal_residents%rowtype; why text;
  nm text := btrim(coalesce(p->>'full_name','')); ph text := btrim(coalesce(p->>'phone','')); em text := lower(btrim(coalesce(p->>'email','')));
begin
  if me is null then raise exception 'Please sign in again to request a pickup.'; end if;
  if s.id is null then raise exception 'Donation pickups are not open yet.'; end if;
  perform 1 from public.portal_sales where id = s.id for update;   -- one request at a time, so the limit holds
  why := public.portal_sale_pickup_block(s, me);
  if why = 'full' then raise exception 'Our volunteers are fully booked, so we can’t take more pickups.'; end if;
  if why = 'sale_day' then raise exception 'You’re selling, so you can request your pickup on sale day.'; end if;
  if why <> '' then raise exception 'Donation pickup requests are closed.'; end if;
  select * into r from public.portal_residents where id = me;
  perform public.portal_sale_check_address(r.address);
  if length(nm) not between 3 and 100 then raise exception 'Please enter the contact person’s name.'; end if;
  if length(regexp_replace(ph, '\D', '', 'g')) not between 10 and 15 or length(ph) > 30 then raise exception 'Please enter a phone number with area code.'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(em) > 200 then raise exception 'Please enter a valid email address.'; end if;
  if (p->>'agreed')::boolean is not true then raise exception 'Please confirm that you will be home and help load your donations.'; end if;
  insert into public.portal_sale_pickups (sale_id, resident_id, full_name, phone, email, address, notes) values (s.id, me, nm, ph, em, r.address, left(btrim(coalesce(p->>'notes','')), 300))
    on conflict (sale_id, resident_id) do update set full_name = excluded.full_name, phone = excluded.phone, email = excluded.email, address = excluded.address, notes = excluded.notes, status = 'on', agreed_at = now();
  return 'ok';
end $$;

create function public.portal_sale_pickup_cancel() returns text language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident();
begin
  if me is null then raise exception 'Please sign in again.'; end if;
  update public.portal_sale_pickups set status = 'cancelled' where sale_id = s.id and resident_id = me;
  return 'ok';
end $$;

-- ---------- organizers ----------
create function public.portal_admin_sale() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s public.portal_sales;
begin
  perform public.portal_require_organizer();
  s := public.portal_sale_row();
  return jsonb_build_object(
    'sellers', (select coalesce(jsonb_agg(to_jsonb(x) - 'sale_id' - 'resident_id' || jsonb_build_object('email', r.email,
        'photos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'path', p.path) order by p.created_at), '[]'::jsonb) from public.portal_sale_photos p where p.seller_id = x.id and not p.removed)) order by x.address), '[]'::jsonb)
      from public.portal_sale_sellers x join public.portal_residents r on r.id = x.resident_id where x.sale_id = s.id and x.status <> 'cancelled'),
    'pickups', (select coalesce(jsonb_agg(to_jsonb(k) - 'sale_id' - 'resident_id' || jsonb_build_object('selling', exists (select 1 from public.portal_sale_sellers x where x.sale_id = s.id and x.resident_id = k.resident_id and x.status = 'on')) order by k.address), '[]'::jsonb)
      from public.portal_sale_pickups k where k.sale_id = s.id and k.status = 'on'));
end $$;

create function public.portal_admin_sale_set(p jsonb) returns text language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales;
begin
  perform public.portal_require_organizer();
  s := public.portal_sale_row();
  s := jsonb_populate_record(s, p - 'id' - 'event_id' - 'is_current');
  if s.moved and s.rain_date is null then raise exception 'Set a rain date first.'; end if;
  if s.rain_date <= s.sale_date then raise exception 'The rain date must be after the sale date.'; end if;
  if s.deadline > s.sale_date then raise exception 'The deadline can’t be after the sale date.'; end if;
  if s.closes <= s.opens then raise exception 'The closing time must be after the opening time.'; end if;
  update public.portal_sales set sale_date = s.sale_date, rain_date = s.rain_date, opens = s.opens, closes = s.closes, deadline = s.deadline, seller_pickup_until = s.seller_pickup_until, pickup_max = s.pickup_max,
    charity = s.charity, note = btrim(s.note), visible = s.visible, signup_open = s.signup_open, map_open = s.map_open, moved = s.moved where id = s.id;
  return 'ok';
end $$;

create function public.portal_admin_sale_hide(p_seller uuid, p_hidden boolean) returns text language plpgsql security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  update public.portal_sale_sellers set status = case when p_hidden then 'hidden' else 'on' end where id = p_seller and status <> 'cancelled';
  return 'ok';
end $$;

create function public.portal_admin_sale_picked_up(p_pickup uuid, p_done boolean) returns text language plpgsql security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  update public.portal_sale_pickups set picked_up = coalesce(p_done, false) where id = p_pickup;
  return 'ok';
end $$;

-- ---------- photo files ----------
create function public.portal_sale_photo_visible(p_name text) returns boolean language sql stable security definer set search_path to '' as $$
  select p_name like auth.uid()::text || '/%' or public.is_admin() or exists (select 1 from public.portal_sales s join public.portal_sale_sellers x on x.sale_id = s.id join public.portal_sale_photos p on p.seller_id = x.id
    where s.is_current and public.portal_sale_map_public(s) and x.status = 'on' and (x.rain_ok or not s.moved) and not p.removed and p.path = regexp_replace(p_name, '(-s)?\.jpg$', ''))
$$;
create function public.portal_sale_photo_can_upload(p_name text) returns boolean language sql stable security definer set search_path to '' as $$
  select public.portal_current_resident() is not null and p_name ~ ('^' || auth.uid()::text || '/[0-9a-f-]{36}(-s)?\.jpg$')
    and coalesce(public.portal_sale_can_sign_up(public.portal_sale_row()), false)
    and (select count(*) from storage.objects o where o.bucket_id = 'portal-sale-photos' and o.name like auth.uid()::text || '/%') < 40
    and not exists (select 1 from public.portal_sale_photos p where p.path = regexp_replace(p_name, '(-s)?\.jpg$', ''))
$$;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('portal-sale-photos', 'portal-sale-photos', false, 4194304, array['image/jpeg']);
create policy portal_sale_photos_read on storage.objects for select to anon, authenticated using (bucket_id = 'portal-sale-photos' and public.portal_sale_photo_visible(name));
create policy portal_sale_photos_upload on storage.objects for insert to authenticated with check (bucket_id = 'portal-sale-photos' and public.portal_sale_photo_can_upload(name));
create policy portal_sale_photos_delete on storage.objects for delete to authenticated using (bucket_id = 'portal-sale-photos' and (name like (select auth.uid())::text || '/%' or public.is_admin()));

-- ---------- who may call what ----------
do $$ declare f regprocedure; n text; begin
  for f, n in select p.oid::regprocedure, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and (p.proname like 'portal\_sale%' or p.proname like 'portal\_admin\_sale%') loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    if n in ('portal_sale','portal_sale_list','portal_sale_photo_visible') then execute format('grant execute on function %s to anon, authenticated', f);
    elsif n in ('portal_sale_save','portal_sale_cancel','portal_sale_photo_add','portal_sale_photo_remove','portal_sale_pickup_save','portal_sale_pickup_cancel','portal_sale_photo_can_upload') or n like 'portal\_admin\_%' then
      execute format('grant execute on function %s to authenticated', f);
    end if;
  end loop;
end $$;

-- The spring sale, hidden from residents. Everything here can be changed on the Organizer page.
insert into public.portal_sales (event_id, sale_date, rain_date, deadline, charity)
  select id, '2027-05-01', '2027-05-02', '2027-04-29', 'the Salvation Army' from public.portal_events where slug = 'spring-yard-sale';
