-- The yard sale's automatic emails, queued in the outbox (10_mail.sql). Replaces the separate sender from 09.
-- By themselves: confirmations for sellers and pickups, "registration is open", reminders 7 and 2 days before, sale morning, end of the sale, and the rain notice when the sale is moved.
-- Reminders only go out while the full page is on. Everything follows the dates and hours in the Organizer's settings.

create function public.portal_sale_say(d date) returns text language sql immutable set search_path to '' as $$ select to_char(d, 'FMDay, FMMonth FMDD') $$;
create function public.portal_sale_say(t time) returns text language sql immutable set search_path to '' as $$ select to_char(t, case when extract(minute from t) = 0 then 'FMHH12 AM' else 'FMHH12:MI AM' end) $$;

-- The words. d holds what differs per person: first, address, hours, items, rain_ok, pickup ('ask', 'full' or 'have').
create function public.portal_sale_mail(s public.portal_sales, kind text, d jsonb) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare site text := public.portal_site(); page text := site || '#yard-sale'; day date := public.portal_sale_day(s); weekday text := to_char(day, 'FMDay'); rainday text := to_char(s.rain_date, 'FMDay');
  sale text := 'Cabin Branch ' || case when extract(month from s.sale_date) < 8 then 'Spring' else 'Fall' end || ' Yard Sale';
  hrs text := 'from ' || public.portal_sale_say(s.opens) || ' to ' || public.portal_sale_say(s.closes); early text := public.portal_sale_say((s.opens - interval '15 minutes')::time);
  hi jsonb := jsonb_build_object('p', 'Hi ' || (d->>'first') || ','); bye jsonb := '{"p":"Cabin Branch Social Committee"}'; map boolean := public.portal_sale_map_public(s);
  until text := public.portal_sale_say(s.seller_pickup_until); gives text := coalesce(nullif(s.charity, ''), 'a local charity');
  seller jsonb := '{"why":"You’re getting this email because you signed up to sell at the yard sale. If you take your home off the list, these emails stop."}';
  share jsonb := jsonb_build_object('buttons', jsonb_build_array(
    jsonb_build_array('Share on Facebook', 'https://www.facebook.com/sharer/sharer.php?u=https%3A%2F%2F' || replace(replace(site, 'https://', ''), '/', '%2F') || '%23yard-sale'),
    jsonb_build_array('Share on X', 'https://twitter.com/intent/tweet?text=' || replace(replace('Come shop the ' || sale || ' on ' || public.portal_sale_say(day) || '!', ' ', '%20'), ',', '%2C') || '&url=https%3A%2F%2F' || replace(replace(site, 'https://', ''), '/', '%2F') || '%23yard-sale')));
  cancel jsonb := jsonb_build_array(jsonb_build_object('p', 'Can’t take part anymore? You can take your home off the list at any time:'), jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Cancel now', page || '/cancel'))));
  what jsonb := jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('See what we can pick up', page || '/what-we-take')));
  ready jsonb := '{"list":["Small items from our allowed list only, up to two bags or small boxes per home.","Items must be clean, not broken and in full working condition.","Use your own bags or boxes if you can. A few spare boxes will be at the Clubhouse.","Keep everything together and ready to go by 4 PM.","You must be home during the pickup window and help load your donations into the volunteer’s vehicle."]}';
  rain boolean := s.rain_date is not null and not s.moved; subject text; b jsonb;
