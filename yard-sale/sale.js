// Community yard sale: seller sign-up, donation pickups, shoppers' map. Loaded by index.html only when someone opens the yard sale page.
// index.html passes its own helpers in as C, so accounts, windows, buttons and photos work the same as on the rest of the site.
window.YardSale = (() => {
let C, $, esc, homes = [], pics = {}, map, marks, routeLayer;
let find = '', cats = new Set(), routing = false, picking = false, start = null, order = null, travel = 'walking';

const CATEGORIES = ['Baby gear and maternity items','Baby and toddler clothing','Kids’ clothing','Women’s clothing','Men’s clothing','Shoes and accessories','Toys and games','Books','Furniture','Home decor and kitchenware','Electronics','Tools and garden','Sports and outdoor equipment','Seasonal and holiday items','Crafts and hobby supplies','Plants','Free items'];
const PLACES = {front:'Front yard', rear:'Rear garage or alley', driveway:'Driveway or front garage', other:'Somewhere else'};
const TAKE = ['Clean clothes, shoes and accessories','Toys, games and puzzles with all their pieces','Books','Small kitchen appliances and kitchenware','Small electronics that work','Small home décor'];
const TIPS = ['Start sorting a few weeks early, one room at a time.','Clean your items and test anything electronic.','Put a clear price on everything.','Price to sell, and expect some haggling.','Put your biggest, most eye-catching items out front.','Group similar things together, like toys, tools and kitchen items.','Hang clothes up and label the sizes.','Have small bills and coins ready, and offer a payment app if you use one.','Keep your cash on you and your house locked.','Drop prices or bundle items in the last hour.'];
const OFFICE_PHONE = '301-540-6010', OFFICE_EMAIL = '';   // on-site office, shown when an address isn't on the Cabin Branch list; email stays empty until the office confirms it
const CLUBHOUSE = '22201 Fulmer Avenue';

const day = (d, o = {weekday:'long', month:'long', day:'numeric'}) => d ? C.f(d + 'T16:00Z', o) : '';
const clock = t => { const [h, m] = t.split(':').map(Number); return `${h % 12 || 12}${m ? ':' + String(m).padStart(2,'0') : ''} ${h < 12 ? 'AM' : 'PM'}`; };
const shift = (d, n) => new Date(Date.parse(d + 'T12:00Z') + n * 864e5).toISOString().slice(0, 10);
const early = t => { const [h, m] = t.split(':').map(Number), x = h * 60 + m - 90; return clock(`${Math.floor(x / 60)}:${x % 60}`); };
// what the database sends by itself (db/12_yard_sale_emails.sql); keep the two in step
const mails = s => [['Registration is open', 'When you turn on the full page and open sign-ups'], ['Seller confirmation', 'Right after a home signs up'], ['Pickup confirmation', 'Right after a pickup is requested'],
  ['One-week reminder to sellers', `${day(shift(s.sale_date, -7))}, 9 AM`], ['Two-day reminder to sellers', `${day(shift(s.sale_date, -2))}, 9 AM`], ['Rain notice to sellers and pickup requests', 'When you check “The sale moved to the rain date” and save'],
  ['“We’re on!” to sellers', `Sale day, ${early(s.opens)}`], ['Thank you, with the pickup button', `Sale day, ${clock(s.closes)}`]];
const hours = x => `${clock(x.opens)} to ${clock(x.closes)}`;
const street = a => a.split(',')[0].trim();
const S = () => C.sale();
const HOUSE = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3 2 12h3v8h5v-6h4v6h5v-8h3z"/></svg>';
// homes a shopper added to their route one by one; while there are none, the route takes every home on the map
const pickKey = 'cb-yard-sale-route';
let picks = new Set(); try { picks = new Set(JSON.parse(localStorage.getItem(pickKey) || '[]')); } catch {}
const savePicks = () => { try { localStorage.setItem(pickKey, JSON.stringify([...picks])); } catch {} };
const stops = () => picks.size ? homes.filter(h => picks.has(h.id)) : shown();
const onRoute = id => picks.size ? picks.has(id) : !!order?.includes(id);
function pick(id){
  if (!picks.size && order) picks = new Set(order);   // changing a route made from the whole map
  picks.has(id) ? picks.delete(id) : picks.add(id); savePicks();
  if (order) order = picks.size ? shortest(start, stops()).map(h => h.id) : null;
  paint();
}
const routeButton = id => `<button class="btn ${onRoute(id) ? 'ghost' : ''}" id="r-add" aria-pressed="${onRoute(id)}">${onRoute(id) ? '✓ On my route. Remove it' : 'Add this address to my route'}</button>`;
const routeLink = () => picks.size ? `<button class="lnk" id="r-go">Go to my route (${picks.size} address${picks.size > 1 ? 'es' : ''})</button>` : '';
function goRoute(){ C.dlg.close(); routing = true; routePanel(); $('#ys-route').scrollIntoView({block:'start'}); $('#ys-from').focus({preventScroll:true}); }

// ---------- the map (our own drawing, no outside map service) ----------
const M = window.CB_MAP, [S0, W0] = M.origin, at = (x, y) => [S0 + y * 1e-5, W0 + x * 1e-5];
const shape = r => { let x = r[0], y = r[1]; const o = [at(x, y)]; for (let i = 2; i < r.length; i += 2) { x += r[i]; y += r[i+1]; o.push(at(x, y)); } return o; };
const BOX = [[M.size[0], M.size[1]], [M.size[2], M.size[3]]];
let shapes;
function draw(el, extra = {}){
  shapes ||= {parks:M.parks.map(p => [p[0], shape(p[2])]), water:M.water.map(shape), buildings:M.buildings.map(shape), roads:M.roads.map(r => [r[0], r[1], shape(r[2])]).filter(r => r[2].length > 1)};
  const m = L.map(el, {preferCanvas:true, zoomSnap:.5, minZoom:14, maxZoom:20, maxBounds:L.latLngBounds(BOX).pad(.15), maxBoundsViscosity:1, scrollWheelZoom:false, ...extra});
  m.attributionControl.setPrefix(false).addAttribution('Map data © <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a> contributors, Overture Maps');
  const flat = {interactive:false, stroke:false, fillOpacity:1};
  shapes.parks.forEach(([k, p]) => L.polygon(p, {...flat, fillColor:['#d5e6c6','#e9e2d2','#c3dcb0'][k]}).addTo(m));
  shapes.water.forEach(p => L.polygon(p, {...flat, fillColor:'#b4d5e8'}).addTo(m));
  const lines = shapes.roads.filter(r => r[0] < 9).sort((a, b) => b[0] - a[0]), wide = [];
  for (const pass of [0, 1]) lines.forEach(([k, , p]) => { if (k === 4 && pass) return; const l = L.polyline(p, {interactive:false, color:k === 4 ? '#c9dcb9' : pass ? (k === 0 ? '#f3c891' : '#fff') : '#d3c8ba', dashArray:k === 4 ? '3 4' : null}).addTo(m); wide.push([l, k, pass]); });
  shapes.buildings.forEach(p => L.polygon(p, {...flat, fillColor:'#dfd5c9'}).addTo(m));
  const names = L.layerGroup().addTo(m), label = (p, html, cls) => L.marker(p, {icon:L.divIcon({className:cls, html, iconSize:[0, 0]}), interactive:false, keyboard:false}).addTo(names);
  const paint = () => {
    const z = m.getZoom(), k0 = 2 ** (z - 16);
    wide.forEach(([l, k, pass]) => l.setStyle({weight:Math.max(k === 4 ? 1 : 1.5, [13, 9, 7.5, 3.5, 1][k] * k0) + (k === 4 ? 0 : pass ? 0 : 1.6)}));
  };
  const words = () => {
    names.clearLayers(); const z = m.getZoom(), view = m.getBounds(), taken = [];
    if (z >= 16) shapes.roads.filter(r => r[1] && r[0] < 4 && r[0] > 0 && (r[0] < 3 || z >= 17.5)).map(r => [r[1], r[2], r[2].slice(1).reduce((t, p, i) => t + m.distance(p, r[2][i]), 0)]).sort((a, b) => b[2] - a[2]).forEach(([n, p, len]) => {
      let best = 0, i0 = 0; p.slice(1).forEach((q, i) => { const d = m.distance(q, p[i]); if (d > best) { best = d; i0 = i; } });
      const a = m.latLngToContainerPoint(p[i0]), b = m.latLngToContainerPoint(p[i0 + 1]), c = a.add(b).divideBy(2), w = n.length * 6.5; if (!view.contains(m.containerPointToLatLng(c))) return;
      const span = m.latLngToContainerPoint(p[0]).distanceTo(m.latLngToContainerPoint(p.at(-1)));
      if (span < w * .6 || taken.some(t => t[1] === n ? t[0].distanceTo(c) < 330 : t[0].distanceTo(c) < (t[2] + w) / 2 * .8)) return;
      let r = Math.atan2(b.y - a.y, b.x - a.x) * 180 / Math.PI; if (r > 90) r -= 180; if (r < -90) r += 180;
      taken.push([c, n, w]); label(m.containerPointToLatLng(c), `<span style="--r:${r.toFixed(1)}deg">${esc(n)}</span>`, 'ys-st'); });
    if (z >= 19) for (const h of Object.values(M.homes)) for (let i = 0; i < h.length; i += 3) { const p = at(h[i+1], h[i+2]); if (view.contains(p)) label(p, `<span>${h[i]}</span>`, 'ys-no'); }
  };
  m.on('zoomend', paint).on('moveend', words); m.fitBounds(BOX); paint(); words();
  return m;
}
const SUFFIX = new Set('street st drive dr lane ln court ct road rd avenue ave av circle cir place pl terrace ter parkway pkwy way wy alley aly'.split(' '));
const plain = t => t.toLowerCase().replace(/[^a-z0-9 ]+/g, ' ').split(/\s+/).filter(w => w && !SUFFIX.has(w));
let streets;
function locate(text){
  const g = /^\s*(\d+)\s+(.+)/.exec(street(text || '')); if (!g) return null;
  streets ||= Object.entries(M.homes).map(([n, h]) => [n, plain(n), h]);
  const w = plain(g[2]);
  for (const [n, p, h] of streets) if (p.length && p.every((x, i) => x === w[i])) for (let i = 0; i < h.length; i += 3) if (h[i] === +g[1]) { const [lat, lng] = at(h[i+1], h[i+2]); return {lat, lng, label:`${h[i]} ${n}`}; }
  return null;
}
const inside = (p, ring) => { let c = false; for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) { const [a, b] = ring[i], [d, e] = ring[j]; if ((a > p.lat) !== (d > p.lat) && p.lng < (e - b) * (p.lat - a) / (d - a) + b) c = !c; } return c; };
const pinIcon = (cls, inner) => L.divIcon({className:'ys-home ' + cls, html:inner, iconSize:[34, 34]});
function stop(){ if (map) { const r = map._renderer; if (r) r._clear = r._draw = () => {}; map.remove(); map = null; } /* Leaflet can leave one last redraw waiting */ picking = false; }

// ---------- main page ----------
let trying = false;   // an organizer trying the full page before residents get it
async function page(ctx, sub){
  C = ctx; ({$, esc} = C); stop();
  if (sub && C.me()?.organizer) trying = true;
  if (!S().visible && !(C.me()?.organizer && trying)) return soon();
  if (sub === 'sell') return C.me() ? sellForm() : (home(), C.signInThen(() => C.go('sell')));
  if (sub === 'donate') return C.me() ? donateForm() : (home(), C.signInThen(() => C.go('donate')));
  home();
  if (sub === 'cancel') C.me() ? cancelDialog() : C.signInThen(() => { C.go('cancel'); });
  if (sub === 'cancel-pickup') C.me() ? cancelPickupDialog() : C.signInThen(() => C.go('cancel-pickup'));
  if (sub === 'what-we-take') $('#take').scrollIntoView();
  if (sub === 'map') $('#map-part')?.scrollIntoView();
}
function soon(){
  const s = S(), e = C.event();
  C.main.innerHTML = `<section class="band"><div class="in">${C.me()?.organizer ? `<div class="msg" style="margin:0 0 28px"><p>${s.coming_soon ? 'This is what residents see for now.' : 'Residents can’t see this yet. Turn it on under Organizer, Yard sale.'} Only you can open the full page before then.</p><button class="lnk" id="ys-try">Try the full yard sale page</button></div>` : ''}
   <div class="ys-top"><div><h2 class="ys-soon">COMING SOON</h2><p class="ys-next">${s.over ? 'The next yard sale date will be announced.' : `Next yard sale on <b>${day(s.day, {weekday:'long', month:'long', day:'numeric', year:'numeric'})}</b>`}</p>${e?.tentative && !s.over ? '<p class="muted">This is the planned date and may change.</p>' : ''}
   <p style="margin-top:16px">Sell from your home, donate what you don’t need, or shop sales all over Cabin Branch.</p><div class="acts"><button class="btn" id="ys-tell">Be the first to know when registration opens</button></div></div>${e ? C.pic(e) : ''}</div></div></section>`;
  $('#ys-tell').onclick = notifyDialog;
  if ($('#ys-try')) $('#ys-try').onclick = () => C.go('try');
}
function notifyDialog(){
  C.open(`<h2 id="dt" style="font-size:28px">Be the first to know</h2><p style="margin-top:10px">Enter your email, and we’ll write to you when yard sale registration opens. We won’t use it for anything else.</p><form id="nf"><label for="n-e">Email address</label><input id="n-e" type="email" autocomplete="email" required maxlength="200" value="${esc(C.me()?.email)}"><div id="nm-m" aria-live="polite"></div><div class="acts"><button class="btn" id="n-go">Notify me</button><button type="button" class="btn ghost" data-close>Close</button></div></form>`);
  $('#nf').onsubmit = ev => { ev.preventDefault(); const to = $('#n-e').value.trim(); C.busy($('#n-go'), '#nm-m', async () => { await C.api.saleNotify(to);
    C.open(`<h2 id="dt" style="font-size:28px">You’re on the list</h2><p style="margin-top:10px">We’ll email <b style="overflow-wrap:anywhere">${esc(to)}</b> when registration opens.</p><div class="acts"><button class="btn" data-close>Done</button></div>`); }); };
}
const mapSeen = () => S().map_public || C.me()?.organizer && !S().over;
function home(){
  const s = S(), e = C.event(), m = s.mine, k = s.pickup, why = s.pickup_block, end = s.over;
  const sell = m ? `<div class="ys-card on"><h3>${m.status === 'hidden' ? 'Your listing is taken down' : 'Your home is on the list'}</h3><p>${m.status === 'hidden' ? 'An organizer took it down. ' + C.help : `<b>${esc(street(m.address))}</b><br>${hours(m)}<br>${m.categories.length} kind${m.categories.length > 1 ? 's' : ''} of items, ${m.photos.length} photo${m.photos.length === 1 ? '' : 's'}`}</p><div class="acts">${m.status === 'on' && s.can_sign_up ? '<button class="btn" data-ys="sell">Update my sale</button>' : ''}${m.status === 'on' && !end ? '<button class="btn warn" data-ys="cancel">Remove my house from the yard sale list</button>' : ''}</div></div>`
    : `<div class="ys-card"><h3>Sell from your home</h3><p>${s.can_sign_up ? `Tell us what you’re selling, add photos if you like, and we’ll put your home on the map. Please sign up by <b>${day(s.deadline)}</b>.` : end ? 'This sale is over. Thank you to everybody who took part!' : s.signup_open ? 'Sign-ups are closed for this sale.' : 'Sign-ups open soon.'}</p>${s.can_sign_up ? '<div class="acts"><button class="btn" data-ys="sell">Sign up to sell</button></div>' : end || s.signup_open ? '' : '<div class="acts"><button class="btn" id="ys-tell">Be the first to know when registration opens</button></div>'}</div>`;
  const give = k ? `<div class="ys-card on"><h3>Your donation pickup is scheduled</h3><p><b>${day(s.day)}, 4 to 8 PM</b><br>${esc(street(k.address))}<br>Have everything ready by 4 PM.</p><div class="acts">${why ? '' : '<button class="btn" data-ys="donate">Change details</button>'}${end ? '' : '<button class="btn warn" data-ys="cancel-pickup">Cancel my pickup</button>'}</div></div>`
    : `<div class="ys-card"><h3>Donate what you don’t need</h3><p>A Social Committee volunteer can pick up small items from your home on sale day, between 4 and 8 PM. ${why === 'full' ? '<b>Our volunteers are fully booked, so we can’t take more requests.</b>' : why === 'sale_day' ? `You’re selling, so you can request your pickup here on sale day, until ${clock(s.seller_pickup_until)}.` : why ? s.signup_open || end ? 'Pickup requests are closed.' : 'Requests open soon.' : m ? `Sellers can request until ${clock(s.seller_pickup_until)} on sale day.` : `Please request by <b>${day(s.deadline)}</b>.`}</p><div class="acts">${why ? '' : '<button class="btn" data-ys="donate">Request a donation pickup</button>'}<button class="btn ghost" data-ys="what-we-take">See what we can pick up</button></div></div>`;
  const cards = `<div class="ys-cards">${sell}${give}${mapSeen() ? '' : `<div class="ys-card"><h3>Just want to shop?</h3><p>${end ? 'We hope you found something you love.' : 'The map goes up a few days before the sale, so you can see who’s selling what and plan your route.'}${s.homes && !end ? ` <b>${s.homes} home${s.homes === 1 ? ' has' : 's have'} signed up so far.</b>` : ''}</p></div>`}</div>`;
  C.main.innerHTML = `<section class="band"><div class="in">
   ${!s.visible ? `<div class="msg" style="margin:0 0 20px"><p>Only you can see this full page. Everything works, so you can try it. Turn it on for residents under Organizer, Yard sale.</p><button class="lnk" id="ys-back">See what residents see now</button></div>` : ''}
   ${s.moved && !end ? `<p class="msg err" style="margin:0 0 20px">The sale has moved to ${day(s.rain_date)}, at the same hours. Donation pickups move too.</p>` : ''}${s.note ? `<p class="msg" style="margin:0 0 20px">${esc(s.note)}</p>` : ''}
   <div class="ys-top"><div><h2>${esc(e?.title || 'Community Yard Sale')}</h2><p class="sub">Shop yard sales at homes all over Cabin Branch.</p><dl><div><dt>When</dt><dd>${day(s.day)}, ${hours(s)}</dd></div>${s.rain_date && !s.moved ? `<div><dt>Rain date</dt><dd>${day(s.rain_date)}</dd></div>` : ''}<div><dt>Where</dt><dd>At residents’ homes</dd></div></dl>${e?.tentative ? '<p class="muted" style="margin-top:8px">This is the planned date and may change.</p>' : ''}</div>${e ? C.pic(e) : ''}</div>
   ${mapSeen() && s.map_public ? '' : cards}</div></section>
   ${mapSeen() ? mapPart() : ''}${mapSeen() && s.map_public ? `<section class="band"><div class="in"><h2>Selling or donating?</h2>${cards}</div></section>` : ''}
   <section class="band alt" id="take"><div class="in ys-cols"><div><h2>What we can pick up</h2><p class="sub">Donations go to ${esc(s.charity || 'a local charity')} in the name of the Cabin Branch community.</p><ul>${TAKE.map(x => `<li>${x}</li>`).join('')}</ul><p style="margin-top:14px">Two bags or small boxes per home, clean and working. If it’s not on this list, we can’t pick it up. That includes bulky items such as mattresses and chairs.</p></div>
    <div><h2>Tips for a great sale</h2><ol>${TIPS.map(x => `<li>${x}</li>`).join('')}</ol></div></div></section>`;
  C.main.querySelectorAll('[data-ys]').forEach(b => b.onclick = () => C.go(b.dataset.ys));
  if ($('#ys-tell')) $('#ys-tell').onclick = notifyDialog;
  if ($('#ys-back')) $('#ys-back').onclick = () => { trying = false; C.go(''); };
  if (mapSeen()) startMap();
}

// ---------- shoppers' map ----------
function mapPart(){
  return `<section class="band alt" id="map-part"><div class="in" style="max-width:1400px"><h2>Yard sale map</h2>${S().map_public ? '<p class="sub">Tap a home to see what’s for sale.</p>' : `<p class="sub">Only you can see this map for now. Shoppers see it once it’s turned on.</p>`}
   <div class="ys-tools"><div><label for="ys-q">Search for an item</label><input id="ys-q" type="search" placeholder="bike, crib, LEGO" value="${esc(find)}"></div><button class="btn" id="ys-r">Build my route</button></div>
   <div class="ys-filter" id="ys-cats" role="group" aria-label="Show only"></div><div id="ys-route"></div>
   <div class="ys-duo"><div class="ys-map" id="ys-map" role="region" aria-label="Map of the yard sales"></div><div class="ys-side" id="ys-side" aria-live="polite"><p style="padding:16px 0">Loading the homes…</p></div></div>
   <div id="ys-pics"></div></div></section>`;
}
async function startMap(){
  map = draw($('#ys-map')); marks = L.layerGroup().addTo(map); routeLayer = L.layerGroup().addTo(map);
  const mine = map;
  map.on('click', ev => { if (!picking) return; picking = false; $('#ys-map').classList.remove('picking'); start = {lat:ev.latlng.lat, lng:ev.latlng.lng, label:'The spot you picked'}; build(); });
  $('#ys-q').oninput = ev => { find = ev.target.value; order = null; paint(); };
  $('#ys-r').onclick = () => { routing = true; routePanel(); $('#ys-from').focus(); };
  try { homes = await C.api.saleList(); const need = homes.flatMap(h => h.photos.map(p => p + '-s.jpg')).filter(n => !pics[n]); if (need.length) Object.assign(pics, await C.api.salePhotoUrls(need)); }
  catch(e){ if (map === mine) $('#ys-side').innerHTML = `<p class="msg err">The homes could not load. ${esc(C.err(e))}</p>`; return; }
  if (map !== mine) return;
  picks = new Set([...picks].filter(id => homes.some(h => h.id === id)));
  if (order && (order.length !== stops().length || order.some(id => !homes.some(h => h.id === id)))) order = null;   // the list changed since the route was built
  if (homes.length) map.fitBounds(L.latLngBounds(homes.map(h => [h.lat, h.lng])).pad(.12), {maxZoom:17.5});
  paint();
}
const hay = h => [...h.categories, ...h.keywords, ...h.featured, h.notes, h.address].join(' ').toLowerCase().replace(/’/g, "'");
const shown = () => { const w = find.toLowerCase().replace(/’/g, "'").split(/\s+/).filter(Boolean).map(x => x.length > 3 ? x.replace(/s$/, '') : x); return homes.filter(h => (!cats.size || h.categories.some(c => cats.has(c))) && w.every(x => hay(h).includes(x))); };
function paint(){
  if (!map) return; const list = order ? stops() : shown(), all = CATEGORIES.concat([...new Set(homes.flatMap(h => h.categories))].filter(c => !CATEGORIES.includes(c))).filter(c => homes.some(h => h.categories.includes(c)));
  $('#ys-r').textContent = `Build my route${picks.size ? ` (${picks.size})` : ''}`;
  $('#ys-cats').innerHTML = all.map(c => `<button type="button" aria-pressed="${cats.has(c)}">${esc(c)}</button>`).join('');
  [...$('#ys-cats').children].forEach((b, i) => b.onclick = () => { const x = $('#ys-cats').scrollLeft; cats.has(all[i]) ? cats.delete(all[i]) : cats.add(all[i]); order = null; paint(); $('#ys-cats').scrollLeft = x; $('#ys-cats').children[i].focus({preventScroll:true}); });
  const seq = order ? order.map(id => homes.find(h => h.id === id)) : list;
  marks.clearLayers(); routeLayer.clearLayers();
  list.forEach(h => { for (const p of shapes.buildings) if (inside(h, p)) { L.polygon(p, {interactive:false, stroke:false, fillColor:'#8a251b', fillOpacity:.45}).addTo(marks); break; } });
  list.forEach(h => { const n = order ? order.indexOf(h.id) + 1 : 0; L.marker([h.lat, h.lng], {icon:pinIcon(!order && picks.has(h.id) ? 'picked' : '', n ? `<i>${n}</i>` : HOUSE), title:h.address, alt:`${h.address}${n ? ', stop ' + n : ''}`, riseOnHover:true}).addTo(marks).on('click', () => { if (!picking) house(h.id); }); });
  if (order) { L.polyline([[start.lat, start.lng], ...seq.map(h => [h.lat, h.lng])], {color:'#1d6b3a', weight:4, dashArray:'2 9', interactive:false}).addTo(routeLayer); L.marker([start.lat, start.lng], {icon:pinIcon('start', '<i>GO</i>'), title:'Your start', alt:'Your start'}).addTo(routeLayer); }
  $('#ys-side').innerHTML = !homes.length ? '<p style="padding:16px 0">No homes have signed up yet.</p>' : !list.length ? `<p style="padding:16px 0">No homes match. Try another word or filter.</p><button class="btn ghost" id="ys-clear">Show all homes</button>`
    : `<p style="padding:14px 0 6px" class="muted">${order ? `Your route, ${seq.length} stop${seq.length > 1 ? 's' : ''}` : `${list.length} home${list.length > 1 ? 's' : ''}`}</p><ul class="ys-list">${seq.map((h, i) => `<li>${order ? `<span class="ys-num">${i + 1}</span>` : '<span></span>'}<button class="go" data-home="${h.id}"><b>${esc(h.address)}</b><small>${hours(h)}. ${esc(h.featured.concat(h.categories).slice(0, 4).join(', '))}</small></button><button class="ys-add" data-pick="${h.id}" aria-pressed="${onRoute(h.id)}" aria-label="${esc(h.address)}: ${onRoute(h.id) ? 'on my route, remove it' : 'add to my route'}">${onRoute(h.id) ? '✓ On route' : '+ Route'}</button></li>`).join('')}</ul>`;
  if ($('#ys-clear')) $('#ys-clear').onclick = () => { find = ''; $('#ys-q').value = ''; cats.clear(); paint(); };
  const album = (picks.size ? shown() : seq).filter(h => h.photos.some(p => pics[p + '-s.jpg']));
  $('#ys-pics').innerHTML = album.length ? `<h3 style="margin:32px 0 14px">Photos from the sellers</h3><div class="pics">${album.map(h => { const n = h.photos.filter(p => pics[p + '-s.jpg']); return `<button type="button" class="pic" data-album="${h.id}"><img src="${esc(pics[n[0] + '-s.jpg'])}" alt="Items for sale at ${esc(h.address)}" loading="lazy"><span class="pt"><b>${esc(h.address)}</b><small>${n.length} photo${n.length > 1 ? 's' : ''}. ${esc(h.featured[0] || h.categories[0])}</small></span></button>`; }).join('')}</div>` : '';
  const box = $('#map-part');
  box.querySelectorAll('[data-home]').forEach(b => b.onclick = () => house(b.dataset.home));
  box.querySelectorAll('[data-album]').forEach(b => b.onclick = () => viewer(album, b.dataset.album));
  box.querySelectorAll('[data-pick]').forEach(b => b.onclick = () => { const id = b.dataset.pick; pick(id); box.querySelector(`[data-pick="${id}"]`)?.focus({preventScroll:true}); });
  if (routing) routePanel();
}
const mapsTo = a => a + ', Clarksburg, MD 20871';
// every home's photos in one row: swiping past a home's last photo goes on to the next address
function viewer(album, id){
  const all = album.flatMap(h => h.photos.filter(p => pics[p + '-s.jpg']).map((p, i, l) => ({h, p, i, n:l.length}))); let now = -1;
  C.open(`<div aria-live="polite"><h2 id="dt" style="font-size:28px"></h2><p class="muted" id="v-n"></p></div><div class="ys-strip" id="v-s" tabindex="0" role="group" aria-label="Photos. Swipe or use the arrow keys.">${all.map(x => `<img src="${esc(pics[x.p + '.jpg'] || pics[x.p + '-s.jpg'])}" alt="Items for sale at ${esc(x.h.address)}, photo ${x.i + 1}" loading="lazy">`).join('')}</div>
   <div class="ys-turn"><button class="btn ghost" id="v-b"></button><button class="btn ghost" id="v-f"></button></div><div class="acts"><span id="v-r"></span><button class="btn ghost" id="v-h">See what this home is selling</button><button class="btn ghost" data-close>Close</button></div><div id="v-g" aria-live="polite"></div>`, 'wide');
  const strip = $('#v-s'), to = (i, how) => strip.scrollTo({left:i * strip.clientWidth, behavior:how});
  const turn = d => { const i = Math.min(all.length - 1, Math.max(0, now + d)); show(i); to(i, matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth'); };
  const route = () => { const id = all[now].h.id; $('#v-r').innerHTML = routeButton(id); $('#v-g').innerHTML = routeLink(); $('#r-add').onclick = () => { pick(id); route(); $('#r-add').focus({preventScroll:true}); }; if ($('#r-go')) $('#r-go').onclick = goRoute; };
  let moving = 0;   // while a button's own scroll runs, in-between positions don't count
  async function show(i){
    if (i === now) return; now = i; const x = all[i], next = all[i + 1], prev = all[i - 1];
    $('#dt').textContent = x.h.address; $('#v-n').textContent = `Photo ${x.i + 1} of ${x.n}`;
    $('#v-b').textContent = prev && prev.h !== x.h ? '‹ Previous address' : '‹ Previous'; $('#v-f').textContent = next && next.h !== x.h ? 'Next address ›' : 'Next ›'; $('#v-b').disabled = !prev; $('#v-f').disabled = !next; route();
    const near = [i, i + 1, i - 1].filter(k => all[k]), need = near.map(k => all[k].p + '.jpg').filter(n => !pics[n]);
    try { if (need.length) Object.assign(pics, await C.api.salePhotoUrls(need)); } catch { return; }   // the small photos are already showing
    near.forEach(k => { const u = pics[all[k].p + '.jpg'], im = strip.children[k]; if (!u || im.dataset.big) return; im.dataset.big = 1; const n = new Image(); n.onload = () => { im.src = u; }; n.src = u; });
  }
  strip.onscroll = () => { if (Date.now() > moving && strip.isConnected && strip.clientWidth) show(Math.min(all.length - 1, Math.max(0, Math.round(strip.scrollLeft / strip.clientWidth)))); };
  strip.onscrollend = () => { moving = 0; strip.onscroll?.(); };
  $('#v-b').onclick = () => { moving = Date.now() + 700; turn(-1); }; $('#v-f').onclick = () => { moving = Date.now() + 700; turn(1); };
  strip.onkeydown = ev => { const d = {ArrowLeft:-1, ArrowRight:1}[ev.key]; if (d) { ev.preventDefault(); moving = Date.now() + 700; turn(d); } };
  $('#v-h').onclick = () => house(all[now].h.id);
  const first = all.findIndex(x => x.h.id === id); show(first); to(first, 'instant'); strip.focus({preventScroll:true});
}
async function house(id){
  const h = homes.find(x => x.id === id); if (!h) return;
  C.open(`<h2 id="dt" style="font-size:30px">${esc(h.address)}</h2><p style="margin-top:8px"><b>${hours(h)}</b><br>${esc(PLACES[h.place])}${h.directions ? '. ' + esc(h.directions) : ''}</p>
   ${h.photos.length ? `<div class="ys-shots">${h.photos.map((p, i) => `<img data-p="${esc(p)}" src="${esc(pics[p + '.jpg'] || pics[p + '-s.jpg'])}" alt="Items for sale, photo ${i + 1}">`).join('')}</div>` : ''}
   ${h.featured.length ? `<h3 style="margin:20px 0 4px;font-size:21px">Featured</h3><p>${h.featured.map(esc).join('<br>')}</p>` : ''}<h3 style="margin:20px 0 0;font-size:21px">For sale</h3><p>${h.categories.map(c => `<span class="tag" style="margin-top:8px">${esc(c)}</span>`).join('')}</p>${h.keywords.length ? `<p style="margin-top:10px">Also: ${h.keywords.map(esc).join(', ')}</p>` : ''}
   ${h.notes ? `<p style="margin-top:14px;white-space:pre-line">${esc(h.notes)}</p>` : ''}
   <div class="acts">${routeButton(id)}<a class="btn ghost" target="_blank" rel="noopener" href="https://www.google.com/maps/dir/?${esc(new URLSearchParams({api:1, destination:mapsTo(h.address)}))}">Directions</a><button class="btn ghost" data-close>Close</button></div>${routeLink()}`, 'wide');
  $('#r-add').onclick = () => { pick(id); house(id); $('#r-add').focus(); }; if ($('#r-go')) $('#r-go').onclick = goRoute;
  const big = h.photos.map(p => p + '.jpg').filter(n => !pics[n]);
  if (big.length) try { Object.assign(pics, await C.api.salePhotoUrls(big)); C.dlg.querySelectorAll('[data-p]').forEach(im => { const u = pics[im.dataset.p + '.jpg'], n = new Image(); n.onload = () => { im.src = u; }; if (u) n.src = u; }); } catch {}
}

// ---------- route ----------
function shortest(from, list){
  const k = Math.cos(from.lat * Math.PI / 180), d = (a, b) => Math.hypot(a.lat - b.lat, (a.lng - b.lng) * k), left = [...list], out = [from];
  while (left.length) { let b = 0; left.forEach((h, i) => { if (d(out.at(-1), h) < d(out.at(-1), left[b])) b = i; }); out.push(left.splice(b, 1)[0]); }
  for (let again = true, n = 0; again && n < 60; n++) { again = false;   // untangle crossings: turn a stretch around whenever that makes the trip shorter
    for (let i = 1; i < out.length - 1; i++) for (let j = i + 1; j < out.length; j++) { const e = out[j + 1], was = d(out[i-1], out[i]) + (e ? d(out[j], e) : 0), now = d(out[i-1], out[j]) + (e ? d(out[i], e) : 0); if (now < was - 1e-12) { out.splice(i, j - i + 1, ...out.slice(i, j + 1).reverse()); again = true; } } }
  return out.slice(1);
}
function build(){
  const list = stops(); if (!list.length) return routePanel('No homes to visit. Clear your search or filters first.');
  order = shortest(start, list).map(h => h.id); paint();
  map.fitBounds(L.latLngBounds([[start.lat, start.lng], ...list.map(h => [h.lat, h.lng])]).pad(.12), {maxZoom:18});
}
function legs(){   // Google Maps takes ten stops at a time
  const at = order.map(id => mapsTo(homes.find(h => h.id === id).address)), out = [];
  for (let i = 0; i < at.length; i += 10) { const part = at.slice(i, i + 10); out.push([i + 1, i + part.length, 'https://www.google.com/maps/dir/?' + new URLSearchParams({api:1, origin:i ? at[i-1] : `${start.lat.toFixed(6)},${start.lng.toFixed(6)}`, destination:part.at(-1), ...(part.length > 1 ? {waypoints:part.slice(0, -1).join('|')} : {}), travelmode:travel})]); }
  return out;
}
function routePanel(bad){
  const n = stops().length, was = $('#ys-from')?.value ?? (start?.typed || '');
  $('#ys-route').innerHTML = `<div class="ys-route"><h3 style="font-size:22px">Build my route</h3><p style="margin-top:4px">${picks.size ? `We’ll put the ${n === 1 ? 'address' : `${n} addresses`} you added in a good order. Add more from the list, the photos or any home on the map.` : `We’ll put the ${n} home${n === 1 ? '' : 's'} on the map now in a good order. To visit fewer, tap “+ Route” on the homes you like, or search and filter first.`}</p>${picks.size ? `<div class="ys-picks" role="group" aria-label="Addresses on my route">${stops().map(h => `<button type="button" data-drop="${h.id}" aria-label="Remove ${esc(h.address)} from my route">${esc(h.address)} <span aria-hidden="true">✕</span></button>`).join('')}</div>` : ''}
   <form id="ys-rf"><div class="two"><div><label for="ys-from">Starting address in Cabin Branch</label><input id="ys-from" placeholder="House number and street" value="${esc(was)}"></div><div><label for="ys-by">Getting around by</label><select id="ys-by"><option value="walking">Walking</option><option value="driving" ${travel === 'driving' ? 'selected' : ''}>Driving</option></select></div></div>
   <div class="acts"><button class="btn">Start here</button><button type="button" class="btn ghost" id="ys-gps">Use my location</button><button type="button" class="btn ghost" id="ys-club">Start at the Clubhouse</button><button type="button" class="btn ghost" id="ys-tap">Pick on the map</button></div></form><div id="ys-rm" aria-live="polite">${bad ? `<p class="msg err">${esc(bad)}</p>` : ''}</div>
   ${order ? `<p class="msg" style="background:#fff">Starting from ${esc(start.label)}. The green line shows the order of the stops. For street-by-street directions, open Google Maps:</p><div class="acts" style="margin-top:12px">${legs().map(([a, b, u]) => `<a class="btn" target="_blank" rel="noopener" href="${esc(u)}">${order.length <= 10 ? 'Open in Google Maps' : a === b ? `Stop ${a}` : `Stops ${a} to ${b}`}</a>`).join('')}<button class="btn ghost" id="ys-end">Clear route</button></div>` : ''}</div>`;
  const no = t => C.say('#ys-rm', t);
  $('#ys-route').querySelectorAll('[data-drop]').forEach(b => b.onclick = () => { pick(b.dataset.drop); routePanel(); $('#ys-from').focus({preventScroll:true}); });
  $('#ys-by').onchange = ev => { travel = ev.target.value; if (order) routePanel(); };
  $('#ys-rf').onsubmit = ev => { ev.preventDefault(); const v = $('#ys-from').value, p = locate(v); if (!p) return no(v.trim() ? 'We can’t find that address in Cabin Branch. Check it, or use one of the other buttons.' : 'Please enter your starting address, or use one of the other buttons.'); start = {...p, typed:v}; build(); };
  $('#ys-club').onclick = () => { start = {...locate(CLUBHOUSE), label:'the Clubhouse'}; build(); };
  $('#ys-tap').onclick = () => { picking = true; $('#ys-map').classList.add('picking'); C.say('#ys-rm', 'Now tap the map where you’ll start.', 1); $('#ys-map').scrollIntoView({block:'center'}); };
  $('#ys-gps').onclick = () => { if (!navigator.geolocation) return no('Your device can’t share its location here.'); C.say('#ys-rm', 'Finding you…', 1);
    navigator.geolocation.getCurrentPosition(p => { if (!map) return; start = {lat:p.coords.latitude, lng:p.coords.longitude, label:'your location'}; build(); }, () => $('#ys-rm') && no('We couldn’t get your location. Allow it in your browser, or enter an address.'), {timeout:12000, enableHighAccuracy:true}); };
  if ($('#ys-end')) $('#ys-end').onclick = () => { order = null; routing = false; picks.clear(); savePicks(); $('#ys-route').innerHTML = ''; paint(); };
}

// ---------- seller sign-up ----------
const box = (id, l, on, req) => `<label class="ck"><input type="checkbox" id="${id}" ${on ? 'checked' : ''} ${req ? 'required' : ''}><span>${l}</span></label>`;
const radios = (n, opts, v) => `<div class="opts">${opts.map(([k, l]) => `<label><input type="radio" name="${n}" value="${k}" ${String(v) === String(k) ? 'checked' : ''} required><span>${l}</span></label>`).join('')}</div>`;
const val = n => C.main.querySelector(`[name=${n}]:checked`)?.value;
function halfHours(a, b, v){ const mins = t => t.split(':')[0] * 60 + +t.split(':')[1], out = []; for (let m = mins(a); m <= mins(b); m += 30) { const t = `${String(m / 60 | 0).padStart(2,'0')}:${String(m % 60).padStart(2,'0')}`; out.push(`<option value="${t}" ${v.slice(0, 5) === t ? 'selected' : ''}>${clock(t)}</option>`); } return out.join(''); }
const accountAddress = () => `<p style="margin-top:12px"><b>${esc(C.me().address)}</b></p><p class="hint">This is the address on your account. Is it wrong? ${C.help}</p>`;
function sellForm(){
  const s = S(), me = C.me(), m = s.mine, old = m?.photos || [], gone = new Set(), sent = new Set(); if (!s.can_sign_up || m?.status === 'hidden') return home();
  const spot = m && {lat:m.lat, lng:m.lng} || locate(me.address), custom = m && (m.opens !== s.opens || m.closes !== s.closes); let pin = spot && {lat:spot.lat, lng:spot.lng};
  C.main.innerHTML = `<section class="band"><div class="in ys-form"><h2>${m ? 'Update my sale' : 'Sign up to sell'}</h2><p class="sub">${day(s.sale_date)}, ${hours(s)}.${s.rain_date ? ` Rain date: ${day(s.rain_date)}. Please keep both days free.` : ''} You can change your listing until ${day(s.deadline)}.</p>
  <form id="yf"><h3>About you</h3><p class="hint">Only the organizers see this part.</p><label for="y-n">Full name</label><input id="y-n" autocomplete="name" required maxlength="100" value="${esc(m?.full_name || me.full_name)}">
   <label for="y-p">Mobile phone number</label><input id="y-p" type="tel" autocomplete="tel" required maxlength="30" value="${esc(m?.phone)}"><fieldset><legend>Best way to contact you</legend>${radios('contact', [['text','Text'],['call','Call'],['email','Email']], m?.contact)}</fieldset>
   <h3>Your sale</h3>${accountAddress()}<p style="margin-top:14px"><b>Your spot on the map</b></p><p class="hint" id="y-h">${spot ? 'Is the pin on your home? If not, tap the right spot, or drag the pin.' : 'We couldn’t find your home on our map. Please zoom in and tap where it is.'}</p><div class="ys-map pin" id="y-map" role="region" aria-label="Mark your home"></div>
   <fieldset><legend>Where will shoppers find your sale?</legend>${radios('place', Object.entries(PLACES), m?.place)}</fieldset><label for="y-d">Directions, if it’s in a rear alley or hard to see (optional)</label><input id="y-d" maxlength="200" value="${esc(m?.directions)}" placeholder="Enter the alley from Skimmer Street">
   <fieldset><legend>What hours will your sale be open?</legend>${radios('full', [['1', 'Full event, ' + hours(s)], ['0','Different hours']], m ? custom ? 0 : 1 : '')}</fieldset><div class="two" id="y-hrs" ${custom ? '' : 'hidden'}><div><label for="y-a">Opens</label><select id="y-a">${halfHours(s.opens, s.closes, m?.opens || s.opens)}</select></div><div><label for="y-b">Closes</label><select id="y-b">${halfHours(s.opens, s.closes, m?.closes || s.closes)}</select></div></div>
   ${s.rain_date ? `<fieldset><legend>If the sale moves to ${day(s.rain_date)}, can you still take part?</legend>${radios('rain', [['true','Yes'],['false','No']], m?.rain_ok)}</fieldset><p class="hint">If you choose no, your home comes off the map if the sale moves.</p>` : ''}
   <h3>What you’re selling</h3><fieldset style="margin-top:12px"><legend>Choose all that apply</legend><div class="ys-checks">${CATEGORIES.map((c, i) => box('y-c' + i, c, m?.categories.includes(c))).join('')}</div></fieldset>
   <label for="y-k">Up to five specific items, separated by commas (optional)</label><input id="y-k" maxlength="300" value="${esc(m?.keywords.join(', '))}" placeholder="stroller, LEGO, patio set, power tools"><p class="hint">Shoppers can search for these words.</p>
   <fieldset><legend>Up to three special or larger items (optional)</legend>${[0,1,2].map(i => `<input id="y-f${i}" aria-label="Featured item ${i + 1}" maxlength="120" style="margin-top:8px" value="${esc(m?.featured[i])}">`).join('')}</fieldset>
   <label for="y-t">Notes for shoppers (optional)</label><textarea id="y-t" rows="3" maxlength="400" placeholder="Special pricing, large-item pickup">${esc(m?.notes)}</textarea><p class="hint">Everyone can read this, so please leave out phone numbers and other personal details.</p>
   <h3>Photos (optional)</h3><p class="hint">Up to three photos of your items. Please don’t include people, license plates, house numbers or documents.</p><div class="ys-ph">${old.map(p => `<div data-old="${p.id}"><img src="" alt="Your photo"><button type="button" class="lnk">Remove</button></div>`).join('')}</div><input id="y-ph" type="file" aria-label="Add photos" accept="image/jpeg,image/png,image/webp" multiple style="margin-top:12px">
   <h3>Before you ${m ? 'save' : 'sign up'}</h3>${box('y-g', 'I might want unsold items picked up for donation. (We’ll ask again on sale day.)', m?.donate_maybe)}
   ${box('y-ok', '<b>I agree.</b> My address, sale hours, items, notes and photos can be shown on the public yard sale map and in event announcements, including outside the neighborhood. My name, email and phone number won’t be shown. I’m responsible for my items, prices, sales and property, and for cleaning up afterward, including any trash and unsold items. I’ll keep my items on my property and the sidewalks and streets clear, sell only personal household items, and update or cancel my listing here if my plans change.', false, true)}
   <div id="ym" aria-live="polite"></div><div class="acts"><button class="btn" id="ys-go">${m ? 'Save changes' : 'Sign up my home'}</button><button type="button" class="btn ghost" id="y-x">Back</button></div></form></div></section>`;
  scrollTo(0, 0);
  map = draw($('#y-map')); let mk;
  const put = p => { pin = {lat:p.lat, lng:p.lng}; if (mk) mk.setLatLng(p); else { mk = L.marker(p, {draggable:true, icon:pinIcon('', HOUSE), title:'Your home', alt:'Your home'}).addTo(map); mk.on('dragend', () => { pin = {...mk.getLatLng()}; }); } };
  if (pin) { put(pin); map.setView(pin, 19, {animate:false}); } map.on('click', ev => put(ev.latlng));
  C.main.querySelectorAll('[name=full]').forEach(r => r.onchange = () => { $('#y-hrs').hidden = val('full') === '1'; });
  if (old.length) C.api.salePhotoUrls(old.map(p => p.path + '-s.jpg')).then(u => { old.forEach(p => { const im = C.main.querySelector(`[data-old="${p.id}"] img`); if (im) im.src = u[p.path + '-s.jpg'] || ''; }); }).catch(() => {});
  C.main.querySelectorAll('[data-old]').forEach(d => d.querySelector('button').onclick = () => { gone.add(d.dataset.old); d.remove(); });
  $('#y-x').onclick = () => C.go('');
  $('#yf').onsubmit = ev => { ev.preventDefault(); C.busy($('#ys-go'), '#ym', async () => {
    const files = [...$('#y-ph').files], chosen = CATEGORIES.filter((c, i) => $('#y-c' + i).checked), full = val('full') === '1';
    if (!pin) throw new Error('Please mark your home on the map.');
    if (!chosen.length) throw new Error('Please choose at least one kind of item.');
    if (old.length - gone.size + files.length > 3) throw new Error('You can show up to 3 photos. Please remove some first.');
    const words = $('#y-k').value.split(',').map(x => x.trim()).filter(Boolean); if (words.length > 5) throw new Error('Please list up to five specific items.');
    try { await C.api.saleSave({full_name:$('#y-n').value, phone:$('#y-p').value, contact:val('contact'), lat:pin.lat, lng:pin.lng, place:val('place'), directions:$('#y-d').value, opens:full ? s.opens : $('#y-a').value, closes:full ? s.closes : $('#y-b').value, rain_ok:val('rain') !== 'false', categories:chosen, keywords:words, featured:[0,1,2].map(i => $('#y-f' + i).value), notes:$('#y-t').value, donate_maybe:$('#y-g').checked, agreed:$('#y-ok').checked}); }
    catch(e){ if (e.message === 'ADDRESS_NOT_FOUND') return notOurs(); throw e; }
    try {
      for (const p of old) if (gone.has(p.id) && !sent.has(p.id)) { await C.api.salePhotoRemove(p); sent.add(p.id); }
      for (const [i, file] of files.entries()) { if (sent.has(file)) continue; C.say('#ym', `Sending photo ${i + 1} of ${files.length}…`, 1); const [big, small] = await C.shrink(file); await C.api.salePhotoAdd(big, small); sent.add(file); }
    } catch(e){ throw new Error('Your listing is saved, but a photo didn’t go through. ' + C.err(e) + ' You can try again now.'); }
    await C.reload(); C.go(''); m ? C.open(`<h2 id="dt" style="font-size:30px">Your changes are saved</h2><div class="acts"><button class="btn" data-close>Done</button></div>`) : thanks();
  }).then(() => { if ($('#ys-go')) $('#ys-go').disabled = false; }); };
}
function notOurs(){
  C.open(`<h2 id="dt" style="font-size:28px">We don’t have this address</h2><p style="margin-top:12px">Sorry, we don’t have this address as part of the Cabin Branch HOA community. If this is a mistake, please call ${OFFICE_EMAIL ? 'or email ' : ''}the office.</p><p style="margin-top:12px">On-site office: <a style="color:var(--red)" href="tel:${OFFICE_PHONE}">${OFFICE_PHONE}</a>${OFFICE_EMAIL ? `<br><a style="color:var(--red)" href="mailto:${OFFICE_EMAIL}">${OFFICE_EMAIL}</a>` : ''}</p><div class="acts"><button class="btn" data-close>Close</button></div>`);
}
function thanks(){
  const s = S(), m = s.mine, u = location.href.split('#')[0] + '#yard-sale', t = `Cabin Branch Community Yard Sale, ${day(s.day)}, ${hours(s)}`; if (!m) return;
  C.open(`<h2 id="dt" style="font-size:30px">You’re signed up to sell</h2><p style="margin-top:10px">Thank you! Your home is on our list of sellers.</p><dl style="margin-top:14px"><div><dt>Date</dt><dd>${day(s.sale_date)}</dd></div>${s.rain_date ? `<div><dt>Rain date</dt><dd>${day(s.rain_date)}. Please keep both days free.</dd></div>` : ''}<div><dt>Hours</dt><dd>${hours(m)}</dd></div><div><dt>Address</dt><dd>${esc(street(m.address))}</dd></div></dl>
   <h3 style="margin-top:20px;font-size:21px">What happens next</h3><p style="margin-top:6px">Your address, items and photos will appear on the map a few days before the sale. You can update or remove your listing on this page. The site doesn’t send emails yet, so please add the date to your calendar.</p>
   <h3 style="margin-top:20px;font-size:21px">Donating what doesn’t sell</h3><p style="margin-top:6px">On sale day, come back to this page by ${clock(s.seller_pickup_until)} to request a pickup between 4 and 8 PM. You must be home and help load your donations into the volunteer’s vehicle.</p>
   ${s.visible ? `<h3 style="margin-top:20px;font-size:21px">Help us spread the word</h3><div class="acts" style="margin-top:10px"><a class="btn ghost" target="_blank" rel="noopener" href="https://www.facebook.com/sharer/sharer.php?${esc(new URLSearchParams({u}))}">Facebook</a><a class="btn ghost" target="_blank" rel="noopener" href="https://twitter.com/intent/tweet?${esc(new URLSearchParams({text:t, url:u}))}">X</a><button class="btn ghost" id="y-cp">Copy the link</button></div><div id="y-cm" aria-live="polite"></div>` : ''}
   <div class="acts"><button class="btn" data-close>Done</button></div>`, 'wide');
  if ($('#y-cp')) $('#y-cp').onclick = async () => { try { await navigator.clipboard.writeText(`${t}\n${u}`); C.say('#y-cm', 'Copied. You can paste it into Instagram, a text or an email.', 1); } catch { C.say('#y-cm', u, 1); } };
}
function cancelDialog(){
  const m = S().mine; if (!m || m.status !== 'on') return C.open('<h2 id="dt" style="font-size:28px">Your home isn’t on the list</h2><p style="margin-top:10px">There’s nothing to remove for this account.</p><div class="acts"><button class="btn" data-close>Close</button></div>');
  C.open(`<h2 id="dt" style="font-size:28px">Are you sure?</h2><p style="margin-top:10px">We’ll take <b>${esc(street(m.address))}</b> off the yard sale list and the map right away, and delete your photos.</p><div id="cm" aria-live="polite"></div><div class="acts"><button class="btn" id="c-y">Yes, remove my house</button><button class="btn ghost" data-close>Keep my sale</button></div>`);
  $('#c-y').onclick = ev => C.busy(ev.target, '#cm', async () => { await C.api.saleCancel(); await C.reload(); C.go(''); C.open(`<h2 id="dt" style="font-size:28px">Your home is off the list</h2><p style="margin-top:10px">${S().can_sign_up ? `Changed your mind? You can sign up again until ${day(S().deadline)}.` : 'Thank you for letting us know.'}</p><div class="acts"><button class="btn" data-close>Done</button></div>`); });
}

// ---------- donation pickup ----------
function donateForm(){
  const s = S(), me = C.me(), k = s.pickup; if (s.pickup_block) return home();
  C.main.innerHTML = `<section class="band"><div class="in ys-form"><h2>Request a donation pickup</h2><p class="sub">Have a few items to donate? A community volunteer can pick them up on yard sale day, <b>${day(s.day)}</b>, between 4 and 8 PM.</p>
   <h3>Before you sign up</h3><p style="margin-top:10px">This is a volunteer effort. A neighbor will load your donations into their own car, so space is limited. Pickup is for small items only, up to two bags or small boxes. We can’t take bulky items such as mattresses or chairs, or clear out a whole room. Donations go to ${esc(s.charity || 'a local charity')} in the name of the Cabin Branch community.</p>
   <h3>What we can pick up</h3><ul style="margin:12px 0 0;padding-left:22px">${TAKE.map(x => `<li>${x}</li>`).join('')}</ul><p style="margin-top:12px">Please limit your donation to two bags or small boxes per home. If it’s not on this list, we can’t pick it up.</p>
   <form id="df"><h3>Your details</h3><label for="d-n">Contact person’s name</label><input id="d-n" autocomplete="name" required maxlength="100" value="${esc(k?.full_name || me.full_name)}"><label for="d-p">Phone number</label><input id="d-p" type="tel" autocomplete="tel" required maxlength="30" value="${esc(k?.phone || s.mine?.phone)}"><p class="hint">The volunteer will call or text when they’re on the way.</p>
   <label for="d-e">Email address</label><input id="d-e" type="email" autocomplete="email" required maxlength="200" value="${esc(k?.email || me.email)}"><p style="margin-top:16px"><b>Pickup address</b></p>${accountAddress()}<label for="d-t">Notes for the volunteer (optional)</label><textarea id="d-t" rows="2" maxlength="300">${esc(k?.notes)}</textarea>
   <h3>Please confirm</h3>${box('d-ok', `I will be home on <b>${day(s.day)}</b>, between 4 and 8 PM, and I will help load my donations into the volunteer’s vehicle.`, false, true)}<div id="dm" aria-live="polite"></div><div class="acts"><button class="btn" id="d-go">${k ? 'Save changes' : 'Request my pickup'}</button><button type="button" class="btn ghost" id="d-x">Back</button></div></form></div></section>`;
  scrollTo(0, 0); $('#d-x').onclick = () => C.go('');
  $('#df').onsubmit = ev => { ev.preventDefault(); C.busy($('#d-go'), '#dm', async () => {
    try { await C.api.pickupSave({full_name:$('#d-n').value, phone:$('#d-p').value, email:$('#d-e').value, notes:$('#d-t').value, agreed:$('#d-ok').checked}); } catch(e){ if (e.message === 'ADDRESS_NOT_FOUND') { $('#d-go').disabled = false; return notOurs(); } throw e; }
    await C.reload(); C.go(''); const x = S();
    C.open(`<h2 id="dt" style="font-size:30px">Your pickup is scheduled</h2><p style="margin-top:10px">Thank you for donating! A Social Committee volunteer will pick up your items.</p><dl style="margin-top:14px"><div><dt>When</dt><dd>${day(x.day)}, between 4 and 8 PM</dd></div><div><dt>Where</dt><dd>${esc(street(x.pickup.address))}</dd></div></dl><h3 style="margin-top:18px;font-size:21px">How to get ready</h3><ul style="margin:8px 0 0;padding-left:22px"><li>Use your own bags or boxes if you can. A few spare boxes will be at the Clubhouse.</li><li>Have everything together and ready to go by 4 PM.</li><li>You must be home during the pickup window and help load.</li></ul>${x.rain_date && !x.moved ? `<p style="margin-top:12px">If the sale moves to the rain date, your pickup moves too: ${day(x.rain_date)}, at the same time.</p>` : ''}<p style="margin-top:12px">Change of plans? Please cancel on this page, so our volunteers don’t make an extra trip.</p><div class="acts"><button class="btn" data-close>Done</button></div>`, 'wide'); }); };
}
function cancelPickupDialog(){
  const k = S().pickup; if (!k) return C.open('<h2 id="dt" style="font-size:28px">You have no pickup scheduled</h2><div class="acts"><button class="btn" data-close>Close</button></div>');
  C.open(`<h2 id="dt" style="font-size:28px">Cancel your pickup?</h2><p style="margin-top:10px">We’ll take <b>${esc(street(k.address))}</b> off the volunteers’ list.</p><div id="cm" aria-live="polite"></div><div class="acts"><button class="btn" id="c-y">Yes, cancel my pickup</button><button class="btn ghost" data-close>Keep it</button></div>`);
  $('#c-y').onclick = ev => C.busy(ev.target, '#cm', async () => { await C.api.pickupCancel(); await C.reload(); C.go(''); C.dlg.close(); });
}

// ---------- organizer ----------
async function organizer(ctx){
  C = ctx; ({$, esc} = C); stop(); const ob = $('#ob'), s = S(); ob.innerHTML = '<p>Loading…</p>'; let a;
  try { a = await C.api.adminSale(); a.notify ||= []; } catch(e){ ob.innerHTML = `<p class="msg err">${esc(C.err(e))}</p>`; return; }
  if (!ob.isConnected) return;
  const sent = a.notify.filter(n => n.sent).length, on = a.sellers.filter(x => x.status === 'on'), date = (id, l, v) => `<div><label for="${id}">${l}</label><input id="${id}" type="date" value="${esc(v)}" required></div>`, time = (id, l, v) => `<div><label for="${id}">${l}</label><input id="${id}" type="time" value="${v.slice(0, 5)}" required></div>`;
  const row = (c, cells) => `<tr>${cells.map((x, i) => `<td data-l="${c[i]}">${x}</td>`).join('')}</tr>`, SC = ['Home','Name','Contact','Hours','Selling',''], PC = ['Home','Name','Phone','Notes','Picked up'];
  ob.innerHTML = `<div id="om" aria-live="polite"></div><p style="margin-top:12px"><b>${on.length} home${on.length === 1 ? '' : 's'}</b> selling, <b>${a.pickups.length} donation pickup${a.pickups.length === 1 ? '' : 's'}</b>.</p><div class="acts"><button class="btn ghost" id="o-see">Open the yard sale page</button></div>
   <form id="osf" class="ys-route" style="margin-top:20px"><h3>Settings</h3><label for="o-v">What residents see</label><select id="o-v">${[['off','Nothing yet'],['soon','The Coming Soon page'],['full','The full yard sale page']].map(([k, l]) => `<option value="${k}" ${k === (s.visible ? 'full' : s.coming_soon ? 'soon' : 'off') ? 'selected' : ''}>${l}</option>`).join('')}</select><label class="ck"><input type="checkbox" id="o-s" ${s.signup_open ? 'checked' : ''}><span>Sign-ups and pickup requests are open</span></label>
    <label class="ck"><input type="checkbox" id="o-m" ${s.map_open ? 'checked' : ''}><span>Show the map with home addresses to everyone</span></label><p class="muted">Addresses can only appear from 7 days before the sale until the end of sale day, even if this is checked. Look over the listings below first.</p><label class="ck"><input type="checkbox" id="o-r" ${s.moved ? 'checked' : ''}><span>The sale moved to the rain date</span></label>
    <div class="two">${date('o-d','Sale date',s.sale_date)}${date('o-rd','Rain date',s.rain_date)}${date('o-dl','Last day to sign up',s.deadline)}${time('o-a','Opens',s.opens)}${time('o-b','Closes',s.closes)}${time('o-p','Sellers request pickups until',s.seller_pickup_until)}<div><label for="o-x">Most pickups (empty for no limit)</label><input id="o-x" type="number" min="0" value="${esc(s.pickup_max)}"></div><div><label for="o-c">Donations go to</label><input id="o-c" maxlength="80" value="${esc(s.charity)}"></div></div>
    <label for="o-n">Announcement at the top of the page (optional)</label><input id="o-n" maxlength="400" value="${esc(s.note)}"><p class="muted" style="margin-top:8px">The date on the events page and calendar is changed separately, under Events and sign-ups.</p><div id="osm" aria-live="polite"></div><div class="acts"><button class="btn" id="o-go">Save settings</button></div></form>
   <h3 style="margin-top:32px">People who want to know when registration opens</h3>${a.notify.length ? `<p style="margin-top:8px"><b>${a.notify.length} email${a.notify.length === 1 ? '' : 's'}</b> on the list${sent ? `, ${sent} already emailed` : ''}. Everyone here gets one email, from the committee’s Gmail, within a few minutes after you turn on the full page and open sign-ups.</p><div class="acts"><button class="btn ghost" id="o-cn">Copy these emails</button></div><details style="margin-top:12px"><summary>See the list</summary><table class="stack"><tbody>${a.notify.map((n, i) => row(['Email',''], [`<span style="overflow-wrap:anywhere">${esc(n.email)}</span>${n.sent ? '<br><span class="muted">Emailed</span>' : ''}`, `<button class="btn warn" data-on="${i}">Remove</button>`])).join('')}</tbody></table></details>` : '<p style="margin-top:8px">Nobody has left an email yet.</p>'}
   <h3 style="margin-top:32px">Automatic emails</h3><p style="margin-top:8px">These go out by themselves from the committee’s Gmail while the full page is on, using the dates and hours above. Taking a home off the list stops its emails.</p><table class="stack" style="margin-top:10px"><thead><tr><th>Email</th><th>When it goes out</th></tr></thead><tbody>${mails(s).map(m => row(['Email','When'], m)).join('')}</tbody></table><div class="acts"><button class="btn ghost" id="o-mt">Send me a test of every email</button></div><div id="o-mtm" aria-live="polite"></div>
   <h3 style="margin-top:32px">Sellers</h3>${a.sellers.length ? `<div class="acts"><button class="btn ghost" id="o-cs">Copy list for a spreadsheet</button><button class="btn ghost" id="o-ce">Copy sellers’ emails</button></div><table class="stack"><thead><tr>${SC.map(x => `<th>${x}</th>`).join('')}</tr></thead><tbody>${a.sellers.map(x => row(SC, [`<b>${esc(street(x.address))}</b><br>${esc(PLACES[x.place])}${x.directions ? '<br>' + esc(x.directions) : ''}`, esc(x.full_name), `${esc(x.phone)} (${x.contact})<br>${esc(x.email)}`, `${hours(x)}${x.rain_ok ? '' : '<br><b>Not on the rain date</b>'}`, `${esc(x.categories.join(', '))}${x.keywords.length ? '<br>' + esc(x.keywords.join(', ')) : ''}${x.featured.length ? '<br><b>' + esc(x.featured.join('; ')) + '</b>' : ''}${x.notes ? '<br>' + esc(x.notes) : ''}${x.donate_maybe ? '<br>May want a donation pickup' : ''}${x.photos.length ? `<br><button class="lnk" data-op="${x.id}">See ${x.photos.length} photo${x.photos.length > 1 ? 's' : ''}</button>` : ''}`, `<button class="btn warn" data-oh="${x.id}">${x.status === 'hidden' ? 'Put back' : 'Take down'}</button>`])).join('')}</tbody></table>` : '<p style="margin-top:8px">Nobody has signed up yet.</p>'}
   <h3 style="margin-top:32px">Donation pickups</h3>${a.pickups.length ? `<div class="acts"><button class="btn ghost" id="o-cp">Copy list for volunteers</button></div><table class="stack"><thead><tr>${PC.map(x => `<th>${x}</th>`).join('')}</tr></thead><tbody>${a.pickups.map(x => row(PC, [`<b>${esc(street(x.address))}</b>${x.selling ? '<br>Also selling' : ''}`, esc(x.full_name), `${esc(x.phone)}<br>${esc(x.email)}`, esc(x.notes), `<label class="ck" style="margin:0"><input type="checkbox" data-od="${x.id}" ${x.picked_up ? 'checked' : ''}><span>Done</span></label>`])).join('')}</tbody></table>` : '<p style="margin-top:8px">No requests yet.</p>'}`;
  const cell = v => String(v ?? '').replace(/[\t\r\n]/g, ' ').replace(/^[=+\-@]/, "'$&");   // a leading = + - @ would run as a formula in a spreadsheet
  const copy = async (rows, t) => { try { await navigator.clipboard.writeText(rows.map(r => r.map(cell).join('\t')).join('\n')); C.say('#om', t, 1); } catch { C.say('#om', 'Copying was blocked. Select the table and copy it instead.'); } $('#om').scrollIntoView({block:'center'}); };
  const bcc = async l => { try { await navigator.clipboard.writeText(l.join(', ')); C.say('#om', 'Copied. Paste them into the Bcc line of an email, so people don’t see each other’s addresses.', 1); } catch { C.say('#om', 'Copying was blocked.'); } $('#om').scrollIntoView({block:'center'}); };
  $('#o-mt').onclick = ev => C.busy(ev.target, '#o-mtm', async () => { const to = await C.api.saleMailTest(); C.say('#o-mtm', `The tests are on their way to ${to}. They arrive within a couple of minutes, with “Test:” in the subject. If you don’t see them, check your spam folder.`, 1); ev.target.disabled = false; });
  if ($('#o-cn')) $('#o-cn').onclick = () => bcc(a.notify.map(n => n.email));
  ob.querySelectorAll('[data-on]').forEach(b => b.onclick = () => C.sure(b, 'Yes, remove', () => C.busy(b, '#om', async () => { await C.api.adminNotifyRemove(a.notify[b.dataset.on].email); await again(); })));
  const again = async () => { await C.reload(); const y = scrollY; await organizer(C); scrollTo(0, y); };
  $('#o-see').onclick = () => C.go('');
  const save = () => C.busy($('#o-go'), '#osm', async () => { await C.api.adminSaleSet({visible:$('#o-v').value === 'full', coming_soon:$('#o-v').value === 'soon', signup_open:$('#o-s').checked, map_open:$('#o-m').checked, moved:$('#o-r').checked, sale_date:$('#o-d').value, rain_date:$('#o-rd').value, deadline:$('#o-dl').value, opens:$('#o-a').value, closes:$('#o-b').value, seller_pickup_until:$('#o-p').value, pickup_max:$('#o-x').value === '' ? null : +$('#o-x').value, charity:$('#o-c').value.trim(), note:$('#o-n').value.trim()}); await again(); C.say('#osm', 'Saved.', 1); });
  // opening registration sends emails that can't be taken back, so ask first
  $('#osf').onsubmit = ev => { ev.preventDefault(); const n = a.notify.length - sent, opening = $('#o-v').value === 'full' && $('#o-s').checked && !(s.visible && s.signup_open);
    const moving = $('#o-r').checked && !s.moved && $('#o-v').value === 'full', sellers = on.length + a.pickups.length;
    if (moving && sellers) C.sure($('#o-go'), 'Yes, move the sale and email everyone', save);
    else if (opening && n) C.sure($('#o-go'), `Yes, open registration and email ${n} ${n === 1 ? 'person' : 'people'}`, save); else save(); };
  $('#o-v').onchange = $('#o-s').onchange = $('#o-r').onchange = () => { delete $('#o-go').dataset.sure; $('#o-go').textContent = 'Save settings'; };
  if ($('#o-cs')) { $('#o-cs').onclick = () => copy([['Address','Name','Phone','Contact by','Email','Opens','Closes','Rain date','Where','Directions','Categories','Items','Featured','Notes','Donation pickup?'], ...on.map(x => [street(x.address), x.full_name, x.phone, x.contact, x.email, clock(x.opens), clock(x.closes), x.rain_ok ? 'Yes' : 'No', PLACES[x.place], x.directions, x.categories.join(', '), x.keywords.join(', '), x.featured.join('; '), x.notes, x.donate_maybe ? 'Maybe' : 'No'])], 'Copied. Paste it into Google Sheets or Excel.');
    $('#o-ce').onclick = () => bcc(on.map(x => x.email)); }
  if ($('#o-cp')) $('#o-cp').onclick = () => copy([['Address','Name','Phone','Email','Notes'], ...a.pickups.map(x => [street(x.address), x.full_name, x.phone, x.email, x.notes])], 'Copied. Paste it into Google Sheets or Excel.');
  ob.querySelectorAll('[data-oh]').forEach(b => { const x = a.sellers.find(x => x.id === b.dataset.oh), hide = x.status !== 'hidden', run = () => C.busy(b, '#om', async () => { await C.api.adminSaleHide(x.id, hide); await again(); }); b.onclick = () => hide ? C.sure(b, 'Yes, take it down', run) : run(); });
  ob.querySelectorAll('[data-od]').forEach(b => b.onchange = async () => { try { await C.api.adminPickedUp(b.dataset.od, b.checked); } catch(e){ b.checked = !b.checked; C.say('#om', C.err(e)); $('#om').scrollIntoView({block:'center'}); } });
  ob.querySelectorAll('[data-op]').forEach(b => b.onclick = async () => { const x = a.sellers.find(x => x.id === b.dataset.op); try { const u = await C.api.salePhotoUrls(x.photos.map(p => p.path + '.jpg'));
    C.open(`<h2 id="dt" style="font-size:28px">${esc(street(x.address))}</h2><div class="ys-shots">${x.photos.map(p => `<div><img src="${esc(u[p.path + '.jpg'])}" alt="Items for sale"><button class="btn warn" style="margin-top:8px" data-rm="${p.id}">Delete photo</button></div>`).join('')}</div><div id="opm" aria-live="polite"></div><div class="acts"><button class="btn ghost" data-close>Close</button></div>`, 'wide');
    C.dlg.querySelectorAll('[data-rm]').forEach(r => r.onclick = () => C.sure(r, 'Yes, delete it', () => C.busy(r, '#opm', async () => { await C.api.salePhotoRemove(x.photos.find(p => p.id === r.dataset.rm)); C.dlg.close(); await again(); }))); } catch(e){ C.say('#om', C.err(e)); } });
}
return {page, organizer, stop};
})();
