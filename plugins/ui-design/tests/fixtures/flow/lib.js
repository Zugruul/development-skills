// lib.js -- put in a page before its own code: a hub and an index that only record
window.__posts = []; window.__reloads = 0; window.__state = { indexUrl: 'http://127.0.0.1:1', pending: [], answered: [] }; window.__down = 0;
const _json = (o, ok = true) => ({ ok, status: ok ? 200 : 500, json: async () => JSON.parse(JSON.stringify(o)) });
window.fetch = async (url, opt = {}) => {
  if (opt.method === 'POST') {
    if (/api.answer/.test(url) && window.__down-- > 0) throw new TypeError('connection refused');
    if (/api.answer/.test(url) && window.__refuse) return _json({ error: window.__refuse }, false);
    window.__posts.push({ url: String(url), body: JSON.parse(opt.body) }); return _json({ ok: true, url: 'http://127.0.0.1:1/x' });
  }
  return _json(/api.index/.test(url) ? { entries: window.__entries || [] } : window.__state);
};
navigator.sendBeacon = (url, body) => { window.__posts.push({ url: String(url), body: JSON.parse(body) }); return true; };
const flow = [], q = s => document.querySelector(s), nap = ms => new Promise(r => setTimeout(r, ms));
const seen = e => !!e && e.getClientRects().length > 0;
// the last step so far is in the head of the page: a flow that stops before its end names it
const _flowAt = document.head.appendChild(document.createElement('meta')); _flowAt.id = 'flow-at';
function ok(name, yes, got) { flow.push({ name, ok: !!yes, got: String(got ?? '') }); _flowAt.content = `##${flow.length}: ${name}; failed: ${flow.filter(f => !f.ok).map(f => f.name).join(', ') || 'none'}; ${Math.round(performance.now())} ms##`; }
async function run(steps) {
  try { await steps(); } catch (e) { ok('the flow ended without an error', false, e.stack); }
  const r = document.createElement('pre'); r.id = 'flow-result'; r.textContent = '@@' + btoa(unescape(encodeURIComponent(JSON.stringify(flow)))) + '@@'; document.body.append(r);
}