begin
  case kind
  when 'open' then
    subject := 'Yard sale registration is open';
    b := jsonb_build_array('{"p":"Hello neighbor,"}'::jsonb, jsonb_build_object('p', 'You can now sign up for the ' || sale || '.'),
      jsonb_build_object('facts', jsonb_build_array(jsonb_build_array('When', public.portal_sale_say(day) || ', ' || hrs)) || case when rain then jsonb_build_array(jsonb_build_array('Rain date', public.portal_sale_say(s.rain_date))) else '[]' end || '[["Where","At residents’ homes"]]'),
      jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Sign up to sell', page || '/sell'), jsonb_build_array('Request a donation pickup', page || '/donate'))),
      jsonb_build_object('p', 'Please sign up by ' || public.portal_sale_say(s.deadline) || '. You’ll need a free account on the events page, with your Cabin Branch address.'), bye,
      '{"why":"You’re getting this one email because you asked to know when yard sale registration opens."}'::jsonb);
  when 'signup' then
    subject := 'You’re signed up to sell at the ' || sale;
    b := jsonb_build_array(hi, jsonb_build_object('p', 'Thank you for signing up! Your home is on our list of sellers for the ' || sale || '.'), '{"h":"Your sale"}'::jsonb,
      jsonb_build_object('facts', jsonb_build_array(jsonb_build_array('Date', public.portal_sale_say(day) || case when rain then '. Rain date: ' || public.portal_sale_say(s.rain_date) || '. Please keep both days free.' else '' end),
        jsonb_build_array('Your hours', d->>'hours'), jsonb_build_array('Address', d->>'address'), jsonb_build_array('What you’re selling', d->>'items'))),
      '{"h":"What happens next"}'::jsonb, jsonb_build_object('list', jsonb_build_array('Your address, items and photos will appear on the yard sale map a few days before the sale.', 'We’ll email you a reminder before sale day, and let you know if the weather changes our plans.', 'You can change your listing until ' || public.portal_sale_say(s.deadline) || '.')),
      jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Update my sale', page || '/sell'))),
      '{"h":"What you agreed to"}'::jsonb, '{"list":["Your address and sale details can be shown on the map.","You’ll run your own sale and clean up afterward, including any trash and any unsold items that aren’t picked up for donation.","You’ll update or cancel your listing if your plans change."]}'::jsonb,
      '{"h":"Donating what doesn’t sell"}'::jsonb, jsonb_build_object('p', 'If you have unsold items to donate, a Social Committee volunteer can pick them up between 4 and 8 PM on sale day. We’ll email you at ' || public.portal_sale_say(s.closes) || ' with a button to request a pickup. Please answer by ' || until || '. To get ready:'), ready, what,
      '{"h":"10 tips for a successful yard sale"}'::jsonb, '{"list":["Start sorting a few weeks early, one room at a time.","Clean your items and test anything electronic.","Put a clear price on everything.","Price to sell, and expect some haggling.","Put your biggest, most eye-catching items out front.","Group similar things together, like toys, tools and kitchen items.","Hang clothes up and label the sizes.","Have small bills and coins ready, and offer a payment app if you use one.","Keep your cash on you and your house locked.","Drop prices or bundle items in the last hour."]}'::jsonb,
      '{"h":"Help us advertise the yard sale!"}'::jsonb, '{"p":"The more people who hear about it, the more shoppers you’ll see."}'::jsonb, share,
      jsonb_build_object('p', 'Selling something special? List it on Facebook Marketplace and mention the ' || sale || ', with the date and the link to the events page. Shoppers came across our last sale that way, including some from Hagerstown.'))
      || cancel || jsonb_build_array('{"p":"Happy selling!"}'::jsonb, bye, seller);
  when 'pickup' then
    subject := 'Your donation pickup is scheduled';
    b := jsonb_build_array(hi, '{"p":"Thank you for donating! A Social Committee volunteer will pick up your items."}'::jsonb,
      jsonb_build_object('facts', jsonb_build_array(jsonb_build_array('When', public.portal_sale_say(day) || ', between 4 and 8 PM'), jsonb_build_array('Where', d->>'address'))),
      '{"p":"The volunteer will call or text when they’re on the way."}'::jsonb, '{"h":"How to get ready"}'::jsonb, ready, what)
      || case when rain then jsonb_build_array(jsonb_build_object('p', 'If the yard sale moves to the rain date, your pickup moves too: ' || public.portal_sale_say(s.rain_date) || ', at the same time.')) else '[]' end
      || jsonb_build_array('{"p":"Change of plans? Please cancel, so our volunteers don’t make an extra trip."}'::jsonb, jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Cancel my pickup', page || '/cancel-pickup'))),
      jsonb_build_object('p', 'Your donations go to ' || gives || '. Thank you for giving your items a second home!'), bye, '{"why":"You’re getting this email because you requested a donation pickup."}'::jsonb);
  when 'week' then
    subject := 'One week until the ' || sale || '!';
    b := jsonb_build_array(hi, jsonb_build_object('p', 'The yard sale is next ' || public.portal_sale_say(day) || ', ' || hrs || '. Here’s how to get ready this week:'),
      jsonb_build_object('list', jsonb_build_array('Check your address, items and photos, and make any changes by ' || public.portal_sale_say(s.deadline) || '.', 'Sort, clean and price your items.', 'Get small bills and coins for change.', 'Tell your friends, and list your best items on Marketplace.')),
      jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Update my sale', page || '/sell')))) || cancel || jsonb_build_array('{"p":"Help us spread the word:"}'::jsonb, share, bye, seller);
  when 'days' then
    subject := 'The yard sale is this ' || weekday || '!';
    b := jsonb_build_array(hi, jsonb_build_object('p', 'We’re almost there! The yard sale is this ' || public.portal_sale_say(day) || ', ' || hrs || '.'),
      jsonb_build_object('list', jsonb_build_array(case when map then 'See the map: your home is now on it.' else 'The map: your home will be on it before the sale.' end, 'Set up early: be ready by ' || early || ', because some shoppers come early.')
        || case when rain then jsonb_build_array('Weather: if rain is in the forecast, we’ll move the sale to ' || public.portal_sale_say(s.rain_date) || ', and email you by 5 PM on ' || to_char(s.sale_date - 1, 'FMDay') || '.') else '[]' end
        || jsonb_build_array('Donations: at ' || public.portal_sale_say(s.closes) || ' we’ll email you a button to request a pickup between 4 and 8 PM.')))
      || case when map then jsonb_build_array(jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('See the map', page || '/map')))) else '[]' end
      || jsonb_build_array('{"p":"Help us spread the word! Share the sale with your friends and neighbors:"}'::jsonb, share) || cancel || jsonb_build_array('{"p":"Happy selling!"}'::jsonb, bye, seller);
  when 'rain' then
    subject := 'Weather update: the yard sale is moving to ' || rainday;
    b := jsonb_build_array(hi, jsonb_build_object('p', 'Because of the weather forecast, we’re moving the ' || sale || ' to ' || public.portal_sale_say(s.rain_date) || '. The hours are the same, ' || public.portal_sale_say(s.opens) || ' to ' || public.portal_sale_say(s.closes) || '.'),
      jsonb_build_object('p', 'Please don’t set up ' || case when public.portal_sale_clock()::date = s.sale_date - 1 then 'tomorrow, ' when public.portal_sale_clock()::date = s.sale_date then 'today, ' else 'on ' end || to_char(s.sale_date, 'FMDay') || '.'))
      || case when (d->>'rain_ok')::boolean then jsonb_build_array(
        jsonb_build_object('list', jsonb_build_array('You don’t need to sign up again. Your home stays on the list and the map.', 'Donation pickup moves to ' || rainday || ' too, between 4 and 8 PM.', 'If you shared or posted about the sale, please update the date.')),
        jsonb_build_object('p', 'Can’t make ' || rainday || '? You can take your home off the list:'), jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Cancel now', page || '/cancel'))))
      else jsonb_build_array(jsonb_build_object('p', 'When you signed up, you told us you can’t take part on ' || rainday || ', so your home won’t be on the map that day. You don’t need to do anything. If you can take part after all, reply to this email.')) end
      || jsonb_build_array('{"p":"Thank you for understanding!"}'::jsonb, bye, seller);
  when 'rainpickup' then
    subject := 'Your donation pickup is moving to ' || rainday;
    b := jsonb_build_array(hi, jsonb_build_object('p', 'Because of the weather forecast, the yard sale is moving to ' || public.portal_sale_say(s.rain_date) || ', and your donation pickup is moving with it.'),
      jsonb_build_object('facts', jsonb_build_array(jsonb_build_array('New pickup time', public.portal_sale_say(s.rain_date) || ', between 4 and 8 PM'), jsonb_build_array('Where', d->>'address'))),
      '{"p":"You don’t need to request it again. Please have everything ready by 4 PM, and be home to help load your donations."}'::jsonb,
      jsonb_build_object('p', 'Can’t be home on ' || rainday || '? Please cancel, so our volunteers don’t make an extra trip:'), jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Cancel my pickup', page || '/cancel-pickup'))),
      bye, '{"why":"You’re getting this email because you requested a donation pickup."}'::jsonb);
  when 'morning' then
    subject := 'We’re on! The yard sale is today';
    b := jsonb_build_array(jsonb_build_object('p', 'Good morning, ' || (d->>'first') || '!'), jsonb_build_object('p', 'The ' || sale || ' is happening today ' || hrs || '.'),
      jsonb_build_object('list', jsonb_build_array('Please be set up by ' || early || '.', 'Watch for our ' || public.portal_sale_say(s.closes) || ' email if you’d like a donation pickup.')))
      || case when map then jsonb_build_array('{"p":"Here’s the map to share:"}'::jsonb, jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('See the map', page || '/map')))) else '[]' end
      || jsonb_build_array('{"p":"Have a great sale!"}'::jsonb, bye, seller);
  when 'thanks' then
    subject := case when d->>'pickup' = 'ask' then 'Thank you for selling today! Need a donation pickup?' else 'Thank you for selling today!' end;
    b := jsonb_build_array(hi, jsonb_build_object('p', 'Thank you for being part of the ' || sale || '!'))
      || case d->>'pickup' when 'ask' then jsonb_build_array('{"h":"Have unsold items to donate?"}'::jsonb, jsonb_build_object('p', 'A Social Committee volunteer can pick them up today between 4 and 8 PM. Let us know by ' || until || ':'),
          jsonb_build_object('buttons', jsonb_build_array(jsonb_build_array('Yes, please pick up my items', page || '/donate'), jsonb_build_array('See what we can pick up', page || '/what-we-take'))),
          '{"p":"Small items from our allowed list only, up to two bags or small boxes per home. Items should be clean, unbroken and working, and ready by 4 PM. You must be home during the pickup window and help load your donations into the volunteer’s vehicle."}'::jsonb)
        when 'have' then '[{"p":"Your donation pickup is scheduled for today, between 4 and 8 PM. Please have everything ready by 4 PM."}]'::jsonb
        else '[{"p":"Our donation pickup volunteers are fully booked today, so we can’t take more requests."}]'::jsonb end
      || jsonb_build_array('{"h":"Before you wrap up"}'::jsonb, '{"list":["Take down any signs you put up.","Clear your driveway, yard and sidewalk.","Put trash in your own bins, not in the common areas."]}'::jsonb, '{"p":"Thank you for helping make today a success!"}'::jsonb, bye, seller);
  end case;
  return jsonb_build_object('subject', subject, 'body', b);
