import http from 'node:http';
import { match, readJson, sendJson } from './router.js';
import { userFromRequest } from './auth.js';
import { serveMedia } from './media.js';
import { HttpError } from './util.js';
import { getDb } from './db.js';
import './routes/core.js';
import './routes/memories.js';
import './routes/together.js';

export const VERSION = '0.1.0';
let healthExtra = () => ({});
export function setHealthExtra(fn) { healthExtra = fn; }

const LANDING = `<!doctype html><html lang="tr"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Dost Bağı</title><body style="font-family:-apple-system,system-ui;background:#FFF7F0;color:#3B2A20;display:grid;place-items:center;height:100vh;margin:0">
<div style="text-align:center"><div style="font-size:64px">🫶</div><h1>Dost Bağı</h1><p>Sunucu çalışıyor. Uygulamayı iPhone'dan kullan.</p></div></body></html>`;

export function createServer() {
  return http.createServer(async (req, res) => {
    const started = Date.now();
    const url = new URL(req.url, 'http://x');
    try {
      if (url.pathname === '/' && req.method === 'GET') {
        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }).end(LANDING);
        return;
      }
      if (url.pathname === '/api/health') {
        getDb().prepare('SELECT 1').get();
        sendJson(res, 200, { ok: true, name: 'dost-bagi', version: VERSION, time: new Date().toISOString(), ...healthExtra() });
        return;
      }
      const mm = /^\/media\/([0-9a-f-]{36})(\/thumb)?$/.exec(url.pathname);
      if (mm && (req.method === 'GET' || req.method === 'HEAD')) {
        serveMedia(req, res, mm[1], mm[2] ? 'thumb' : 'orig', url.searchParams);
        return;
      }
      const found = match(req.method, url.pathname);
      if (!found) throw new HttpError(404, 'Böyle bir adres yok.', 'not_found');
      const { route: r, params } = found;
      const ctx = { req, res, params, query: url.searchParams, body: {}, user: null };
      if (r.auth) {
        ctx.user = userFromRequest(req);
        if (!ctx.user) throw new HttpError(401, 'Oturumun kapanmış, tekrar giriş yap.', 'unauthorized');
      }
      if (!r.raw && req.method !== 'GET' && req.method !== 'DELETE') ctx.body = await readJson(req);
      const out = await r.handler(ctx);
      if (!res.headersSent) sendJson(res, 200, out ?? { ok: true });
    } catch (e) {
      if (!(e instanceof HttpError)) console.error(`[hata] ${req.method} ${url.pathname}`, e);
      const status = e instanceof HttpError ? e.status : 500;
      if (!res.headersSent) {
        sendJson(res, status, { error: { code: e.code || 'internal', message: e instanceof HttpError ? e.message : 'Sunucuda bir hata oldu.' } });
      } else res.end();
      // Yükleme yarıda reddedilirse kalan gövdeyi tüket ki bağlantı düzgün kapansın
      req.resume();
    } finally {
      if (process.env.LOG_REQUESTS) console.log(`${req.method} ${url.pathname} ${res.statusCode} ${Date.now() - started}ms`);
    }
  });
}
