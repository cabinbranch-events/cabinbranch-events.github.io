-- Visitor count: totals per day only. No names, addresses, device details or visitor ids are stored, and organizers' own visits are left out.
create table public.portal_visits (
  day date not null,
  page text not null,                    -- 'visitors' counts each device once a day; the rest count openings of a page or event
  phone boolean not null,
  n int not null default 0,
  primary key (day, page, phone)
);
alter table public.portal_visits enable row level security;
revoke all on public.portal_visits from anon, authenticated;

create function public.portal_visit(p_page text, p_phone boolean, p_first boolean) returns void language plpgsql security definer set search_path to '' as $$
declare d date := (now() at time zone 'America/New_York')::date;
begin
  if public.is_admin() or p_phone is null then return; end if;
  if p_page is null or not (p_page in ('events','sale','gallery','mine','surveys')
      or exists (select 1 from public.portal_events e where e.published and 'event:' || e.slug = p_page)) then return; end if;
  insert into public.portal_visits as v (day, page, phone, n)
    select d, x, p_phone, 1 from unnest(case when p_first then array[p_page, 'visitors'] else array[p_page] end) x order by x
    on conflict (day, page, phone) do update set n = v.n + 1;
end $$;
create function public.portal_admin_visits() returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  return (select coalesce(jsonb_agg(jsonb_build_object('day', v.day, 'page', v.page, 'phone', v.phone, 'n', v.n,
      'title', (select e.title from public.portal_events e where 'event:' || e.slug = v.page)) order by v.day desc, v.page), '[]'::jsonb)
    from public.portal_visits v where v.day > (now() at time zone 'America/New_York')::date - 60);
end $$;
revoke all on function public.portal_visit(text, boolean, boolean), public.portal_admin_visits() from public, anon, authenticated;
grant execute on function public.portal_visit(text, boolean, boolean) to anon, authenticated;
grant execute on function public.portal_admin_visits() to authenticated;