end $$;

create function public.portal_sale_seller_facts(x public.portal_sale_sellers) returns jsonb language sql stable set search_path to '' as $$
  select jsonb_build_object('first', split_part(btrim(x.full_name), ' ', 1), 'address', btrim(split_part(x.address, ',', 1)), 'hours', public.portal_sale_say(x.opens) || ' to ' || public.portal_sale_say(x.closes), 'items', array_to_string(x.categories, ', '), 'rain_ok', x.rain_ok)
$$;

-- Confirmations: when a home joins the list (not on every edit), and when a pickup is requested. A problem here must never stop the sign-up itself.
create function public.portal_sale_confirm() returns trigger language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales; m jsonb; em text;
begin
  if new.status <> 'on' or (tg_op = 'UPDATE' and old.status <> 'cancelled') then return null; end if;
  begin
    select * into s from public.portal_sales where id = new.sale_id;
    if tg_table_name = 'portal_sale_sellers' then
      m := public.portal_sale_mail(s, 'signup', public.portal_sale_seller_facts(new)); select email into em from public.portal_residents where id = new.resident_id;
    else m := public.portal_sale_mail(s, 'pickup', jsonb_build_object('first', split_part(btrim(new.full_name), ' ', 1), 'address', btrim(split_part(new.address, ',', 1)))); em := new.email; end if;
    -- signing up and cancelling over and over can't flood a mailbox
    if (select count(*) from public.portal_mail where starts_with(key, 'sale-confirm:' || new.id || ':')) < 5 then
      perform public.portal_mail_queue('sale-confirm:' || new.id || ':' || extract(epoch from clock_timestamp())::bigint, em, m->>'subject', m->'body', now(), now() + interval '2 days', 3);
    end if;
  exception when others then raise warning 'yard sale confirmation not queued: %', sqlerrm; end;
  return null;
