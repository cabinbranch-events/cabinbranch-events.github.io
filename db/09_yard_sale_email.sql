-- Sends the "registration is open" email by itself, through the Edge Function in functions/portal-sale-email. Additive only.
-- It is due while the full page is on, sign-ups are open and the deadline hasn't passed. Each person gets it once.
alter table public.portal_sale_notify add column claimed_at timestamptz, add column failures int not null default 0;   -- failures: Gmail said this address can't receive mail

create function public.portal_sale_mail_due() returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.portal_sale_notify n join public.portal_sales s on s.id = n.sale_id
    where s.is_current and s.visible and s.signup_open and public.portal_sale_clock()::date <= s.deadline
      and n.sent_at is null and n.failures < 3 and (n.claimed_at is null or n.claimed_at < now() - interval '1 hour'))
  and (select count(*) from public.portal_sale_notify where sent_at > now() - interval '24 hours') < 400   -- Gmail allows 500 a day; the rest goes out the next day
$$;
create function public.portal_sale_mail_facts(s public.portal_sales) returns jsonb language sql stable set search_path to '' as $$
  select jsonb_build_object('day', public.portal_sale_day(s), 'rain_date', s.rain_date, 'moved', s.moved, 'opens', s.opens, 'closes', s.closes, 'deadline', s.deadline)
$$;
-- Takes the next few people, so two runs at once never write to the same person.
create function public.portal_sale_mail_claim(p_max int) returns jsonb language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales; l jsonb;
begin
  if not public.portal_sale_mail_due() then return jsonb_build_object('emails', '[]'::jsonb); end if;
  select * into s from public.portal_sales where is_current;
  with take as (select sale_id, email from public.portal_sale_notify where sale_id = s.id and sent_at is null and failures < 3 and (claimed_at is null or claimed_at < now() - interval '1 hour')
      order by created_at limit least(greatest(p_max, 0), 50) for update skip locked),
    mark as (update public.portal_sale_notify n set claimed_at = now() from take t where n.sale_id = t.sale_id and n.email = t.email returning n.email)
  select coalesce(jsonb_agg(email), '[]'::jsonb) into l from mark;
  return jsonb_build_object('sale', public.portal_sale_mail_facts(s), 'emails', l);
end $$;
create function public.portal_sale_mail_done(p_email text, p_ok boolean, p_theirs boolean) returns void language sql security definer set search_path to '' as $$
  update public.portal_sale_notify n set sent_at = case when p_ok then now() end, failures = n.failures + case when p_theirs then 1 else 0 end
    from public.portal_sales s where s.id = n.sale_id and s.is_current and n.email = p_email and n.sent_at is null
$$;
create function public.portal_admin_sale_mail_test() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare s public.portal_sales;
begin
  perform public.portal_require_organizer();
  s := public.portal_sale_row();
  return jsonb_build_object('sale', public.portal_sale_mail_facts(s), 'email', (select email from auth.users where id = auth.uid()));
end $$;
revoke all on function public.portal_sale_mail_due(), public.portal_sale_mail_facts(public.portal_sales), public.portal_sale_mail_claim(int), public.portal_sale_mail_done(text, boolean, boolean), public.portal_admin_sale_mail_test() from public, anon, authenticated;
grant execute on function public.portal_sale_mail_claim(int), public.portal_sale_mail_done(text, boolean, boolean) to service_role;
grant execute on function public.portal_admin_sale_mail_test() to authenticated;

-- Every 5 minutes, but the function is only called while somebody is waiting. When the site moves to another Supabase project, change the address here.
create extension if not exists pg_net;
create extension if not exists pg_cron;
select cron.schedule('yard-sale-registration-email', '*/5 * * * *', $job$
  select net.http_post(url := 'https://okrdyopykvopkhuzvywa.supabase.co/functions/v1/portal-sale-email', body := '{}'::jsonb, timeout_milliseconds := 120000) where public.portal_sale_mail_due()
$job$);
