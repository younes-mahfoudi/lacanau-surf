// Extraction des données de lacanausurfinfo.com vers un JSON compact pour la montre.
// Aucune dépendance : uniquement des expressions régulières (compatible Cloudflare Workers et Node).

const DAY_LETTERS = { lun: 'L', mar: 'M', mer: 'M', jeu: 'J', ven: 'V', sam: 'S', dim: 'D' };

// Beaufort -> [noeuds min, noeuds max]
const BFT_KTS = [[0, 1], [1, 3], [4, 6], [7, 10], [11, 16], [17, 21], [22, 27], [28, 33], [34, 40], [41, 47], [48, 55], [56, 63], [64, 70]];

export function decode(s) {
  return String(s)
    .replace(/&nbsp;/g, ' ')
    .replace(/&#0?39;|&apos;/g, "'")
    .replace(/&quot;/g, '"')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(+n))
    .replace(/&amp;/g, '&');
}

export function stripTags(s) {
  return decode(String(s).replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]+>/g, ' '))
    .replace(/[ \t ]+/g, ' ')
    .replace(/ *\n */g, '\n')
    .trim();
}

// "1m-1m20" -> [100,120] ; "80cm-1m" -> [80,100] ; "1m30" -> [130,130] ; "20-30cm" -> [20,30] ; "6-7m" -> [600,700]
export function sizeToCm(str) {
  if (!str) return null;
  const s = String(str).toLowerCase().replace(/\s+/g, '');
  const parts = s.split('-');
  const one = (p, unitHint) => {
    let m = p.match(/^(\d+)m(\d{1,2})?$/);
    if (m) return +m[1] * 100 + (m[2] ? +m[2].padEnd(2, '0') : 0);
    m = p.match(/^(\d+)cm$/);
    if (m) return +m[1];
    m = p.match(/^(\d+)$/);
    if (m) return unitHint === 'm' ? +m[1] * 100 : +m[1];
    return null;
  };
  if (parts.length === 1) {
    const v = one(parts[0]);
    return v == null ? null : [v, v];
  }
  const last = parts[parts.length - 1];
  const hint = /cm$/.test(last) ? 'cm' : 'm';
  const a = one(parts[0], hint);
  const b = one(last, hint);
  if (a == null || b == null) return null;
  return [Math.min(a, b), Math.max(a, b)];
}

// "1h44" / "07H53" / "14:10" -> minutes depuis minuit
export function hmToMin(str) {
  const m = String(str || '').trim().match(/^(\d{1,2})\s*[hH:]\s*(\d{2})?$/);
  if (!m) return null;
  return +m[1] * 60 + (m[2] ? +m[2] : 0);
}

// "N-1B" / "E-0-1B" / "NO-3-4B" -> { dir:"E", bft:"0-1", kts:"0-3" }
export function parseWind(str) {
  const m = String(str || '').trim().match(/^([NSEOW]{1,3})-(\d+(?:-\d+)?)\s*B$/i);
  if (!m) return null;
  const bft = m[2];
  const [lo, hi] = bft.split('-').map(Number);
  const kLo = (BFT_KTS[lo] || BFT_KTS[12])[0];
  const kHi = (BFT_KTS[hi ?? lo] || BFT_KTS[12])[1];
  return { dir: m[1].toUpperCase().replace(/W/g, 'O'), bft, kts: `${kLo}-${kHi}` };
}

// Qualité : 1 = médiocre / praticable, 2 = bon, 3 = très bon / parfait, 0 = inconnu
export function qualityFromText(t) {
  const s = String(t || '').toLowerCase();
  if (/parfait|excellent|magique|top|[ée]norme|grand surf|tr[eè]s bon/.test(s)) return 3;
  if (/bon/.test(s)) return 2;
  if (/moyen|m[ée]diocre|praticable|petit|pas de surf|flat|mauvais|difficile|d[ée]conseill/.test(s)) return 1;
  return 0;
}

function qualityFromFsiIcon(src, title) {
  const f = String(src || '').toLowerCase();
  if (/(excellent|perfect|great|epic|top)/.test(f)) return 3;
  if (/good/.test(f)) return 2;
  if (/(bad|poor|average|medium|fair|flat|ok)/.test(f)) return 1;
  return qualityFromText(title);
}

