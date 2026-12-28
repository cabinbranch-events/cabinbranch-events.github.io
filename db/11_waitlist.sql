-- RSVP confirmation emails and the automatic waitlist. Additive only. Emails go through the shared outbox in db/10_mail.sql.
-- The rules: when a spot opens, the first household in line that fits gets it and an email, and has 48 hours to confirm. No answer: it goes to the next one.
-- A spot that opens less than 48 hours before the date is held for that one household until the start, and passed on only if they say they can't come.
create table public.portal_waitlist (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.portal_sessions(id),
  resident_id uuid not null references public.portal_residents(id),
  adults int not null check (adults >= 1),
  kids int not null default 0 check (kids >= 0),
  status text not null default 'waiting' check (status in ('waiting','offered','confirmed','declined','expired','left')),
  token uuid not null unique default gen_random_uuid(),   -- the private link in the email
  joined_at timestamptz not null default clock_timestamp(),
  offered_at timestamptz,
  expires_at timestamptz,                                 -- the spot is held until then
  told boolean not null default false                     -- joining was mentioned in an email
);
create unique index portal_waitlist_once on public.portal_waitlist (session_id, resident_id) where status in ('waiting','offered');
create index portal_waitlist_resident on public.portal_waitlist (resident_id);
alter table public.portal_waitlist enable row level security;
revoke all on public.portal_waitlist from anon, authenticated;

-- What the last email said about an RSVP. Everyone who signed up before this file counts as told, so they get no surprise email.
alter table public.portal_rsvps add column told text;
update public.portal_rsvps set told = status || ' ' || adults || ' ' || kids where told is null;
alter table public.portal_residents add column mail_due timestamptz;   -- one email a few minutes after the last change, however many dates were picked

-- ---------- helpers (not callable from the browser) ----------
-- Spots held for somebody on the waitlist count as taken.
create or replace function public.portal_going(p_session uuid) returns int language sql stable security definer set search_path to '' as $$
  select (coalesce((select sum(adults + kids) from public.portal_rsvps where session_id = p_session and status = 'going'), 0)
        + coalesce((select sum(adults + kids) from public.portal_waitlist where session_id = p_session and status = 'offered'), 0))::int
$$;
create function public.portal_people(a int, k int) returns text language sql immutable set search_path to '' as $$
  select a || case when a = 1 then ' adult' else ' adults' end || case when k > 0 then ' and ' || k || case when k = 1 then ' kid' else ' kids' end else '' end
$$;
create function public.portal_clock_text(t timestamptz) returns text language sql stable set search_path to '' as $$
  select to_char(t at time zone 'America/New_York', 'FMHH12:MI AM')
$$;
create function public.portal_day_text(t timestamptz) returns text language sql stable set search_path to '' as $$
  select to_char(t at time zone 'America/New_York', 'FMDay, FMMonth FMDD')
$$;
create function public.portal_when(s public.portal_sessions) returns text language sql stable set search_path to '' as $$
  select public.portal_day_text(s.starts_at) || case when (s.starts_at at time zone 'America/New_York')::time = '00:00' then ', time to be announced'
    else ', ' || public.portal_clock_text(s.starts_at) || coalesce(' to ' || public.portal_clock_text(s.ends_at), '') end
$$;
create function public.portal_name(e public.portal_events, s public.portal_sessions) returns text language sql immutable set search_path to '' as $$
  select e.title || case when s.label <> '' then ' (' || s.label || ')' else '' end
$$;
create function public.portal_hello(r public.portal_residents) returns jsonb language sql immutable set search_path to '' as $$
  select jsonb_build_object('p', 'Hi ' || split_part(btrim(r.full_name), ' ', 1) || ',')
$$;

