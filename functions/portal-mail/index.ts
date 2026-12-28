// Sends the emails waiting in the outbox (db/10_mail.sql) from the Social Committee's Gmail account. The database calls it every minute while something is waiting.
// Calling it without a sign-in is harmless: it takes no instructions, and only sends what the database says is due, once each.
// Secrets, set in Supabase under Edge Functions > Secrets: SOCIAL_EMAIL_ADDRESS, SOCIAL_EMAIL_APP_PASSWORD (a Google app password).
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import nodemailer from 'npm:nodemailer@6.9.16';

type Block = { p?: string; h?: string; list?: string[]; facts?: [string, string][]; buttons?: [string, string][]; why?: string };
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type' };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
const esc = (t: unknown) => String(t ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`).replace(/\n/g, '<br>');
const web = (u: string) => /^https:\/\//.test(u);

function html(subject: string, body: Block[]) {
  let first = true;
  const part = (b: Block) => {
    if (b.p) return `<p style="margin:0 0 14px">${esc(b.p)}</p>`;
    if (b.h) return `<h2 style="margin:24px 0 8px;font-size:19px;line-height:1.3;color:#8a251b">${esc(b.h)}</h2>`;
    if (b.list) return `<ul style="margin:0 0 14px;padding-left:22px">${b.list.map((x) => `<li style="margin:0 0 6px">${esc(x)}</li>`).join('')}</ul>`;
    if (b.facts) return `<p style="margin:0 0 14px">${b.facts.map(([k, v]) => `<b>${esc(k)}:</b> ${esc(v)}`).join('<br>')}</p>`;
    if (b.buttons) return `<p style="margin:0 0 14px">${b.buttons.filter(([, u]) => web(u)).map(([l, u]) => { const solid = first; first = false; return `<a href="${esc(u)}" style="display:inline-block;margin:6px 8px 6px 0;padding:12px 22px;border-radius:99px;font-weight:bold;text-decoration:none;border:1px solid #8a251b;${solid ? 'background:#8a251b;color:#ffffff' : 'background:#ffffff;color:#8a251b'}">${esc(l)}</a>`; }).join('')}</p>`;
    return '';
  };
  const why = body.filter((b) => b.why).map((b) => esc(b.why)).join('<br>');
  return `<div style="background:#f3f4f6;padding:24px 12px;font-family:Arial,Helvetica,sans-serif;font-size:17px;line-height:1.55;color:#22262b"><div style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:12px;overflow:hidden">
<div style="background:#8a251b;color:#ffffff;padding:26px 28px;font-family:Georgia,serif;font-size:26px;line-height:1.25">${esc(subject)}</div>
<div style="padding:26px 28px">${body.map(part).join('\n')}</div>${why ? `<div style="padding:16px 28px;border-top:1px solid #e3e5e8;font-size:14px;color:#5b636b">${why}</div>` : ''}</div></div>`;
}
const text = (body: Block[]) => body.map((b) => b.p ?? (b.h ? b.h.toUpperCase() : b.list ? b.list.map((x) => '- ' + x).join('\n') : b.facts ? b.facts.map(([k, v]) => `${k}: ${v}`).join('\n') : b.buttons ? b.buttons.filter(([, u]) => web(u)).map(([l, u]) => `${l}: ${u}`).join('\n') : b.why ?? '')).filter(Boolean).join('\n\n');

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const user = Deno.env.get('SOCIAL_EMAIL_ADDRESS')?.trim(), pass = Deno.env.get('SOCIAL_EMAIL_APP_PASSWORD')?.replace(/\s/g, '');
  if (!user || !pass) return reply({ waiting: 'The committee’s Gmail address and app password aren’t saved in Supabase yet.' });
  const post = nodemailer.createTransport({ host: 'smtp.gmail.com', port: 465, secure: true, pool: true, maxConnections: 1, auth: { user, pass }, connectionTimeout: 15000 });
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const done = async (p_key: string, p_ok: boolean, p_theirs: boolean) => { const { error } = await db.rpc('portal_mail_done', { p_key, p_ok, p_theirs }); if (error) throw error; };   // stop rather than risk sending twice
  let sent = 0;
  try {
    const { data, error } = await db.rpc('portal_mail_claim', { p_max: 30 });
    if (error) throw error;
    for (const m of data as { key: string; to: string; subject: string; body: Block[] }[]) {
      try { await post.sendMail({ from: { name: 'Cabin Branch Social Committee', address: user }, to: { name: '', address: m.to }, subject: m.subject, html: html(m.subject, m.body), text: text(m.body) }); }
      catch (e) {
        const x = e as { code?: string; responseCode?: number };
        // Gmail refused this one address, or the account itself has a problem (password, daily limit): then the rest wait and are tried again in 10 minutes
        const theirs = x.code === 'EENVELOPE' && (x.responseCode ?? 0) >= 500 && x.responseCode !== 535 && !/5\.4\.5|limit/i.test(String(e));
        console.error('send failed', x.code, x.responseCode);   // never the address
        await done(m.key, false, theirs);
        if (theirs) continue;
        return reply({ sent, error: 'Gmail is not accepting emails right now.' });
      }
      await done(m.key, true, false); sent++;
    }
    return reply({ sent });
  } catch (e) { console.error('portal-mail', (e as Error).message); return reply({ sent, error: 'Something went wrong.' }, 500); }
  finally { post.close(); }
});
