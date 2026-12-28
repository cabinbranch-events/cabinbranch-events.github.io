// Sends the "yard sale registration is open" email from the Social Committee's Gmail account.
// The database calls this every few minutes, only while somebody is waiting (db/09_yard_sale_email.sql). Calling it without a sign-in is harmless:
// it only sends what the database says is due, once per person. {test:true} from a signed-in organizer sends one sample to that organizer's own email.
// Secrets, set in Supabase under Edge Functions > Secrets: SOCIAL_EMAIL_ADDRESS, SOCIAL_EMAIL_APP_PASSWORD (a Google app password).
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import nodemailer from 'npm:nodemailer@6.9.16';

const SITE = 'https://cabinbranch-events.github.io/';
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type' };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
type Sale = { day: string; rain_date: string | null; moved: boolean; opens: string; closes: string; deadline: string };

const day = (d: string) => new Date(d + 'T16:00Z').toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric', timeZone: 'America/New_York' });
const clock = (t: string) => { const [h, m] = t.split(':').map(Number); return `${h % 12 || 12}${m ? ':' + String(m).padStart(2, '0') : ''} ${h < 12 ? 'AM' : 'PM'}`; };

function message(s: Sale, test: boolean) {
  const when = `${day(s.day)}, ${clock(s.opens)} to ${clock(s.closes)}`, rain = s.rain_date && !s.moved ? day(s.rain_date) : '';
  const why = 'You’re getting this one email because you asked to know when yard sale registration opens.';
  const text = `${test ? 'This is a test. Residents have not received it.\n\n' : ''}Hello neighbor,

Registration for the Cabin Branch Community Yard Sale is open.

When: ${when}${rain ? `\nRain date: ${rain}` : ''}
Where: At residents' homes

Sign up to sell from your home: ${SITE}#yard-sale/sell
Request a donation pickup: ${SITE}#yard-sale/donate

Please sign up by ${day(s.deadline)}. You'll need a free account on the events page, with your Cabin Branch address.

Cabin Branch Social Committee

${why.replace(/’/g, "'")}`;
  const button = (href: string, label: string, solid: boolean) => `<a href="${href}" style="display:inline-block;margin:6px 8px 6px 0;padding:13px 24px;border-radius:99px;font-weight:bold;text-decoration:none;border:1px solid #8a251b;${solid ? 'background:#8a251b;color:#ffffff' : 'background:#ffffff;color:#8a251b'}">${label}</a>`;
  const html = `<div style="background:#f3f4f6;padding:24px 12px;font-family:Arial,Helvetica,sans-serif;font-size:17px;line-height:1.55;color:#22262b"><div style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:12px;overflow:hidden">
<div style="background:#8a251b;color:#ffffff;padding:26px 28px;font-family:Georgia,serif;font-size:27px;line-height:1.25">Yard sale registration is open</div><div style="padding:26px 28px">
${test ? '<p style="margin:0 0 16px;padding:10px 14px;background:#f6e3b4;border-radius:8px"><b>This is a test.</b> Residents have not received it.</p>' : ''}<p style="margin:0 0 14px">Hello neighbor,</p><p style="margin:0 0 14px">You can now sign up for the Cabin Branch Community Yard Sale.</p>
<p style="margin:0 0 14px"><b>When:</b> ${when}${rain ? `<br><b>Rain date:</b> ${rain}` : ''}<br><b>Where:</b> At residents’ homes</p>
<p style="margin:0 0 14px">${button(SITE + '#yard-sale/sell', 'Sign up to sell', true)}${button(SITE + '#yard-sale/donate', 'Request a donation pickup', false)}</p>
<p style="margin:0 0 14px">Please sign up by <b>${day(s.deadline)}</b>. You’ll need a free account on the events page, with your Cabin Branch address.</p>
<p style="margin:0">Cabin Branch Social Committee</p></div><div style="padding:16px 28px;border-top:1px solid #e3e5e8;font-size:14px;color:#5b636b">${why}</div></div></div>`;
  return { subject: `${test ? 'Test: ' : ''}Yard sale registration is open`, text, html };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const user = Deno.env.get('SOCIAL_EMAIL_ADDRESS')?.trim(), pass = Deno.env.get('SOCIAL_EMAIL_APP_PASSWORD')?.replace(/\s/g, '');
  const url = Deno.env.get('SUPABASE_URL')!, body = await req.json().catch(() => ({}));
  const post = user && pass ? nodemailer.createTransport({ host: 'smtp.gmail.com', port: 465, secure: true, pool: true, maxConnections: 1, auth: { user, pass }, connectionTimeout: 15000 }) : null;
  const from = { name: 'Cabin Branch Social Committee', address: user ?? '' };
  const notReady = 'The committee’s Gmail address and app password aren’t saved in Supabase yet.';
  try {
    if (body?.test === true) {
      const me = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } }, auth: { persistSession: false } });
      const { data, error } = await me.rpc('portal_admin_sale_mail_test');   // refuses anyone but an organizer
      if (error) return reply({ error: 'Organizers only.' }, 403);
      if (!post) return reply({ error: notReady });
      try { await post.sendMail({ from, to: data.email, ...message(data.sale, true) }); }
      catch (e) { const x = e as { responseCode?: number; code?: string }; console.error('test failed', x.code, x.responseCode); return reply({ error: x.code === 'EAUTH' ? 'Gmail refused the email address or app password. Check both in Supabase.' : 'Gmail could not send the test. Please try again in a few minutes.' }); }
      return reply({ sent: data.email });
    }
    if (!post) return reply({ waiting: notReady });
    const db = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
    const { data, error } = await db.rpc('portal_sale_mail_claim', { p_max: 30 });
    if (error) throw error;
    let sent = 0;
    for (const to of data?.emails ?? []) {
      try { await post.sendMail({ from, to, ...message(data.sale, false) }); }
      catch (e) {
        const x = e as { code?: string; responseCode?: number }, theirs = x.code === 'EENVELOPE' && ![421, 450, 451, 452, 454, 535].includes(x.responseCode ?? 0) && !/5\.4\.5|limit/i.test(String(e));
        console.error('send failed', x.code, x.responseCode);   // never the address
        await db.rpc('portal_sale_mail_done', { p_email: to, p_ok: false, p_theirs: theirs });
        if (theirs) continue;
        break;   // the account itself has a problem or hit its daily limit: the rest are tried again in an hour
      }
      const done = await db.rpc('portal_sale_mail_done', { p_email: to, p_ok: true, p_theirs: false });
      if (done.error) throw done.error;   // stop rather than risk writing to people twice
      sent++;
    }
    return reply({ sent });
  } catch (e) { console.error('portal-sale-email', (e as Error).message); return reply({ error: 'Something went wrong.' }, 500); }
  finally { post?.close(); }
});
