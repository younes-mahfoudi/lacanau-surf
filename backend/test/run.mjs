// Test hors-ligne du parseur sur des pages réelles enregistrées le 05/12/2026.
// Usage : node test/run.mjs
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { buildPayload, parseReport, sizeToCm, parseWind, hmToMin, isUsable } from '../src/parse.js';

const dir = new URL('./fixtures/', import.meta.url);
const report = readFileSync(new URL('report.html', dir), 'utf8');
const forecast = readFileSync(new URL('forecast.html', dir), 'utf8');

assert.deepEqual(sizeToCm('1m-1m20'), [100, 120]);
assert.deepEqual(sizeToCm('80cm-1m'), [80, 100]);
assert.deepEqual(sizeToCm('1m30'), [130, 130]);
assert.deepEqual(sizeToCm('20-30cm'), [20, 30]);
assert.deepEqual(sizeToCm('6-7m'), [600, 700]);
assert.deepEqual(sizeToCm('1M70'), [170, 170]);
assert.deepEqual(parseWind('E-0-1B'), { dir: 'E', bft: '0-1', kts: '0-3' });
assert.deepEqual(parseWind('N-1B'), { dir: 'N', bft: '1', kts: '1-3' });
assert.equal(hmToMin('1h44'), 104);
assert.equal(hmToMin('07H53'), 473);
// Houle avec une plage de directions : "ONO (282 - 286°)"
assert.deepEqual(
  parseReport('<script>window.meteoSurfsJson = {"1":{"content":"Houle 1 : ONO (282 - 286°) - Période : 14s"}};\n</script>').s1,
  ['ONO', 282, 14],
);

const p = buildPayload(report, forecast, Date.UTC(2026, 11, 5, 17, 0));
console.log(JSON.stringify(p));
const bytes = Buffer.byteLength(JSON.stringify(p));
console.log('\nTaille JSON :', bytes, 'octets');

assert.ok(isUsable(p));
assert.equal(p.rd, '05/12/26');
assert.equal(p.rh, '16h00');
assert.equal(p.sz, '1m20-1m50');
assert.equal(p.wd, 'N');
assert.equal(p.sea, 14);
assert.equal(p.nt, '0.5/5');
assert.deepEqual(p.s1, ['ONO', 287, 15]);
assert.equal(p.rs, 'Houle longue propre en hausse');
assert.equal(p.lv, 'surfeurs confirmés');
assert.equal(p.pe, 'ridé à lisse, propre');
assert.equal(p.cm, 'Des vagues qui deviennent plus rapides sur les meilleurs bancs');
assert.equal(p.sp, 'centrale sud');
assert.equal(p.tp, 'Surfez avant la marée basse');
assert.equal(p.ev, 'Demain matin - vent offshore faible à modéré et houle en hausse');
assert.deepEqual(p.td, { co: [59, 62], hi: [104, 850], lo: [454, 1205] });
assert.deepEqual(p.dn, [473, 1076]);
assert.equal(p.by.length, 3);
assert.equal(p.dy.length, 7);
assert.equal(p.sl.length, 12);
assert.deepEqual(p.sl[0].slice(0, 6), [5, 5, '1m-1m20', 'ENE', '0-1', '0-1']);
assert.ok(bytes < 3000, 'JSON trop gros pour la montre');
console.log('OK : tous les tests passent');