-- Ends holds that ran out, then offers free spots down the line. Runs after every change and every minute, always under the lock on the date.
create function public.portal_waitlist_fill(p_session uuid) returns void language plpgsql security definer set search_path to '' as $$
declare s public.portal_sessions; e public.portal_events; w record; r public.portal_residents; room int; till timestamptz; short boolean;
begin
  select * into s from public.portal_sessions where id = p_session for update;
  select * into e from public.portal_events where id = s.event_id;
  for w in select * from public.portal_waitlist where session_id = p_session and status = 'offered' and expires_at <= now() loop
    -- The 48 hours start when the email leaves. If it is still stuck in the outbox, keep holding.
    if s.starts_at > now() and public.portal_mail_status('offer:' || w.id) = 'waiting' then
      update public.portal_waitlist set expires_at = least(now() + interval '48 hours', s.starts_at) where id = w.id;
      continue;
    end if;
    update public.portal_waitlist set status = 'expired' where id = w.id;
    if s.starts_at > now() and not s.cancelled then
      select * into r from public.portal_residents where id = w.resident_id;
      perform public.portal_mail_queue('offer-over:' || w.id, r.email, 'Your held spot for ' || e.title || ' was released', jsonb_build_array(public.portal_hello(r),
        jsonb_build_object('p', 'We didn’t hear back within 48 hours, so the spot we were holding for you was released to the next neighbor on the waitlist.'),
        jsonb_build_object('facts', jsonb_build_array(jsonb_build_array('Event', public.portal_name(e, s)), jsonb_build_array('When', public.portal_when(s)))),
        jsonb_build_object('p', 'Still want to come? You can RSVP or join the waitlist again.'),
        jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('See events', public.portal_site()))),
        jsonb_build_object('why', 'You’re getting this email because you joined a waitlist on the Cabin Branch events page.')), now(), s.starts_at, 3);
    end if;
  end loop;
  if s.cancelled or not s.rsvp_open or not e.published or s.starts_at <= now() then return; end if;
  room := s.capacity - public.portal_going(p_session);
  short := s.starts_at <= now() + interval '48 hours';
  till := least(now() + interval '48 hours', s.starts_at);
  for w in select l.* from public.portal_waitlist l join public.portal_residents x on x.id = l.resident_id and not x.blocked
      where l.session_id = p_session and l.status = 'waiting' order by l.joined_at, l.id loop
    exit when room < 1;
    continue when w.adults + w.kids > room;   -- too big for what is free: they keep their place, and the spot isn't left empty
    room := room - w.adults - w.kids;
    update public.portal_waitlist set status = 'offered', offered_at = now(), expires_at = till, told = true where id = w.id;
    select * into r from public.portal_residents where id = w.resident_id;
    perform public.portal_mail_queue('offer:' || w.id, r.email, 'A spot opened for you: ' || e.title || ', ' || public.portal_day_text(s.starts_at), jsonb_build_array(public.portal_hello(r),
      jsonb_build_object('p', 'Good news! You’re next on the waitlist, and we’re holding a spot for you.'),
      jsonb_build_object('facts', jsonb_build_array(jsonb_build_array('Event', public.portal_name(e, s)), jsonb_build_array('When', public.portal_when(s)), jsonb_build_array('Where', e.location),
        jsonb_build_array('Who', public.portal_people(w.adults, w.kids)),
        jsonb_build_array('Confirm by', case when short then 'The start of the event' else public.portal_day_text(till) || ', ' || public.portal_clock_text(till) end))),
      jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Confirm my spot', public.portal_site() || '#spot/' || w.token))),
      jsonb_build_object('p', case when short then 'This one is coming up soon, so the spot is yours until it starts.' else 'If we don’t hear from you within 48 hours, the spot goes to the next neighbor.' end
        || ' If you can’t come, use the same button and choose “I can’t come”, so somebody else can have it.'),
      jsonb_build_object('why', 'You’re getting this email because you joined a waitlist on the Cabin Branch events page.')), now(), s.starts_at, 1);
  end loop;
end $$;

