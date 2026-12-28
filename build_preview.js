// Builds a stand-alone preview with example data that saves nothing: node build_preview.js out.html
const fs = require('fs'), seed = fs.readFileSync(__dirname + '/db/seed.json', 'utf8');
const uri = n => `data:image/${n.endsWith('svg') ? 'svg+xml' : 'webp'};base64,` + fs.readFileSync(`${__dirname}/${n}`, 'base64');
const yard = n => fs.readFileSync(`${__dirname}/yard-sale/${n}`, 'utf8');
const mock = `<script>{
const seed = ${seed.replace(/</g, '\\u003c')};
const east = t => { const d = t.replace(' ', 'T'), g = new Date(d + ':00Z'), o = new Date(g.toLocaleString('en-US',{timeZone:'America/New_York'})) - new Date(g.toLocaleString('en-US',{timeZone:'UTC'})); return new Date(g - o).toISOString(); };
let n = 0, me = null, users = []; const id = p => p + (++n), going = {};
const evs = seed.map(e => ({id:id('e'), slug:e.slug, title:e.title, summary:e.summary, when_text:e.when, location:e.loc, groups:e.groups, sort_date:e.sort, tentative:e.tentative !== false, featured:!!e.featured, published:!e.hidden,
  sessions:(e.sessions || []).map(([a,b,label,adults_only,capacity,rsvp_open]) => ({id:id('s'), starts_at:east(a), ends_at:b && east(b), label, adults_only, capacity, rsvp_open, max_party:10, cancelled:false}))}));
// a pretend past event, so the survey can be tried
const old = {id:id('s'), starts_at:new Date(Date.now() - 6 * 864e5).toISOString(), ends_at:new Date(Date.now() - 6 * 864e5 + 72e5).toISOString(), label:'', adults_only:false, capacity:null, rsvp_open:false, max_party:10, cancelled:false};
evs.push({id:id('e'), slug:'sample', title:'Sample past event', summary:'Only here so you can try the survey.', when_text:'Last week', location:'Cabin Branch Clubhouse', groups:['everyone'], sort_date:old.starts_at.slice(0,10), tentative:false, featured:false, published:true, sessions:[old]});
const polls = [[true,5,'','yes','Sample comment: more music next time.'],[true,4,'','yes',''],[true,4,'','maybe',''],[false,null,'I didn’t know about it','yes','Sample comment: please post it earlier.'],[false,null,'The date or time didn’t work','maybe','']].map(([attended,rating,reason,again,comment]) => ({session_id:old.id, attended, rating, reason, again, comment}));
const short = n => { const w = n.trim().split(/\\s+/); return w[0] + (w[1] ? ' ' + w.at(-1)[0].toUpperCase() + '.' : ''); };
const files = ${JSON.stringify(Object.fromEntries(['story-time.webp','cleanup-days.svg','spring-yard-sale.svg','community-event.svg'].map(n => [n.replace(/\..*/, ''), uri('art/' + n)])))}, pics = [['story-time','Sample photo: reading on the lawn','approved'],['cleanup-days','Sample photo: spring cleanup','approved'],['spring-yard-sale','Sample photo: yard sale finds','approved'],['community-event','Sample photo: waiting for your OK','waiting']].map(([k, caption, status], i) => ({id:'pic' + i, path:k, owner:'sample@example.com', by:'Sample N.', caption, status, created_at:new Date(Date.now() - (i + 2) * 864e5).toISOString(), fans:Array(3 - i).fill('x'), comments:i ? [] : [{id:'c0', by:'Sample N.', body:'Sample comment: what a lovely evening!', created_at:new Date(Date.now() - 864e5).toISOString()}]}));
const ses = i => evs.flatMap(e => e.sessions).find(s => s.id === i);
const names = [['Sample Neighbor One','101 Example Street',2,0],['Sample Neighbor Two','102 Example Street',1,0],['Sample Neighbor Three','103 Example Street',3,0]];
evs[0].sessions.forEach((s,i) => going[s.id] = names.slice(0, 3 - i % 3).map(([name,address,adults]) => ({name, address, email:'sample@example.com', adults, kids:s.adults_only ? 0 : 2})));
const used = i => (going[i] || []).reduce((t,r) => t + r.adults + r.kids, 0), fail = m => { throw new Error(m); };
const copy = v => JSON.parse(JSON.stringify(v));
// yard sale: pretend homes on real streets, with the map already showing, so every part can be tried
const sale = {event_id:evs.find(e => e.slug === 'spring-yard-sale').id, sale_date:'2027-05-01', rain_date:'2027-05-02', opens:'08:00', closes:'14:00', deadline:'2027-04-29', seller_pickup_until:'15:30', charity:'the Salvation Army', note:'', pickup_max:null, coming_soon:false, visible:true, signup_open:true, map_open:true, moved:false};
const K = ['Baby gear and maternity items','Kids’ clothing','Toys and games','Books','Furniture','Home decor and kitchenware','Electronics','Tools and garden','Sports and outdoor equipment','Plants','Free items'];
const goods = [['stroller','crib'],['LEGO','puzzles'],['bike','helmet rack'],['patio set'],['drill','ladder'],['lamps','dishes'],['board games'],['bookshelf']];
const homes = Object.entries(window.CB_MAP.homes).filter(([s, h]) => !/Alley/.test(s) && h.length > 45), sellers = Array.from({length:22}, (_, i) => { const [s, h] = homes[i * 7 % homes.length], j = i * 5 % (h.length / 3) * 3, [a, b] = window.CB_MAP.origin; return {id:'h' + i, owner:'sample' + i, full_name:'Sample Seller ' + (i + 1), phone:'301-555-01' + String(i).padStart(2, '0'), contact:['text','call','email'][i % 3], email:'sample@example.com', address:h[j] + ' ' + s, lat:a + h[j + 2] * 1e-5, lng:b + h[j + 1] * 1e-5, place:['front','driveway','rear'][i % 3], directions:i % 3 === 2 ? 'Sample directions: enter from the alley' : '', opens:i % 4 ? '08:00' : '09:00', closes:i % 5 ? '14:00' : '12:00', rain_ok:i % 6 > 0, categories:K.filter((_, k) => (k + i) % 4 === 0), keywords:goods[i % 8], featured:i % 3 ? [] : ['Sample item: solid wood dresser'], notes:i % 4 ? '' : 'Sample note: everything half price after noon.', donate_maybe:!(i % 2), status:'on', photos:i % 5 ? [] : [{id:'sp' + i, path:'spring-yard-sale'}]}; });
const pickups = [{id:'k1', owner:'x', full_name:'Sample Neighbor', phone:'301-555-0190', email:'sample@example.com', address:'101 Example Street', notes:'Sample: two bags of clothes', selling:false, picked_up:false}];
const notify = [{email:'sample@example.com', sent:false}];
const saleState = () => { const mine = me && sellers.find(x => x.owner === me.email), k = me && pickups.find(k => k.owner === me.email); return copy({...sale, day:sale.moved ? sale.rain_date : sale.sale_date, over:false, can_sign_up:sale.signup_open, map_public:sale.map_open, homes:sellers.filter(x => x.status === 'on').length, pickup_block:sale.signup_open ? '' : 'closed', mine:mine || null, pickup:k || null}); };
window.PORTAL_PREVIEW = {
  list: async () => copy(evs.map(e => ({...e, sessions:e.sessions.map(s => ({...s, spots_left:s.capacity ? Math.max(0, s.capacity - used(s.id)) : null})).sort((a,b) => a.starts_at < b.starts_at ? -1 : 1)})).sort((a,b) => a.sort_date < b.sort_date ? -1 : 1)),
  me: async () => me && copy({...me, organizer:true, rsvps:Object.entries(going).flatMap(([session_id, l]) => l.filter(r => r.email === me.email).map(r => ({session_id, adults:r.adults, kids:r.kids})))}),
  register: async (email, full_name, address) => { if (!/^\\d+\\s+\\S*[a-z]/i.test(address.trim())) fail('Please enter your street address, starting with the house number.'); if (users.some(u => u.email === email)) fail('EMAIL_IN_USE'); users.push({email, full_name, address}); },
  signIn: async email => { me = users.find(u => u.email === email) || fail('In this preview, use “I’m new here” first. Any details work.'); },
  resetPassword: async (email, address) => { if (!users.some(u => u.email === email && u.address.trim().toLowerCase() === address.trim().toLowerCase())) fail('That email and address don’t match an account.'); },
  signOut: async () => { me = null; }, password: async () => {},
  rsvp: async (i, adults, kids) => { const l = (going[i] ||= []), s = ses(i), o = l.find(r => r.email === me.email); if (s.capacity && used(i) - (o ? o.adults + o.kids : 0) + adults + kids > s.capacity) fail('Not enough spots left.'); if (o) Object.assign(o, {adults, kids}); else l.push({name:me.full_name, address:me.address, email:me.email, adults, kids}); },
  cancel: async i => { going[i] = going[i].filter(r => r.email !== me.email); },
  mySurveys: async () => copy(polls.filter(p => p.by === me.email)),
  saveSurvey: async p => { const o = polls.find(x => x.by === me.email && x.session_id === p.session_id); o ? Object.assign(o, p) : polls.push({...p, by:me.email}); },
  surveys: async i => copy(polls.filter(p => p.session_id === i)),
  gallery: async () => ({locked:false, photos:copy(pics.filter(p => p.status === 'approved' || me && p.status === 'waiting').map(p => ({...p, by:me ? p.by : null, mine:!!me && p.owner === me.email, liked:!!me && p.fans.includes(me.email), likes:p.fans.length, comments:me ? p.comments.map(c => ({...c, mine:c.owner === me.email})) : []})))}),
  photoUrls: async names => Object.fromEntries(names.map(n => [n, files[n.replace(/(-s)?\.jpg$/, '')]])),
  addPhoto: async (big, small, p) => { const i = id('p'); files[i] = await new Promise(ok => { const r = new FileReader(); r.onload = () => ok(r.result); r.readAsDataURL(big); }); pics.unshift({id:i, path:i, owner:me.email, by:short(me.full_name), caption:p.caption, event:evs.find(e => e.id === p.event_id)?.title, status:'waiting', created_at:new Date().toISOString(), fans:[], comments:[]}); },
  like: async (i, on) => { const p = pics.find(p => p.id === i); p.fans = p.fans.filter(x => x !== me.email); if (on) p.fans.push(me.email); },
  comment: async (i, body) => { pics.find(p => p.id === i).comments.push({id:id('c'), by:short(me.full_name), owner:me.email, body, created_at:new Date().toISOString()}); },
  hideComment: async i => { pics.forEach(p => p.comments = p.comments.filter(c => c.id !== i)); },
  removePhoto: async p => { pics.find(x => x.id === p.id).status = 'removed'; }, reviewPhoto: async (p, ok) => { pics.find(x => x.id === p.id).status = ok ? 'approved' : 'declined'; },
  sale: async () => saleState(), saleList: async () => copy(sellers.filter(x => x.status === 'on' && (x.rain_ok || !sale.moved)).map(({id, address, lat, lng, place, directions, opens, closes, categories, keywords, featured, notes, photos}) => ({id, address:address.split(',')[0], lat, lng, place, directions, opens, closes, categories, keywords, featured, notes, photos:photos.map(p => p.path)}))),
  saleSave: async p => { let x = sellers.find(x => x.owner === me.email); if (!x) sellers.push(x = {id:id('h'), owner:me.email, photos:[]}); Object.assign(x, p, {address:me.address, email:me.email, status:'on', keywords:p.keywords, featured:p.featured.filter(Boolean)}); },
  saleCancel: async () => { sellers.splice(sellers.findIndex(x => x.owner === me.email), 1); }, salePhotoUrls: async names => Object.fromEntries(names.map(n => [n, files[n.replace(/(-s)?\.jpg$/, '')]])),
  salePhotoAdd: async big => { const i = id('p'); files[i] = await new Promise(ok => { const r = new FileReader(); r.onload = () => ok(r.result); r.readAsDataURL(big); }); sellers.find(x => x.owner === me.email).photos.push({id:i, path:i}); },
  salePhotoRemove: async p => { sellers.forEach(x => x.photos = x.photos.filter(y => y.id !== p.id)); },
  pickupSave: async p => { let k = pickups.find(k => k.owner === me.email); if (!k) pickups.push(k = {id:id('k'), owner:me.email}); Object.assign(k, p, {address:me.address, selling:sellers.some(x => x.owner === me.email)}); }, pickupCancel: async () => { pickups.splice(pickups.findIndex(k => k.owner === me.email), 1); },
  saleNotify: async e => { if (!notify.some(n => n.email === e)) notify.push({email:e, sent:false}); }, adminNotifyRemove: async e => { notify.splice(notify.findIndex(n => n.email === e), 1); },
  adminSale: async () => copy({sellers, pickups, notify}), adminSaleSet: async p => { Object.assign(sale, p); }, adminSaleHide: async (i, h) => { sellers.find(x => x.id === i).status = h ? 'hidden' : 'on'; }, adminPickedUp: async (i, d) => { pickups.find(k => k.id === i).picked_up = d; },
  attendees: async i => copy(going[i] || []),
  residents: async () => [...users.map(u => ({id:u.email, name:u.full_name, email:u.email, address:u.address, blocked:!!u.blocked, address_ok:null})), ...names.map(([name,address]) => ({id:name, name, email:'sample@example.com', address, blocked:false, address_ok:null}))],
  block: async (i, b) => { const u = users.find(u => u.email === i); if (u) u.blocked = b; }, tempPassword: async () => 'cabin-example',
  saveEvent: async p => { let e = evs.find(e => e.id === p.id); if (!e) evs.push(e = {slug:id('x'), sessions:[]}); Object.assign(e, p, {id:e.id || id('e')}); },
  saveSession: async p => { let s = ses(p.id); if (!s) evs.find(e => e.id === p.event_id).sessions.push(s = {id:id('s')}); Object.assign(s, p, {id:s.id, starts_at:east(p.start), ends_at:p.end ? east(p.end) : null, capacity:+p.capacity || null, max_party:+p.max_party}); },
};
document.getElementById('notice').innerHTML = '<p style="background:#f6e3b4;color:#3a2a10;padding:10px max(5vw,16px)"><b>Private preview.</b> Sample sign-ups only, and nothing you enter is saved. Create a pretend account to try the yard sale sign-up, the RSVP, the survey and the photo gallery. The yard sale homes, sellers and items are made up. You will also see the Organizer page, which residents never see.</p>';
}</script>`;
const html = fs.readFileSync(__dirname + '/index.html', 'utf8').replace(/<script src="https:\/\/cdn\.jsdelivr\.net[^>]*><\/script>\n/, '').replace('<!--PREVIEW-->', () => `<style>${yard('leaflet.css').replace(/url\([^)]*\)/g, 'none')}${yard('sale.css')}</style><script>${yard('leaflet.js')}</script><script>${yard('map-data.js')}</script><script>${yard('sale.js')}</script>` + mock)
  .replace(/src="((?:logo|homes)\.webp)"/g, (_, n) => `src="${uri(n)}"`)
  .replace('src="art/${ART[e.slug] || \'community-event.svg\'}"', () => 'src="${PICS[ART[e.slug] || \'community-event.svg\']}"')
  .replace('const ART =', () => `const PICS = ${JSON.stringify(Object.fromEntries(fs.readdirSync(__dirname + '/art').map(n => [n, uri('art/' + n)])))};\nconst ART =`);
fs.writeFileSync(process.argv[2], html);
