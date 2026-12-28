-- One outbox for every email the site sends. SQL queues an email with portal_mail_queue(); functions/portal-mail sends it from the committee's Gmail.
create table public.portal_mail (
  key text primary key,                          -- says what the email is, e.g. 'rsvp:<id>:confirm'; the same key is never sent twice
  to_email text not null check (length(to_email) <= 200),
  subject text not null check (length(subject) between 1 and 200),
  body jsonb not null,                           -- blocks of plain text, see portal_mail_queue; erased once sent
  priority int not null default 3 check (priority between 1 and 9),
  send_at timestamptz not null default now(),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  sent_at timestamptz,
  cancelled_at timestamptz,
  failures int not null default 0                -- times Gmail said this address can't receive mail; given up after 3
);
create index portal_mail_waiting on public.portal_mail(priority, send_at) where sent_at is null and cancelled_at is null;
create index portal_mail_sent on public.portal_mail(sent_at);
alter table public.portal_mail enable row level security;
revoke all on public.portal_mail from anon, authenticated;

-- Where the site lives, for links in emails. Change it here when the site moves.
create function public.portal_site() returns text language sql immutable set search_path to '' as $$ select 'https://cabinbranch-events.github.io/' $$;

-- For other database functions only. False = this key was queued before, so nothing was added.
-- p_body: array of {"p":"text"}, {"h":"heading"}, {"list":["a","b"]}, {"facts":[["When","Monday"]]}, {"buttons":[["Label","https://..."]]}, {"why":"small line at the bottom"}
-- p_priority: 1 = can't wait (waitlist offers), 3 = confirmations, 8 or 9 = bulk
create function public.portal_mail_queue(p_key text, p_to text, p_subject text, p_body jsonb, p_send_at timestamptz default now(), p_expires timestamptz default null, p_priority int default 3) returns boolean
language plpgsql security definer set search_path to '' as $$
begin
  if jsonb_typeof(p_body) is distinct from 'array' then raise exception 'An email body must be an array of blocks.'; end if;
  insert into public.portal_mail (key, to_email, subject, body, send_at, expires_at, priority)
    values (p_key, lower(btrim(p_to)), left(regexp_replace(p_subject, '\s+', ' ', 'g'), 200), p_body, coalesce(p_send_at, now()), p_expires, coalesce(p_priority, 3)) on conflict (key) do nothing;
  return found;
end $$;
create function public.portal_mail_cancel(p_key_prefix text) returns int language plpgsql security definer set search_path to '' as $$
declare n int;
begin
  if coalesce(p_key_prefix, '') = '' then return 0; end if;
  update public.portal_mail set cancelled_at = now(), body = '[]' where starts_with(key, p_key_prefix) and sent_at is null and cancelled_at is null;
  get diagnostics n = row_count; return n;
end $$;
create function public.portal_mail_status(p_key text) returns text language sql stable security definer set search_path to '' as $$
  select case when sent_at is not null then 'sent' when cancelled_at is not null then 'cancelled' when failures >= 3 or expires_at <= now() then 'failed' else 'waiting' end from public.portal_mail where key = p_key
$$;

-- What can go out now. Gmail allows 500 a day: everything together stops at 450, and bulk at 300, so urgent emails always have room.
create function public.portal_mail_ready() returns setof public.portal_mail language sql stable security definer set search_path to '' as $$
  with used as (select count(*) n from public.portal_mail where sent_at > now() - interval '24 hours')
  select m.* from public.portal_mail m, used where m.sent_at is null and m.cancelled_at is null and m.failures < 3 and m.send_at <= now() and (m.expires_at is null or m.expires_at > now())
    and (m.claimed_at is null or m.claimed_at < now() - interval '10 minutes') and used.n < case when m.priority >= 8 then 300 else 450 end
$$;
-- Takes the next few, so two runs at once never send the same email.
create function public.portal_mail_claim(p_max int) returns jsonb language sql security definer set search_path to '' as $$
  with take as (select m.key from public.portal_mail m where m.key in (select r.key from public.portal_mail_ready() r order by r.priority, r.send_at limit least(greatest(p_max, 0), 50)) for update skip locked),
    mark as (update public.portal_mail m set claimed_at = now() from take t where m.key = t.key and m.sent_at is null and (m.claimed_at is null or m.claimed_at < now() - interval '10 minutes') returning m.key, m.to_email, m.subject, m.body, m.priority)
  select coalesce(jsonb_agg(jsonb_build_object('key', key, 'to', to_email, 'subject', subject, 'body', body) order by priority), '[]'::jsonb) from mark
$$;
create function public.portal_mail_done(p_key text, p_ok boolean, p_theirs boolean) returns void language sql security definer set search_path to '' as $$
  update public.portal_mail set sent_at = case when p_ok then now() end, body = case when p_ok then '[]'::jsonb else body end, failures = failures + case when p_theirs then 1 else 0 end where key = p_key and sent_at is null
$$;
-- Every minute, but the sender is only called while something is waiting. When the site moves to another Supabase project, change the address here.
create function public.portal_mail_tick() returns void language sql security definer set search_path to '' as $$
  select net.http_post(url := 'https://okrdyopykvopkhuzvywa.supabase.co/functions/v1/portal-mail', body := '{}'::jsonb, timeout_milliseconds := 120000) where exists (select 1 from public.portal_mail_ready())
$$;
do $$ declare f regprocedure; begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'public' and (p.proname like 'portal\_mail\_%' or p.proname = 'portal_site') loop execute format('revoke all on function %s from public, anon, authenticated', f); end loop;
end $$;
grant execute on function public.portal_mail_claim(int), public.portal_mail_done(text, boolean, boolean) to service_role;
select cron.schedule('portal-mail', '* * * * *', 'select public.portal_mail_tick()');
select cron.schedule('portal-tidy-cron-log', '17 4 * * *', $job$delete from cron.job_run_details where end_time < now() - interval '7 days'$job$);