-- One email with everything a household has signed up for, sent once they have stopped changing things for a few minutes.
create function public.portal_rsvp_mail(p_resident uuid) returns void language plpgsql security definer set search_path to '' as $$
declare r public.portal_residents; going text[]; off text[]; line text[]; fresh int; joined int; b jsonb; subj text;
begin
  update public.portal_residents set mail_due = null where id = p_resident returning * into r;
  if r.blocked then return; end if;
  with x as (select v.*, public.portal_name(e, s) || ': ' || public.portal_when(s) || case when e.location <> '' then ', ' || e.location else '' end as d,
      s.starts_at, v.status || ' ' || v.adults || ' ' || v.kids as now_is
    from public.portal_rsvps v join public.portal_sessions s on s.id = v.session_id join public.portal_events e on e.id = s.event_id
    where v.resident_id = p_resident and s.starts_at > now() and not s.cancelled and e.published)
  select array_agg(d || '. ' || public.portal_people(adults, kids) order by starts_at) filter (where status = 'going'),
    array_agg(d order by starts_at) filter (where status = 'cancelled' and told like 'going%'),
    count(*) filter (where status = 'going' and told is distinct from now_is) into going, off, fresh from x;
  select array_agg(public.portal_name(e, s) || ': ' || public.portal_when(s) || '. ' || public.portal_people(w.adults, w.kids) order by s.starts_at), count(*) filter (where not w.told) into line, joined
    from public.portal_waitlist w join public.portal_sessions s on s.id = w.session_id join public.portal_events e on e.id = s.event_id
    where w.resident_id = p_resident and w.status = 'waiting' and s.starts_at > now() and not s.cancelled and e.published;
  update public.portal_rsvps set told = status || ' ' || adults || ' ' || kids where resident_id = p_resident and (told is not null or status = 'going');
  update public.portal_waitlist set told = true where resident_id = p_resident and status = 'waiting';
  if fresh = 0 and joined = 0 and off is null then return; end if;   -- signed up and changed their mind within minutes
  subj := case when fresh > 0 then 'Your Cabin Branch RSVP is confirmed' when joined > 0 then 'You’re on the waitlist' else 'Your RSVP is cancelled' end;
  b := jsonb_build_array(public.portal_hello(r), jsonb_build_object('p', case when fresh > 0 then 'Thank you for signing up. We look forward to seeing you!'
    when joined > 0 then 'Thank you for signing up. You’re on the waitlist.' else 'Your RSVP is cancelled. Thank you for letting us know.' end));
  if off is not null then b := b || jsonb_build_array(jsonb_build_object('h', 'Cancelled'), jsonb_build_object('list', to_jsonb(off))); end if;
  if going is not null then b := b || jsonb_build_array(jsonb_build_object('h', 'You’re going to'), jsonb_build_object('list', to_jsonb(going))); end if;
  if line is not null then b := b || jsonb_build_array(jsonb_build_object('h', 'You’re on the waitlist for'), jsonb_build_object('list', to_jsonb(line)),
    jsonb_build_object('p', 'If a spot opens, we’ll email you and hold it for up to 48 hours while you confirm.')); end if;
  if going is not null then b := b || jsonb_build_array(jsonb_build_object('p', 'If your plans change, please cancel your RSVP so a neighbor can have the spot.')); end if;
  b := b || jsonb_build_array(jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('See or change my RSVPs', public.portal_site() || '#my-rsvps'))),
    jsonb_build_object('why', 'You’re getting this email because you signed up on the Cabin Branch events page.'));
  perform public.portal_mail_queue('rsvp:' || p_resident || ':' || extract(epoch from clock_timestamp()), r.email, subj, b, now(), now() + interval '3 days', 3);
end $$;

-- Every minute: end holds, offer spots, send confirmations. One problem must not stop the rest.
create function public.portal_waitlist_tick() returns void language plpgsql security definer set search_path to '' as $$
declare x uuid;
begin
  for x in select distinct w.session_id from public.portal_waitlist w where w.status in ('waiting','offered') loop
    begin perform public.portal_waitlist_fill(x); exception when others then raise warning 'waitlist %: %', x, sqlerrm; end;
  end loop;
  for x in select id from public.portal_residents where mail_due <= now() order by mail_due limit 100 for update skip locked loop
    begin perform public.portal_rsvp_mail(x); exception when others then raise warning 'rsvp email %: %', x, sqlerrm; end;
  end loop;
end $$;

-- ---------- residents ----------
create or replace function public.portal_list() returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(to_jsonb(e) - 'source_event' - 'created_at' || jsonb_build_object('sessions', (
    select coalesce(jsonb_agg(to_jsonb(s) - 'event_id' || jsonb_build_object(
      'spots_left', case when s.capacity is null then null else greatest(s.capacity - public.portal_going(s.id), 0) end,
      'waiting', (select count(*) from public.portal_waitlist w where w.session_id = s.id and w.status = 'waiting')) order by s.starts_at), '[]'::jsonb)
    from public.portal_sessions s where s.event_id = e.id)) order by e.sort_date, e.title), '[]'::jsonb)
  from public.portal_events e where e.published or public.is_admin()
