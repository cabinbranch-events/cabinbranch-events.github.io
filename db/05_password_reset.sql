-- Residents reset a forgotten password with their email and home address. Additive only.
-- Weak proof on purpose (neighbors may know both), so: few tries, one answer for every kind of miss, and never for committee logins.
-- Once the committee has an email address, replace this with an emailed reset link.
create table public.portal_reset_tries (
  id bigint generated always as identity primary key,
  email text not null,
  worked boolean not null default false,
  tried_at timestamptz not null default now()
);
create index portal_reset_tries_recent on public.portal_reset_tries(tried_at, email);
alter table public.portal_reset_tries enable row level security;
revoke all on public.portal_reset_tries from anon, authenticated;

-- Returns 'ok', 'no' or 'wait'. It must not raise after a miss: that would undo the counting.
create function public.portal_reset_password(p_email text, p_address text, p_password text) returns text language plpgsql security definer set search_path to '' as $$
declare em text := lower(btrim(coalesce(p_email,''))); ad text := public.norm_address(coalesce(p_address,'')); uid uuid; hash text;
begin
  if length(coalesce(p_password,'')) < 8 then raise exception 'Password must be at least 8 characters.'; end if;
  if length(em) > 200 or length(coalesce(p_address,'')) > 200 or length(p_password) > 200 then return 'no'; end if;
  perform pg_advisory_xact_lock(hashtext('portal_reset:' || em));   -- so many tries at once cannot slip past the limit
  if (select count(*) from public.portal_reset_tries where email = em and tried_at > now() - interval '1 hour') >= 5
    or (select count(*) from public.portal_reset_tries where tried_at > now() - interval '1 hour') >= 300 then return 'wait'; end if;
  hash := extensions.crypt(p_password, extensions.gen_salt('bf'));   -- done for every try, so the answer takes equally long
  select u.id into uid from public.portal_residents r join auth.users u on u.id = r.user_id
    where r.email = em and ad ~ '\d' and public.norm_address(r.address) = ad and lower(u.email) = em
      and not exists (select 1 from public.members m where m.user_id = u.id or lower(m.email) = em);
  insert into public.portal_reset_tries (email, worked) values (em, uid is not null);
  if uid is null then return 'no'; end if;
  update auth.users set encrypted_password = hash, updated_at = now() where id = uid;
  delete from auth.sessions where user_id = uid;   -- signs the account out everywhere else
  return 'ok';
end $$;
revoke all on function public.portal_reset_password(text,text,text) from public, anon, authenticated;
grant execute on function public.portal_reset_password(text,text,text) to anon, authenticated;
