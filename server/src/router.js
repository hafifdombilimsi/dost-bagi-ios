import { HttpError } from './util.js';

const routes = [];

/**
 * route('GET', '/api/groups/:gid', handler, { auth: true, raw: false })
 * handler(ctx) bir nesne döndürürse JSON olarak yazılır.
 */
export function route(method, pattern, handler, opts = {}) {
  const keys = [];
  const re = new RegExp(
    '^' +
      pattern.replace(/\//g, '\\/').replace(/:(\w+)/g, (_, k) => {
        keys.push(k);
        return '([^/]+)';
      }) +
      '$',
  );
  routes.push({ method, re, keys, handler, auth: opts.auth !== false, raw: !!opts.raw });
}

export function match(method, pathname) {
  let pathMatched = false;
  for (const r of routes) {
    const m = r.re.exec(pathname);
    if (!m) continue;
    pathMatched = true;
    if (r.method !== method) continue;
    const params = {};
    r.keys.forEach((k, i) => (params[k] = decodeURIComponent(m[i + 1])));
    return { route: r, params };
  }
  if (pathMatched) throw new HttpError(405, 'Yöntem desteklenmiyor.', 'method_not_allowed');
  return null;
}

export async function readJson(req, limit = 2 * 1024 * 1024) {
  const chunks = [];
  let size = 0;
  for await (const c of req) {
    size += c.length;
    if (size > limit) throw new HttpError(413, 'İstek çok büyük.', 'too_large');
    chunks.push(c);
  }
  if (!size) return {};
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch {
    throw new HttpError(400, 'Geçersiz JSON.', 'bad_json');
  }
}

export function sendJson(res, status, body) {
  const data = JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(data),
    'Cache-Control': 'no-store',
  });
  res.end(data);
}