$$;
create or replace function public.portal_me() returns jsonb language plpgsql security definer set search_path to '' as $$
declare m public.members%rowtype; r public.portal_residents%rowtype;
begin
  if auth.uid() is null then return null; end if;
  select * into r from public.portal_residents where user_id = auth.uid();
  if not found then
    select * into m from public.members where user_id = auth.uid() and active;
    if not found then return null; end if;
    insert into public.portal_residents (user_id, email, full_name, address) values (m.user_id, lower(m.email), m.full_name, m.address)
      on conflict (email) do update set user_id = excluded.user_id, full_name = excluded.full_name, address = excluded.address
      returning * into r;
  end if;
  return jsonb_build_object('full_name', r.full_name, 'email', r.email, 'address', r.address, 'blocked', r.blocked,
    'organizer', public.is_admin(),
    'rsvps', (select coalesce(jsonb_agg(jsonb_build_object('session_id', v.session_id, 'adults', v.adults, 'kids', v.kids)), '[]'::jsonb)
              from public.portal_rsvps v where v.resident_id = r.id and v.status <> 'cancelled'),
    'waitlist', (select coalesce(jsonb_agg(jsonb_build_object('session_id', w.session_id, 'adults', w.adults, 'kids', w.kids, 'status', w.status, 'confirm_by', w.expires_at,
                'token', case when w.status = 'offered' then w.token end,
                'place', (select count(*) from public.portal_waitlist o where o.session_id = w.session_id and o.status = 'waiting' and (o.joined_at, o.id) <= (w.joined_at, w.id)))), '[]'::jsonb)
              from public.portal_waitlist w where w.resident_id = r.id and (w.status = 'waiting' or w.status = 'offered' and w.expires_at > now())));
end $$;

create or replace function public.portal_rsvp(p_session uuid, p_adults int, p_kids int) returns text
language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); s public.portal_sessions%rowtype; old public.portal_rsvps%rowtype;
  a int := coalesce(p_adults,0); k int := coalesce(p_kids,0); room int;
begin
  if me is null then raise exception 'Please sign in again to RSVP.'; end if;
  select * into s from public.portal_sessions where id = p_session for update;   -- one RSVP at a time per date, so a class cannot be overfilled
  if not found or not exists (select 1 from public.portal_events e where e.id = s.event_id and e.published) then raise exception 'This event is not available.'; end if;
  if s.cancelled then raise exception 'This date has been cancelled.'; end if;
  if not s.rsvp_open or s.starts_at <= now() then raise exception 'RSVP is closed for this date.'; end if;
  if a < 0 or k < 0 or a + k < 1 then raise exception 'Please choose how many people are coming.'; end if;
  if s.adults_only and k > 0 then raise exception 'This date is for adults only.'; end if;
  if a < 1 then raise exception 'At least one adult needs to come along.'; end if;
  if a + k > s.max_party then raise exception 'You can RSVP for up to % people from your household.', s.max_party; end if;
  perform public.portal_waitlist_fill(p_session);   -- neighbors already in line go first
  update public.portal_waitlist set status = 'confirmed' where session_id = p_session and resident_id = me and status in ('waiting','offered');   -- undone if there's no room
  select * into old from public.portal_rsvps where session_id = p_session and resident_id = me;
  if s.capacity is not null then
    room := s.capacity - public.portal_going(p_session) + case when old.status = 'going' then old.adults + old.kids else 0 end;
    if a + k > room then
      if old.status = 'going' then raise exception 'There is only room for % people from your household.', greatest(room,0); end if;
      if room <= 0 then raise exception 'This date is full.'; end if;
      raise exception 'Only % left. Please choose fewer people.', case when room = 1 then '1 spot is' else room || ' spots are' end;
    end if;
  end if;
  insert into public.portal_rsvps (session_id, resident_id, adults, kids) values (p_session, me, a, k)
    on conflict (session_id, resident_id) do update set adults = excluded.adults, kids = excluded.kids, status = 'going', updated_at = now();
  update public.portal_residents set mail_due = now() + interval '3 minutes' where id = me;
  perform public.portal_waitlist_fill(p_session);   -- fewer people than before: the rest goes to the waitlist
  return 'ok';