end $$;
create trigger portal_sale_sellers_confirm after insert or update of status on public.portal_sale_sellers for each row execute function public.portal_sale_confirm();
create trigger portal_sale_pickups_confirm after insert or update of status on public.portal_sale_pickups for each row execute function public.portal_sale_confirm();

-- Every minute: queue what is due. Each key is used once per person, so running it again adds nothing.
create function public.portal_sale_mail_tick() returns void language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales; t timestamp := public.portal_sale_clock(); kind text; until timestamp; day date; m jsonb; x record; d jsonb;
begin
  select * into s from public.portal_sales where is_current and visible;
  if s.id is null then return; end if;
  day := public.portal_sale_day(s);
  if s.signup_open and t::date <= s.deadline then
    m := public.portal_sale_mail(s, 'open', '{}');
    for x in select email from public.portal_sale_notify where sale_id = s.id and sent_at is null loop
      perform public.portal_mail_queue('sale-open:' || s.id || ':' || x.email, x.email, m->>'subject', m->'body', now(), (s.deadline + 1)::timestamp at time zone 'America/New_York', 9);
      update public.portal_sale_notify set sent_at = now() where sale_id = s.id and email = x.email;
    end loop;
  end if;
  if s.moved and t::date <= s.sale_date then kind := 'rain'; until := s.sale_date + time '12:00';
  elsif not s.moved and t::date = s.sale_date - 7 and t::time >= '09:00' then kind := 'week'; until := t::date + time '21:00';
  elsif not s.moved and t::date = s.sale_date - 2 and t::time >= '09:00' then kind := 'days'; until := t::date + time '21:00';
  elsif t::date = day and t::time >= s.opens - interval '90 minutes' and t::time < s.opens + interval '1 hour' then kind := 'morning'; until := day + s.opens + interval '1 hour';
  elsif t::date = day and t::time >= s.closes and t::time < s.seller_pickup_until then kind := 'thanks'; until := day + s.seller_pickup_until;
  end if;
  if kind is null or t >= until then return; end if;
  for x in select e as seller, r.email from public.portal_sale_sellers e join public.portal_residents r on r.id = e.resident_id
      where e.sale_id = s.id and e.status = 'on' and (kind = 'rain' or e.rain_ok or not s.moved) and (kind <> 'week' or e.created_at < now() - interval '1 day')
        and not exists (select 1 from public.portal_mail q where q.key = 'sale-' || kind || ':' || day || ':' || e.id) loop
    d := public.portal_sale_seller_facts(x.seller);
    if kind = 'thanks' then d := d || jsonb_build_object('pickup', case when exists (select 1 from public.portal_sale_pickups k where k.sale_id = s.id and k.resident_id = (x.seller).resident_id and k.status = 'on') then 'have'
      when public.portal_sale_pickup_block(s, (x.seller).resident_id) = '' then 'ask' else 'full' end); end if;
    m := public.portal_sale_mail(s, kind, d);
    perform public.portal_mail_queue('sale-' || kind || ':' || day || ':' || (x.seller).id, x.email, m->>'subject', m->'body', now(), until at time zone 'America/New_York', 2);
  end loop;
  -- pickups for homes that aren't selling on the rain date: their time changes too
  if kind = 'rain' then
    for x in select k.id, k.email, k.full_name, k.address from public.portal_sale_pickups k where k.sale_id = s.id and k.status = 'on'
        and not exists (select 1 from public.portal_sale_sellers e where e.sale_id = s.id and e.resident_id = k.resident_id and e.status = 'on' and e.rain_ok)
        and not exists (select 1 from public.portal_mail q where q.key = 'sale-rainpickup:' || day || ':' || k.id) loop
      m := public.portal_sale_mail(s, 'rainpickup', jsonb_build_object('first', split_part(btrim(x.full_name), ' ', 1), 'address', btrim(split_part(x.address, ',', 1))));
      perform public.portal_mail_queue('sale-rainpickup:' || day || ':' || x.id, x.email, m->>'subject', m->'body', now(), until at time zone 'America/New_York', 2);
    end loop;
  end if;
