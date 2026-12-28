-- Emails the people signed up (and on the waitlist) when an organizer moves, cancels or brings back a date, or changes the place. Additive only.
-- It goes out about 10 minutes after the last save and compares with what people were told, so a mistake fixed in time sends nothing.
alter table public.portal_sessions
  add column told_facts jsonb,           -- what people believe while a change is waiting to be sent; empty = nothing to tell
  add column changed_at timestamptz,     -- people who signed up after this already saw the new details
  add column change_due timestamptz;

create function public.portal_facts(s public.portal_sessions) returns jsonb language sql stable set search_path to '' as $$
  select jsonb_build_object('starts_at', s.starts_at, 'ends_at', s.ends_at, 'cancelled', s.cancelled, 'location', (select e.location from public.portal_events e where e.id = s.event_id))
$$;
-- Called after a save with the details from before it.
create function public.portal_note_change(p_session uuid, p_before jsonb, p_email boolean) returns void language plpgsql security definer set search_path to '' as $$
declare s public.portal_sessions;
begin
  select * into s from public.portal_sessions where id = p_session for update;
  if public.portal_facts(s) = p_before then return; end if;
  if not coalesce(p_email, true) then
    update public.portal_sessions set told_facts = null, changed_at = null, change_due = null where id = s.id;
  else
    update public.portal_sessions set told_facts = coalesce(told_facts, p_before), changed_at = coalesce(changed_at, clock_timestamp()), change_due = now() + interval '10 minutes' where id = s.id;
  end if;
  -- A held spot must not run out early because the date moved.
  if s.starts_at is distinct from (p_before->>'starts_at')::timestamptz then
    update public.portal_waitlist set expires_at = least(s.starts_at, greatest(expires_at, now() + interval '48 hours')) where session_id = s.id and status = 'offered';
  end if;
end $$;

create function public.portal_change_mail(p_session uuid) returns void language plpgsql security definer set search_path to '' as $$
declare s public.portal_sessions; e public.portal_events; o public.portal_sessions; old jsonb; at0 timestamptz; w record; subj text; lead text; facts jsonb; b jsonb; stamp text := extract(epoch from clock_timestamp())::text;
  back boolean; time_moved boolean; place_moved boolean;
begin
  select * into s from public.portal_sessions where id = p_session for update;
  old := s.told_facts; at0 := s.changed_at;
  update public.portal_sessions set told_facts = null, changed_at = null, change_due = null where id = s.id;
  if old is null or old = public.portal_facts(s) then return; end if;                                  -- put back the way it was
  if (old->>'cancelled')::boolean and s.cancelled then return; end if;                                   -- still cancelled, nothing new
  o := s; o.starts_at := (old->>'starts_at')::timestamptz; o.ends_at := (old->>'ends_at')::timestamptz;
  if greatest(o.starts_at, s.starts_at) <= now() or s.cancelled and o.starts_at <= now() then return; end if;   -- it's over
  select * into e from public.portal_events where id = s.event_id;
  if not e.published then return; end if;
  back := (old->>'cancelled')::boolean;
  time_moved := o.starts_at <> s.starts_at or o.ends_at is distinct from s.ends_at;
  place_moved := old->>'location' <> e.location;
  subj := case when s.cancelled then 'Cancelled: ' when back then 'Back on: ' else 'Changed: ' end || e.title || ', ' || public.portal_day_text(case when s.cancelled then o.starts_at else s.starts_at end);
  lead := case when s.cancelled then 'We’re sorry, this date has been cancelled.' when back then 'Good news! This date is happening after all.'
    when time_moved and place_moved then 'The time and place have changed. Please note the new details.' when time_moved then 'The date or time has changed. Please note the new details.' else 'The place has changed. Please note the new details.' end;
  facts := jsonb_build_array(jsonb_build_array('Event', public.portal_name(e, s)));
  if s.cancelled then facts := facts || jsonb_build_array(jsonb_build_array('Was planned for', public.portal_when(o)));
  else
    facts := facts || jsonb_build_array(jsonb_build_array(case when time_moved then 'New time' else 'When' end, public.portal_when(s)), jsonb_build_array(case when place_moved then 'New place' else 'Where' end, e.location));
    if time_moved then facts := facts || jsonb_build_array(jsonb_build_array('Before', public.portal_when(o))); end if;
  end if;
  perform public.portal_mail_cancel('date:' || s.id || ':');   -- an older notice that hasn't left yet is out of date now
  for w in select r as res, true as going from public.portal_rsvps v join public.portal_residents r on r.id = v.resident_id where v.session_id = s.id and v.status = 'going' and v.updated_at <= at0 and not r.blocked
      union all select r, false from public.portal_waitlist l join public.portal_residents r on r.id = l.resident_id where l.session_id = s.id and l.status in ('waiting','offered') and l.joined_at <= at0 and not r.blocked loop
    b := jsonb_build_array(public.portal_hello(w.res), jsonb_build_object('p', lead), jsonb_build_object('facts', facts), jsonb_build_object('p', case
      when s.cancelled then 'You don’t need to do anything. We hope to see you at another event.'
      when w.going then 'You’re still signed up. If you can’t make it, please cancel your RSVP so a neighbor can have the spot.'
      else 'You’re still on the waitlist. You can leave it under My RSVPs if this doesn’t work for you.' end),
      jsonb_build_object('buttons', jsonb_build_array(case when s.cancelled then jsonb_build_array('See other events', public.portal_site()) else jsonb_build_array('See or change my RSVPs', public.portal_site() || '#my-rsvps') end)),
      jsonb_build_object('why', 'You’re getting this email because you signed up for this date on the Cabin Branch events page.'));
    perform public.portal_mail_queue('date:' || s.id || ':' || stamp || ':' || (w.res).id, (w.res).email, subj, b, now(), greatest(o.starts_at, s.starts_at), 1);
  end loop;