end $$;

create or replace function public.portal_cancel(p_session uuid) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident();
begin
  if me is null then raise exception 'Please sign in again.'; end if;
  perform 1 from public.portal_sessions where id = p_session for update;
  update public.portal_rsvps set status = 'cancelled', updated_at = now() where session_id = p_session and resident_id = me and status = 'going';
  if found then
    update public.portal_residents set mail_due = now() + interval '3 minutes' where id = me;
    perform public.portal_waitlist_fill(p_session);
  end if;
  return 'ok';
end $$;

create function public.portal_waitlist_join(p_session uuid, p_adults int, p_kids int) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident(); s public.portal_sessions; a int := coalesce(p_adults,0); k int := coalesce(p_kids,0);
begin
  if me is null then raise exception 'Please sign in again.'; end if;
  select * into s from public.portal_sessions where id = p_session for update;
  if not found or not exists (select 1 from public.portal_events e where e.id = s.event_id and e.published) then raise exception 'This event is not available.'; end if;
  if s.cancelled then raise exception 'This date has been cancelled.'; end if;
  if not s.rsvp_open or s.starts_at <= now() then raise exception 'RSVP is closed for this date.'; end if;
  if a < 1 or k < 0 then raise exception 'At least one adult needs to come along.'; end if;
  if s.adults_only and k > 0 then raise exception 'This date is for adults only.'; end if;
  if a + k > least(s.max_party, s.capacity) then raise exception 'You can sign up for up to % people from your household.', least(s.max_party, s.capacity); end if;
  if exists (select 1 from public.portal_rsvps where session_id = p_session and resident_id = me and status = 'going') then raise exception 'You already have an RSVP for this date.'; end if;
  perform public.portal_waitlist_fill(p_session);
  if exists (select 1 from public.portal_waitlist where session_id = p_session and resident_id = me and status = 'offered') then raise exception 'We’re already holding a spot for you.'; end if;
  if s.capacity is null or a + k <= s.capacity - public.portal_going(p_session) then raise exception 'There is room now. You can RSVP right away.'; end if;
  insert into public.portal_waitlist (session_id, resident_id, adults, kids) values (p_session, me, a, k)
    on conflict (session_id, resident_id) where status in ('waiting','offered') do update set adults = excluded.adults, kids = excluded.kids;   -- keeps their place in line
  update public.portal_residents set mail_due = now() + interval '3 minutes' where id = me;
  return 'ok';
end $$;
create function public.portal_waitlist_leave(p_session uuid) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := public.portal_current_resident();
begin
  if me is null then raise exception 'Please sign in again.'; end if;
  perform 1 from public.portal_sessions where id = p_session for update;
  update public.portal_waitlist set status = 'left' where session_id = p_session and resident_id = me and status = 'waiting';
  return 'ok';
end $$;

-- The private link in the email works without signing in. It shows the date and party size only, never a name.
create function public.portal_offer(p_token uuid) returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('session_id', s.id, 'title', e.title, 'label', s.label, 'starts_at', s.starts_at, 'ends_at', s.ends_at, 'location', e.location, 'adults', w.adults, 'kids', w.kids, 'confirm_by', w.expires_at,
    'state', case when s.cancelled then 'cancelled' when w.status = 'offered' and least(w.expires_at, s.starts_at) <= now() then 'expired'
      when w.status = 'confirmed' and not exists (select 1 from public.portal_rsvps v where v.session_id = w.session_id and v.resident_id = w.resident_id and v.status = 'going') then 'declined' else w.status end)
  from public.portal_waitlist w join public.portal_sessions s on s.id = w.session_id join public.portal_events e on e.id = s.event_id where w.token = p_token and w.status <> 'waiting'