function pick(re, s, i = 1) {
  const m = String(s).match(re);
  return m ? m[i].trim() : null;
}

// ---------------------------------------------------------------- Surf report du jour

export function parseReport(html) {
  const out = {};

  // Date du report : <span class="meteo-surf__header_date">05/12/26</span>
  const date = pick(/meteo-surf__header_date">\s*([\d/]+)\s*</, html);
  if (date) {
    out.rd = date;
    out.rdd = +date.split('/')[0];
  }

  // Les reports de la journée sont fournis en JSON dans la page
  const js = pick(/window\.meteoSurfsJson\s*=\s*(\{[\s\S]*?\});\s*\n/, html);
  let last = null;
  if (js) {
    try {
      const all = JSON.parse(js);
      const keys = Object.keys(all).map(Number).filter((n) => !isNaN(n)).sort((a, b) => a - b);
      if (keys.length) last = all[String(keys[keys.length - 1])];
    } catch (e) { /* on retombe sur le HTML ci-dessous */ }
  }

  const size = last?.taille ?? pick(/id="js-home-surf-taille">([^<]+)</, html);
  const wind = last?.vent ?? pick(/id="js-home-surf-vent">([^<]+)</, html);
  const temp = last?.temp ?? pick(/id="js-home-surf-temp">([^<]+)</, html);
  const noteImg = last?.noteImg ?? pick(/surf_qualite\/(\d+)\.png/, html);
  const noteLabel = last?.tooltipNote ?? pick(/id="js-home-surf-note-img" title="([^"]+)"/, html);
  const content = last?.content ?? pick(/id="js-home-surf-content">([\s\S]*?)<\/div>/, html) ?? '';

  if (last?.heure) out.rh = last.heure.replace(':', 'h');
  if (size) {
    out.sz = size.trim();
    const cm = sizeToCm(size);
    if (cm) out.szc = cm;
  }
  const w = parseWind(wind);
  if (w) {
    out.wd = w.dir;
    out.wb = w.bft;
    out.wk = w.kts;
  }
  const t = pick(/(-?\d+)/, temp || '');
  if (t != null) out.sea = +t;

  const qn = pick(/(\d+)(?:\.png)?$/, String(noteImg || ''));
  let q = qn ? Math.min(3, Math.max(1, +qn)) : 0;
  if (!q) q = qualityFromText(noteLabel);
  out.q = q;
  if (noteLabel) out.ql = shorten(noteLabel.split(',')[0], 18);

  const txt = stripTags(content);
  const note = pick(/Note conditions\s*:\s*([\d.,]+\s*\/\s*5)/i, txt);
  if (note) out.nt = note.replace(/\s/g, '');
  const sw = [...txt.matchAll(/Houle\s*\d\s*:\s*([NSEO]{1,3})\s*\((\d+)(?:\s*-\s*\d+)?\s*°\)\s*-\s*P[ée]riode\s*:\s*(\d+)\s*s/gi)];
  if (sw[0]) out.s1 = [sw[0][1].toUpperCase(), +sw[0][2], +sw[0][3]];
  if (sw[1]) out.s2 = [sw[1][1].toUpperCase(), +sw[1][2], +sw[1][3]];
  const spot = pick(/Meilleur spot\s*:\s*([^.\n]+)/i, txt);
  if (spot) out.sp = shorten(spot.replace(/^plages?\s+/i, ''), 22);
  const tip = pick(/CONSEILS LSI\s*:\s*([^.\n]+)/i, txt);
  if (tip) out.tp = shorten(cap(tip), 80);
  const lvl = pick(/Niveau\s*:\s*pour\s+([^,\n]+)/i, txt);
  if (lvl) out.lv = shorten(lvl, 30);

  // Textes du surf report, affichés en rotation sur la montre (première phrase de chaque rubrique)
  const summary = pick(/SURF REPORT\s*:\s*([^,.\n]+)/i, txt);
  if (summary) out.rs = shorten(cap(summary), 80);
  const water = pick(/Niveau\s*:[^\n]*?plan d'eau\s+([^.\n]+)/i, txt);
  if (water) out.pe = shorten(water, 60);
  const com = pick(/Commentaire\s*:\s*([^.\n]+)/i, txt);
  if (com) out.cm = shorten(cap(com), 80);
  const evo = pick(/EVOLUTION\s*:\s*([^.\n]+)/i, txt);
  if (evo) out.ev = shorten(cap(evo), 80);

  // Météo plage
  const air = pick(/id="js-home-plage-tempair">\s*(-?\d+)/, html);
  if (air != null) out.air = +air;
  const uv = pick(/id="js-home-plage-uv">[^<]*<br>\s*([^<]+)</, html);
  if (uv) out.uv = uv.trim();
  const flag = pick(/plage_drapeaux\/([a-z]+)\.png/, html);
  if (flag) out.fl = flag;

  // Marées du jour
  const tideBox = pick(/bouees_row__mareesbox">([\s\S]*?)bouees_row__ephemeridebox/, html) || '';
  const tideRow = (label) => {
    const r = tideBox.match(new RegExp(label + '<\\/td>([\\s\\S]*?)<\\/tr>'));
    if (!r) return [];
    return [...r[1].matchAll(/td-value">\s*([^<]*?)\s*</g)].map((m) => m[1]).filter(Boolean);
  };
  const co = tideRow('COEFF').map(Number).filter((n) => !isNaN(n));
  const hi = tideRow('PLEINE MER').map(hmToMin).filter((n) => n != null);
  const lo = tideRow('BASSE MER').map(hmToMin).filter((n) => n != null);
  if (co.length || hi.length || lo.length) out.td = { co, hi, lo };

  // Aube / crépuscule
  const eph = [...html.matchAll(/ephemeride__value">\s*([\dhH:]+)\s*</g)].map((m) => hmToMin(m[1]));
  if (eph.length >= 2 && eph[0] != null && eph[1] != null) out.dn = [eph[0], eph[1]];

  // Bouées
  const by = [];
  for (const m of html.matchAll(/data-bouee-slot="\d+">([\s\S]*?)<\/tr>/g)) {
    const row = m[1];
    const name = stripTags(pick(/td-name[^>]*>([\s\S]*?)<\/td>/, row) || '');
    const sz = sizeToCm(pick(/data-field="taille">([^<]*)</, row));
    const per = pick(/data-field="periode">\s*(\d+)/, row);
    const dir = pick(/data-field="houle">\s*([A-Z]*)\s*</, row);
    if (name) by.push([name, sz ? sz[1] : null, per ? +per : null, dir || null]);
  }
  if (by.length) out.by = by;

  return out;
}

function cap(s) {
  s = String(s).trim();
  return s.charAt(0).toUpperCase() + s.slice(1);
}

function shorten(s, n) {
  s = String(s).trim();
  return s.length <= n ? s : s.slice(0, n - 1).trim() + '.';
}

// ---------------------------------------------------------------- Prévisions 7 jours

function rowCells(html, titleRe) {
  for (const tr of html.matchAll(/<tr[^>]*>([\s\S]*?)<\/tr>/g)) {
    const tds = [...tr[1].matchAll(/<td([^>]*)>([\s\S]*?)<\/td>/g)];
    if (tds.length < 2) continue;
    if (titleRe.test(stripTags(tds[0][2]))) return tds.slice(1).map((t) => t[2]);
  }
  return null;
}

export function parseForecast(html) {
  // En-têtes jours : "Sam 05-12"
  const days = [...html.matchAll(/data-day="(\d+)"[^>]*>\+<\/a>\s*([A-Za-zéû]{3})\s+(\d{2})-(\d{2})/g)].map((m) => ({
    idx: +m[1],
    letter: DAY_LETTERS[m[2].toLowerCase()] || m[2][0].toUpperCase(),
    day: +m[3],
    month: +m[4],
  }));

  // Heures des créneaux (ligne de 42 cellules sans titre)
  let hours = null;
  for (const tr of html.matchAll(/<tr[^>]*>([\s\S]*?)<\/tr>/g)) {
    const tds = [...tr[1].matchAll(/<td[^>]*>([\s\S]*?)<\/td>/g)].map((t) => stripTags(t[1]));
    if (tds.length >= 12 && tds.every((t) => /^\d{1,2}h$/.test(t))) {
      hours = tds.map((t) => parseInt(t, 10));
      break;
    }
  }

  const size = rowCells(html, /^TAILLE VAGUES/);
  const swDir = rowCells(html, /^DIRECTION HOULE/);
  const per = rowCells(html, /^LONGUEUR HOULE/);
  const wDir = rowCells(html, /^DIRECTION VENT/);
  const wSpd = rowCells(html, /^VITESSE VENT/);
  const note = rowCells(html, /^NOTE FSI/);
  const conf = rowCells(html, /^INDICE CONFIANCE/);

  if (!hours || !size || !days.length) return { slots: [], days: [] };

  const perDay = Math.round(hours.length / days.length);
  const title = (c) => pick(/title="([^"]*)"/, c || '');
  const slots = hours.map((h, i) => {
    const d = days[Math.min(days.length - 1, Math.floor(i / perDay))];
    const szStr = title(size[i]) || stripTags(size[i] || '').replace(/\n/g, '-');
    const cm = sizeToCm(szStr) || [0, 0];
    const bft = (pick(/vent-beaufort">([^<]*)</, wSpd?.[i] || '') || '').replace(/B$/i, '');
    const kts = pick(/vent-noeuds"[^>]*>([^<]*)</, wSpd?.[i] || '') || '';
    const noteSrc = pick(/src="([^"]*)"/, note?.[i] || '');
    return {
      day: d.day,
      dayIdx: d.idx,
      h,
      sz: szStr,
      cm,
      sd: title(swDir?.[i]) || '',
      per: +(pick(/houle-periode">\s*(\d+)/, per?.[i] || '') || 0),
      wd: (title(wDir?.[i]) || '').toUpperCase(),
      bft,
      kts,
      q: qualityFromFsiIcon(noteSrc, title(note?.[i])),
      ql: title(note?.[i]) || '',
      c: +(stripTags(conf?.[i] || '') || 0),
    };
  });

  const dayStats = days.map((d) => {
    const s = slots.filter((x) => x.dayIdx === d.idx);
    // On ne retient que les créneaux de jour (8h-17h) pour résumer la journée
    const daySlots = s.filter((x) => x.h >= 8 && x.h <= 17);
    const base = daySlots.length ? daySlots : s;
    const min = Math.min(...base.map((x) => x.cm[0]));
    const max = Math.max(...base.map((x) => x.cm[1]));
    const conf = Math.round(base.reduce((a, x) => a + x.c, 0) / Math.max(1, base.length));
    const q = Math.max(...base.map((x) => x.q));
    return [d.day, d.letter, min, max, conf, q];
  });

  // Commentaire du jour (ex. "Samedi : bon surf le matin, praticable l'après-midi.")
  const comRow = rowCells(html, /^COMMENTAIRES/);
  const comments = {};
  if (comRow) {
    const t = stripTags(comRow[0]).replace(/\n/g, ' ');
    for (const m of t.matchAll(/(Lundi|Mardi|Mercredi|Jeudi|Vendredi|Samedi|Dimanche)\s*:\s*([^.]*\.?)/g)) {
      comments[m[1]] = m[2].trim();
    }
  }

  return { slots, days: dayStats, comments };
}

// ---------------------------------------------------------------- JSON final pour la montre

export function buildPayload(reportHtml, forecastHtml, nowMs = Date.now()) {
  const p = { v: 2, ts: Math.floor(nowMs / 1000) };
  let report = {};
  let fc = { slots: [], days: [] };
  try { report = parseReport(reportHtml || ''); } catch (e) { p.e1 = String(e.message || e); }
  try { fc = parseForecast(forecastHtml || ''); } catch (e) { p.e2 = String(e.message || e); }
  Object.assign(p, report);

  // dy : [jour, lettre, min cm, max cm, confiance 1-5, qualité 0-3] pour 7 jours
  p.dy = fc.days;
  // sl : créneaux des 2 premiers jours (pour « prochain créneau ») :
  // [jour, heure, "taille", dir vent, "beaufort", "noeuds", confiance, qualité, période]
  const firstTwo = new Set(fc.days.slice(0, 2).map((d) => d[0]));
  p.sl = fc.slots
    .filter((s) => firstTwo.has(s.day))
    .map((s) => [s.day, s.h, s.sz, s.wd, s.bft, s.kts, s.c, s.q, s.per]);
  return p;
}

export function isUsable(p) {
  return Boolean(p && (p.sz || (p.dy && p.dy.length)));
}