end $$;

create or replace function public.portal_waitlist_tick() returns void language plpgsql security definer set search_path to '' as $$
declare x uuid;
begin
  for x in select id from public.portal_sessions where change_due <= now() loop
    begin perform public.portal_change_mail(x); exception when others then raise warning 'date change %: %', x, sqlerrm; end;
  end loop;
  for x in select distinct w.session_id from public.portal_waitlist w where w.status in ('waiting','offered') loop
    begin perform public.portal_waitlist_fill(x); exception when others then raise warning 'waitlist %: %', x, sqlerrm; end;
  end loop;
  for x in select id from public.portal_residents where mail_due <= now() order by mail_due limit 100 for update skip locked loop
    begin perform public.portal_rsvp_mail(x); exception when others then raise warning 'rsvp email %: %', x, sqlerrm; end;
  end loop;
end $$;

create or replace function public.portal_admin_save_event(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $$
declare v uuid := nullif(p->>'id','')::uuid; t text := btrim(coalesce(p->>'title','')); was jsonb; k record;
begin
  perform public.portal_require_organizer();
  if t = '' then raise exception 'The event needs a name.'; end if;
  if nullif(p->>'sort_date','') is null then raise exception 'Pick a date, even a rough one. It decides where the event sits in the list.'; end if;
  if v is null then
    insert into public.portal_events (slug, title, sort_date)
      values (btrim(regexp_replace(lower(t), '[^a-z0-9]+', '-', 'g'), '-') || '-' || substr(gen_random_uuid()::text, 1, 6), t, (p->>'sort_date')::date) returning id into v;
  end if;
  select jsonb_object_agg(s.id, public.portal_facts(s)) into was from public.portal_sessions s where s.event_id = v and s.starts_at > now();
  update public.portal_events set title = t, summary = coalesce(p->>'summary',''), when_text = coalesce(p->>'when_text',''), location = coalesce(p->>'location',''),
    sort_date = (p->>'sort_date')::date, tentative = coalesce((p->>'tentative')::boolean, true), published = coalesce((p->>'published')::boolean, false),
    groups = case when jsonb_typeof(p->'groups') = 'array' then array(select jsonb_array_elements_text(p->'groups')) else groups end
  where id = v;
  for k in select key::uuid as id, value from jsonb_each(coalesce(was, '{}')) order by key loop perform public.portal_note_change(k.id, k.value, (p->>'email')::boolean); end loop;
  return v;
end $$;
create or replace function public.portal_admin_save_session(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $$
declare v uuid := nullif(p->>'id','')::uuid; st timestamptz; en timestamptz; was jsonb;
begin
  perform public.portal_require_organizer();
  st := (nullif(p->>'start','')::timestamp) at time zone 'America/New_York';
  en := (nullif(p->>'end','')::timestamp) at time zone 'America/New_York';
  if st is null then raise exception 'Pick a start date and time.'; end if;
  if en is not null and en <= st then raise exception 'The end time must be after the start time.'; end if;
  if v is null then
    insert into public.portal_sessions (event_id, starts_at) values ((p->>'event_id')::uuid, st) returning id into v;
  else
    select public.portal_facts(s) into was from public.portal_sessions s where s.id = v for update;
  end if;
  update public.portal_sessions set starts_at = st, ends_at = en, label = coalesce(p->>'label',''), adults_only = coalesce((p->>'adults_only')::boolean,false),
    capacity = nullif(p->>'capacity','')::int, max_party = coalesce(nullif(p->>'max_party','')::int, 10), rsvp_open = coalesce((p->>'rsvp_open')::boolean,false),
    cancelled = coalesce((p->>'cancelled')::boolean,false)
  where id = v;
  if was is not null then perform public.portal_note_change(v, was, (p->>'email')::boolean); end if;
  perform public.portal_waitlist_fill(v);   -- more spots: offer them right away
  return v;
end $$;

-- The page gets these columns with the date otherwise; residents don't need them.
create or replace function public.portal_list() returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(to_jsonb(e) - 'source_event' - 'created_at' || jsonb_build_object('sessions', (
    select coalesce(jsonb_agg(to_jsonb(s) - 'event_id' - 'told_facts' - 'changed_at' - 'change_due' || jsonb_build_object(
      'spots_left', case when s.capacity is null then null else greatest(s.capacity - public.portal_going(s.id), 0) end,
      'waiting', (select count(*) from public.portal_waitlist w where w.session_id = s.id and w.status = 'waiting')) order by s.starts_at), '[]'::jsonb)
    from public.portal_sessions s where s.event_id = e.id)) order by e.sort_date, e.title), '[]'::jsonb)
  from public.portal_events e where e.published or public.is_admin()
$$;
revoke all on function public.portal_facts(public.portal_sessions), public.portal_note_change(uuid, jsonb, boolean), public.portal_change_mail(uuid) from public, anon, authenticated;