end $$;

-- A seller who leaves the list gets no more of these.
create function public.portal_sale_mail_stop() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  update public.portal_mail set cancelled_at = now(), body = '[]' where sent_at is null and cancelled_at is null and key like 'sale-%:' || new.id || '%';
  return null;
end $$;
create trigger portal_sale_sellers_stop after update of status on public.portal_sale_sellers for each row when (new.status <> 'on') execute function public.portal_sale_mail_stop();
create trigger portal_sale_pickups_stop after update of status on public.portal_sale_pickups for each row when (new.status <> 'on') execute function public.portal_sale_mail_stop();

-- Test copies, only to the organizer who asks, with made-up details.
create function public.portal_admin_sale_mail_samples(p_kinds text[]) returns text language plpgsql security definer set search_path to '' as $$
declare s public.portal_sales; em text; k text; m jsonb;
begin
  perform public.portal_require_organizer();
  s := public.portal_sale_row(); select email into em from auth.users where id = auth.uid();
  if (select count(*) from public.portal_mail where starts_with(key, 'sale-test:') and created_at > now() - interval '1 day') >= 40 then raise exception 'That’s a lot of test emails for one day. Please try again tomorrow.'; end if;
  foreach k in array p_kinds loop
    if k not in ('open','signup','pickup','week','days','rain','rainpickup','morning','thanks') then raise exception 'Please choose an email.'; end if;
    if k like 'rain%' and s.rain_date is null then raise exception 'Set a rain date first.'; end if;
    m := public.portal_sale_mail(s, k, '{"first":"Neighbor","address":"123 Sample Street","hours":"8 AM to 2 PM","items":"Toys and games, Books, Furniture","rain_ok":true,"pickup":"ask"}');
    perform public.portal_mail_queue('sale-test:' || k || ':' || gen_random_uuid(), em, 'Test: ' || (m->>'subject'), '[{"p":"This is a test. Residents have not received it."}]'::jsonb || (m->'body'), now(), now() + interval '1 hour', 3);
  end loop;
  return em;
end $$;

do $$ declare f regprocedure; begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('portal_sale_say','portal_sale_mail','portal_sale_seller_facts','portal_sale_confirm','portal_sale_mail_tick','portal_sale_mail_stop','portal_admin_sale_mail_samples') loop
    execute format('revoke all on function %s from public, anon, authenticated', f); end loop;
end $$;
grant execute on function public.portal_admin_sale_mail_samples(text[]) to authenticated;

-- 09's separate sender is no longer used
select cron.unschedule('yard-sale-registration-email');
drop function public.portal_sale_mail_claim(int), public.portal_sale_mail_done(text, boolean, boolean), public.portal_sale_mail_due(), public.portal_admin_sale_mail_test(), public.portal_sale_mail_facts(public.portal_sales);
select cron.schedule('yard-sale-emails', '* * * * *', 'select public.portal_sale_mail_tick()');
