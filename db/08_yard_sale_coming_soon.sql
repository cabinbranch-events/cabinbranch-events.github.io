-- Yard sale "Coming soon" page for residents, and the list of people who want an email when registration opens. Additive only.
-- What residents see: nothing (coming_soon and visible off), the coming soon page (coming_soon on), or the full page (visible on).
alter table public.portal_sales add column coming_soon boolean not null default false;
create table public.portal_sale_notify (
  sale_id uuid not null references public.portal_sales(id),
  email text not null check (length(email) <= 200),
  created_at timestamptz not null default now(),
  sent_at timestamptz,                           -- set once the "registration is open" email has gone out; the site can't send email yet
  primary key (sale_id, email)
);
alter table public.portal_sale_notify enable row level security;
revoke all on public.portal_sale_notify from anon, authenticated;

-- Anyone may leave an email, no account needed. The answer never tells whether the email was already there.
create function public.portal_sale_notify_me(p_email text) returns text language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales; em text := lower(btrim(coalesce(p_email,'')));
begin
  select * into s from public.portal_sales x where x.is_current and (x.visible or x.coming_soon or public.is_admin());
  if s.id is null then raise exception 'This list is not open right now.'; end if;
  if em !~ '^[^@\s,;<>"]+@[^@\s,;<>"]+\.[^@\s,;<>"]+$' or length(em) > 200 then raise exception 'Please enter a valid email address.'; end if;
  if (select count(*) from public.portal_sale_notify where created_at > now() - interval '1 hour') >= 400 or (select count(*) from public.portal_sale_notify where sale_id = s.id) >= 5000 then
    raise exception 'A lot of people are signing up right now. Please try again in an hour.';
  end if;
  insert into public.portal_sale_notify (sale_id, email) values (s.id, em) on conflict do nothing;
  return 'ok';
end $$;
create function public.portal_admin_sale_notify_remove(p_email text) returns text language plpgsql security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  delete from public.portal_sale_notify n using public.portal_sales s where s.id = n.sale_id and s.is_current and n.email = p_email;
  return 'ok';
end $$;
revoke all on function public.portal_sale_notify_me(text), public.portal_admin_sale_notify_remove(text) from public, anon, authenticated;
grant execute on function public.portal_sale_notify_me(text) to anon, authenticated;
grant execute on function public.portal_admin_sale_notify_remove(text) to authenticated;

create or replace function public.portal_sale() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s public.portal_sales := public.portal_sale_row(); me uuid := public.portal_current_resident(); m public.portal_sale_sellers%rowtype; k public.portal_sale_pickups%rowtype;
begin
  if s.id is null then   -- the full page isn't on: only what the coming soon page shows
    return (select jsonb_build_object('event_id', x.event_id, 'visible', false, 'day', public.portal_sale_day(x), 'over', public.portal_sale_clock()::date > public.portal_sale_day(x))
      from public.portal_sales x where x.is_current and x.coming_soon);
  end if;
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
create or replace function public.portal_admin_sale() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s public.portal_sales;
begin
  perform public.portal_require_organizer();
  s := public.portal_sale_row();
  return jsonb_build_object(
    'sellers', (select coalesce(jsonb_agg(to_jsonb(x) - 'sale_id' - 'resident_id' || jsonb_build_object('email', r.email,
        'photos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'path', p.path) order by p.created_at), '[]'::jsonb) from public.portal_sale_photos p where p.seller_id = x.id and not p.removed)) order by x.address), '[]'::jsonb)
      from public.portal_sale_sellers x join public.portal_residents r on r.id = x.resident_id where x.sale_id = s.id and x.status <> 'cancelled'),
    'pickups', (select coalesce(jsonb_agg(to_jsonb(k) - 'sale_id' - 'resident_id' || jsonb_build_object('selling', exists (select 1 from public.portal_sale_sellers x where x.sale_id = s.id and x.resident_id = k.resident_id and x.status = 'on')) order by k.address), '[]'::jsonb)
      from public.portal_sale_pickups k where k.sale_id = s.id and k.status = 'on'),
    'notify', (select coalesce(jsonb_agg(jsonb_build_object('email', n.email, 'sent', n.sent_at is not null) order by n.created_at), '[]'::jsonb) from public.portal_sale_notify n where n.sale_id = s.id));
end $$;
create or replace function public.portal_admin_sale_set(p jsonb) returns text language plpgsql security definer set search_path to '' as $$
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
    charity = s.charity, note = btrim(s.note), visible = s.visible, coming_soon = s.coming_soon, signup_open = s.signup_open, map_open = s.map_open, moved = s.moved where id = s.id;
  return 'ok';
end $$;
