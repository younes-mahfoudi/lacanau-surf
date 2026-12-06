// Cloudflare Worker : lit lacanausurfinfo.com toutes les 15 min (cron), stocke un JSON compact
// dans KV et le sert à la montre sur GET /lacanau.json.
import { buildPayload, isUsable } from './parse.js';

const BASE = 'https://www.lacanausurfinfo.com';
const HEADERS = {
  'User-Agent': 'LacanauSurfWatchface/2.0 (cadran Garmin perso, 1 lecture / 15 min)',
  'Accept-Language': 'fr-FR,fr;q=0.9',
};

async function getText(path) {
  const r = await fetch(BASE + path, { headers: HEADERS, cf: { cacheTtl: 0 } });
  if (!r.ok) throw new Error(`${path} -> HTTP ${r.status}`);
  return r.text();
}

async function refresh(env) {
  const [report, forecast] = await Promise.all([
    getText('/meteo-surf-plage-lacanau'),
    getText('/fsi-proxy/previsions-surf'),
  ]);
  const p = buildPayload(report, forecast);
  // Si le site a changé de format, on garde la dernière version valide.
  if (!isUsable(p)) throw new Error('Extraction vide : le format du site a peut-être changé');
  await env.SURF.put('latest', JSON.stringify(p));
  return p;
}

function json(body, status = 200) {
  return new Response(typeof body === 'string' ? body : JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'max-age=300' },
  });
}

export default {
  async scheduled(_event, env, ctx) {
    ctx.waitUntil(refresh(env).catch((e) => console.error('refresh:', e.message)));
  },

  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname !== '/lacanau.json') return json({ err: 'not found' }, 404);

    let body = await env.SURF.get('latest');
    if (!body) {
      // Premier appel avant le premier cron
      try {
        body = JSON.stringify(await refresh(env));
      } catch (e) {
        return json({ err: e.message }, 502);
      }
    }
    return json(body);
  },
};