$$;
create function public.portal_offer_answer(p_token uuid, p_yes boolean) returns text language plpgsql security definer set search_path to '' as $$
declare w public.portal_waitlist; s public.portal_sessions;
begin
  select * into w from public.portal_waitlist where token = p_token;
  if not found or p_yes is null then raise exception 'This link is not valid.'; end if;
  select * into s from public.portal_sessions where id = w.session_id for update;
  select * into w from public.portal_waitlist where token = p_token;   -- again, now that nobody else can change it
  if w.status <> 'offered' then return w.status; end if;               -- pressed twice, or answered on another device
  if s.cancelled then return 'cancelled'; end if;
  if least(w.expires_at, s.starts_at) <= now() or exists (select 1 from public.portal_residents where id = w.resident_id and blocked) then return 'expired'; end if;
  update public.portal_waitlist set status = case when p_yes then 'confirmed' else 'declined' end where id = w.id;
  perform public.portal_mail_cancel('offer:' || w.id);
  if p_yes then
    insert into public.portal_rsvps (session_id, resident_id, adults, kids) values (w.session_id, w.resident_id, w.adults, w.kids)
      on conflict (session_id, resident_id) do update set adults = excluded.adults, kids = excluded.kids, status = 'going', updated_at = now();
    update public.portal_residents set mail_due = now() + interval '1 minute' where id = w.resident_id;
    return 'confirmed';
  end if;
  perform public.portal_waitlist_fill(w.session_id);
  return 'declined';
end $$;

-- ---------- organizers ----------
create function public.portal_admin_waitlist(p_session uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  return (select coalesce(jsonb_agg(jsonb_build_object('name', r.full_name, 'email', r.email, 'address', r.address, 'adults', w.adults, 'kids', w.kids, 'status', w.status, 'confirm_by', w.expires_at)
    order by w.status = 'waiting', w.joined_at, w.id), '[]'::jsonb)
    from public.portal_waitlist w join public.portal_residents r on r.id = w.resident_id where w.session_id = p_session and w.status in ('waiting','offered'));
end $$;
create or replace function public.portal_admin_save_session(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $$
declare v uuid := nullif(p->>'id','')::uuid; st timestamptz; en timestamptz;
begin
  perform public.portal_require_organizer();
  st := (nullif(p->>'start','')::timestamp) at time zone 'America/New_York';
  en := (nullif(p->>'end','')::timestamp) at time zone 'America/New_York';
  if st is null then raise exception 'Pick a start date and time.'; end if;
  if en is not null and en <= st then raise exception 'The end time must be after the start time.'; end if;
  if v is null then
    insert into public.portal_sessions (event_id, starts_at) values ((p->>'event_id')::uuid, st) returning id into v;
  end if;
  update public.portal_sessions set starts_at = st, ends_at = en, label = coalesce(p->>'label',''), adults_only = coalesce((p->>'adults_only')::boolean,false),
    capacity = nullif(p->>'capacity','')::int, max_party = coalesce(nullif(p->>'max_party','')::int, 10), rsvp_open = coalesce((p->>'rsvp_open')::boolean,false),
    cancelled = coalesce((p->>'cancelled')::boolean,false)
  where id = v;
  perform public.portal_waitlist_fill(v);   -- more spots: offer them right away
  return v;
end $$;

-- ---------- who may call what ----------
revoke all on function public.portal_people(int, int), public.portal_clock_text(timestamptz), public.portal_day_text(timestamptz), public.portal_when(public.portal_sessions), public.portal_name(public.portal_events, public.portal_sessions),
  public.portal_hello(public.portal_residents), public.portal_waitlist_fill(uuid), public.portal_rsvp_mail(uuid), public.portal_waitlist_tick(), public.portal_waitlist_join(uuid, int, int), public.portal_waitlist_leave(uuid),
  public.portal_offer(uuid), public.portal_offer_answer(uuid, boolean), public.portal_admin_waitlist(uuid) from public, anon, authenticated;
grant execute on function public.portal_waitlist_join(uuid, int, int), public.portal_waitlist_leave(uuid), public.portal_admin_waitlist(uuid) to authenticated;
grant execute on function public.portal_offer(uuid), public.portal_offer_answer(uuid, boolean) to anon, authenticated;

select cron.schedule('waitlist-and-confirmations', '* * * * *', 'select public.portal_waitlist_tick()');
