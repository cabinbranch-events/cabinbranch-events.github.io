-- Checking home addresses against the official Cabin Branch list in portal_addresses. The list itself is private and is loaded straight into the database, never kept here.
-- Accepts the ways people type an address: "13605 Harrier Way", "13605 harrier wy, Clarksburg MD 20871", "13605 Harrier Way Clarksburg". Fill the list with portal_home_norm(address) as norm.
create function public.portal_home_norm(t text) returns text language sql immutable set search_path to '' as $$
  select public.norm_address(regexp_replace(regexp_replace(regexp_replace(public.norm_text(split_part(t, ',', 1)), '\s+(md|maryland)?\s*2087\d$|\s+(md|maryland)$', ''),
    '^(\d+\s+\S+.*?)\s+clarksburg(\s+(md|maryland).*)?$', '\1'), '\m(prkwy|pky|pkway)\M', 'pkwy'))
$$;
revoke all on function public.portal_home_norm(text) from public, anon, authenticated;
create or replace function public.portal_register(p_email text, p_name text, p_address text, p_password text) returns text
language plpgsql security definer set search_path to '' as $$
declare em text := lower(btrim(coalesce(p_email,''))); nm text := btrim(coalesce(p_name,'')); ad text := btrim(coalesce(p_address,''));
  res public.portal_residents%rowtype; new_id uuid := gen_random_uuid();
begin
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(em) > 200 then raise exception 'Please enter a valid email address.'; end if;
  if length(nm) < 3 or length(nm) > 100 then raise exception 'Please enter your full name.'; end if;
  if ad !~ '^\d+\s+\S*[A-Za-z]' or length(ad) > 200 then raise exception 'Please enter your street address, starting with the house number.'; end if;
  if length(coalesce(p_password,'')) < 8 then raise exception 'Password must be at least 8 characters.'; end if;
  if exists (select 1 from public.portal_addresses) and not exists (select 1 from public.portal_addresses where norm = public.portal_home_norm(ad)) then
    raise exception 'ADDRESS_NOT_FOUND';
  end if;
  if exists (select 1 from auth.users where lower(email) = em) then raise exception 'EMAIL_IN_USE'; end if;
  if (select count(*) from public.portal_residents where created_at > now() - interval '1 hour') >= 400 then
    raise exception 'A lot of people are signing up right now. Please try again in an hour.';
  end if;
  select * into res from public.portal_residents where email = em;
  -- Same email registered before but its login is gone: only the same household may take the record back.
  if found and public.norm_address(res.address) <> public.norm_address(ad) then raise exception 'EMAIL_IN_USE'; end if;

  perform set_config('cbc.claiming', 'on', true);   -- the committee site blocks every other way of creating a login
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change, email_change_token_current, reauthentication_token)
  values ('00000000-0000-0000-0000-000000000000', new_id, 'authenticated', 'authenticated', em,
    extensions.crypt(p_password, extensions.gen_salt('bf')), now(),
    '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now(), '', '', '', '', '', '');
  insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (gen_random_uuid(), new_id, new_id::text,
    jsonb_build_object('sub', new_id::text, 'email', em, 'email_verified', true), 'email', now(), now(), now());
  perform set_config('cbc.claiming', 'off', true);

  if res.id is not null then
    update public.portal_residents set user_id = new_id, full_name = nm where id = res.id;
  else
    insert into public.portal_residents (user_id, email, full_name, address) values (new_id, em, nm, ad);
  end if;
  return 'ok';
end $$;
create or replace function public.portal_admin_residents() returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  perform public.portal_require_organizer();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.full_name, 'email', r.email, 'address', r.address, 'blocked', r.blocked,
      'committee', exists (select 1 from public.members m where m.user_id = r.user_id and m.active),
      'address_ok', case when not exists (select 1 from public.portal_addresses) then null
                    else exists (select 1 from public.portal_addresses a where a.norm = public.portal_home_norm(r.address)) end) order by r.created_at desc), '[]'::jsonb)
    from public.portal_residents r);
end $$;
create or replace function public.portal_sale_check_address(ad text) returns void language plpgsql stable security definer set search_path to '' as $$
begin
  if exists (select 1 from public.portal_addresses) and not exists (select 1 from public.portal_addresses where norm = public.portal_home_norm(ad)) then raise exception 'ADDRESS_NOT_FOUND'; end if;
end $$;
