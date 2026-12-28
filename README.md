# Resident events portal

Public page where Cabin Branch residents see the 2027 events and RSVP (Zumba first). Separate from the members-only committee voting site, but it uses the same Supabase project.

- `index.html`: the whole site. The SETTINGS block near the bottom is all that changes when it moves to another address.
- `db/01_portal.sql`: tables and functions. Only adds `portal_*` objects.
- `db/seed.json`: the events. Only the ones the committee has cleared for residents are visible; those marked `hidden` are not. `node db/seed_to_sql.js > db/02_seed.sql` turns it into the one-time load. After launch, edit events on the Organizer page instead.
- `build_preview.js`: makes a stand-alone preview with sample data that saves nothing.

Organizer access follows the committee site's admin setting. The site sends no email, so there is no waitlist yet.
- `logo.webp`: the official Cabin Branch logo from cabinbranchhoa.com. The page header, menu and footer copy that site.
- A date saved at midnight shows as "time to be announced".
- `art/`: a picture per event. `zumba.webp` and `story-time.webp` are cropped from the committee's Canva flyers; the .svg files were drawn for this page. To give a new event its own picture, add the file and a line in `ART` in index.html.
- `homes.webp`: photo on the sign-in window, the people-free top of a cleanup-day photo on cabinbranchhoa.com.
- `db/03_surveys.sql`: the survey after each event date. Apply it to the database before deploying the page that uses it.
- `db/04_gallery.sql`: the resident photo gallery (tables, functions, private `portal-photos` file bucket and its access rules). `portal_gallery_public()` in it is the switch between "anyone with the link sees approved photos" (now) and "residents only". Apply before deploying.
- `db/05_password_reset.sql`: residents reset a forgotten password with their email and home address (5 tries an hour per email; committee logins are left out). Swap it for an emailed link once the committee has an email address.
- `yard-sale/`: the community yard sale page (`#yard-sale`): seller sign-up, donation pickup requests, and the shoppers' map with list, photos and route builder. index.html loads these files only when someone opens the page. Links for emails: `#yard-sale/sell`, `/donate`, `/cancel`, `/cancel-pickup`, `/what-we-take`, `/map`.
- `db/06_yard_sale.sql`: its tables, functions and private `portal-sale-photos` bucket. Apply before deploying (without it, the site works and the yard sale page stays off). It starts hidden: residents don't see it until it is switched on under Organizer, Yard sale. Home addresses are public only while the map switch is on, from 7 days before the sale until the end of sale day.
- The map is our own drawing (`yard-sale/map-data.js`), so there is no map service, key or fee. Sources: OpenStreetMap contributors and Overture Maps (streets, buildings), National Address Database (house numbers, public domain). When new streets are built, run the two scripts in `yard-sale/map-tools/` (Python with pyarrow, fsspec, aiohttp, requests, shapely) and replace the file. `leaflet.js` 1.9.4 (BSD license) handles moving and zooming.
- Moving the site: copy this whole folder. The yard sale uses the same accounts and database, so nothing else moves separately.
- `db/07_address_check.sql`: how typed addresses are compared with the official Cabin Branch list (`portal_addresses`). The list is private: it lives only in the database, never in this folder. While it has rows, new accounts, yard sale sign-ups and pickup requests need an address on it.
- `db/08_yard_sale_coming_soon.sql`: the Coming Soon page and `portal_sale_notify`, the emails of people who want to know when registration opens. Organizer, Yard sale has "What residents see": nothing, the Coming Soon page, or the full page. `sent_at` is when the person was emailed.
- `functions/portal-mail/` and `db/10_mail.sql`: the outbox for every email the site sends. The database puts an email in `portal_mail` with `portal_mail_queue(...)`; every minute, if something is due, it calls the Edge Function, which sends it through the committee's Gmail (port 465, at most 450 a day). The address and app password are Edge Function secrets in Supabase (`SOCIAL_EMAIL_ADDRESS`, `SOCIAL_EMAIL_APP_PASSWORD`), never in this folder. When moving to another Supabase project: deploy the function there, set the secrets, and change the addresses in `portal_mail_tick()` and `portal_site()`.
- `db/12_yard_sale_emails.sql`: the yard sale's emails, their wording and when each one goes out. It replaces the first sender from `db/09_yard_sale_email.sql`.
