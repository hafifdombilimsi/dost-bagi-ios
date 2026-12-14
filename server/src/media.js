import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { config } from './config.js';
import { q } from './db.js';
import { HttpError, bad, newId, nowIso, notFound } from './util.js';

const MIME = {
  jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', heic: 'image/heic', webp: 'image/webp', gif: 'image/gif',
  mp4: 'video/mp4', mov: 'video/quicktime', m4v: 'video/x-m4v',
  m4a: 'audio/mp4', aac: 'audio/aac', mp3: 'audio/mpeg', wav: 'audio/wav', caf: 'audio/x-caf',
};
const KIND_EXT = {
  photo: ['jpg', 'jpeg', 'png', 'heic', 'webp', 'gif'],
  video: ['mp4', 'mov', 'm4v'],
  audio: ['m4a', 'aac', 'mp3', 'wav', 'caf'],
};

let secret;
function getSecret() {
  if (secret) return secret;
  const f = path.join(config.dataDir, 'media-secret.key');
  if (!fs.existsSync(f)) {
    fs.mkdirSync(config.dataDir, { recursive: true });
    fs.writeFileSync(f, crypto.randomBytes(32).toString('hex'));
  }
  secret = Buffer.from(fs.readFileSync(f, 'utf8').trim(), 'hex');
  return secret;
}

function sign(id, variant, exp) {
  return crypto.createHmac('sha256', getSecret()).update(`${id}|${variant}|${exp}`).digest('base64url').slice(0, 32);
}

/** İmzalı adres: aynı gün içinde aynı kalır, böylece telefon önbelleği işe yarar. */
function signedPath(id, variant) {
  const day = 86400;
  const exp = (Math.floor(Date.now() / 1000 / day) + 8) * day;
  return `/media/${id}${variant === 'thumb' ? '/thumb' : ''}?e=${exp}&s=${sign(id, variant, exp)}`;
}

export function mediaJson(m) {
  if (!m) return null;
  if (typeof m === 'string') m = q.get('SELECT * FROM media WHERE id = ?', m);
  if (!m) return null;
  return {
    id: m.id,
    kind: m.kind,
    mime: m.mime,
    url: signedPath(m.id, 'orig'),
    thumbUrl: m.thumb_file ? signedPath(m.id, 'thumb') : m.kind === 'photo' ? signedPath(m.id, 'orig') : null,
    width: m.width,
    height: m.height,
    duration: m.duration,
    size: m.size,
    ownerId: m.owner_id,
    createdAt: m.created_at,
  };
}

function relPath(groupId, file) {
  const month = new Date().toISOString().slice(0, 7);
  return path.posix.join(groupId || 'users', month, file);
}

async function streamToFile(req, abs) {
  fs.mkdirSync(path.dirname(abs), { recursive: true });
  let size = 0;
  const limiter = new Transform({
    transform(chunk, _enc, cb) {
      size += chunk.length;
      if (size > config.maxUploadBytes) return cb(new HttpError(413, 'Dosya çok büyük.', 'too_large'));
      cb(null, chunk);
    },
  });
  try {
    await pipeline(req, limiter, fs.createWriteStream(abs));
  } catch (e) {
    fs.rmSync(abs, { force: true });
    throw e instanceof HttpError ? e : new HttpError(400, 'Yükleme yarıda kesildi.', 'upload_failed');
  }
  if (size === 0) {
    fs.rmSync(abs, { force: true });
    throw bad('Boş dosya.');
  }
  return size;
}

/** POST /api/media?kind=photo&ext=jpg&groupId=...&width=&height=&duration=  gövde: dosyanın ham baytları */
export async function handleUpload(ctx, requireMember) {
  const { query, user, req } = ctx;
  const kind = query.get('kind');
  if (!KIND_EXT[kind]) throw bad('kind photo, video ya da audio olmalı.');
  const ext = (query.get('ext') || '').toLowerCase();
  if (!KIND_EXT[kind].includes(ext)) throw bad(`Bu tür için desteklenmeyen uzantı: ${ext}`);
  const groupId = query.get('groupId') || null;
  if (groupId) requireMember(groupId, user.id);
  const id = newId();
  const rel = relPath(groupId, `${id}.${ext}`);
  const size = await streamToFile(req, path.join(config.mediaDir, rel));
  const optNum = (k) => {
    const v = query.get(k);
    return v === null || v === '' || !Number.isFinite(Number(v)) ? null : Number(v);
  };
  q.run(`INSERT INTO media (id, owner_id, group_id, kind, mime, file, size, width, height, duration, created_at)
         VALUES (?,?,?,?,?,?,?,?,?,?,?)`,
    id, user.id, groupId, kind, MIME[ext], rel, size, optNum('width'), optNum('height'), optNum('duration'), nowIso());
  return mediaJson(id);
}

/** POST /api/media/:id/thumb  gövde: JPEG küçük resim (istemci üretir) */
export async function handleThumbUpload(ctx) {
  const m = q.get('SELECT * FROM media WHERE id = ?', ctx.params.id);
  if (!m) throw notFound();
  if (m.owner_id !== ctx.user.id) throw new HttpError(403, 'Sadece yükleyen kişi küçük resim ekleyebilir.', 'forbidden');
  const rel = m.file.replace(/\.[^.]+$/, '.thumb.jpg');
  await streamToFile(ctx.req, path.join(config.mediaDir, rel));
  q.run('UPDATE media SET thumb_file = ? WHERE id = ?', rel, m.id);
  return mediaJson(m.id);
}

/** GET /media/:id[/thumb]?e=&s=  Range destekli (video/ses oynatma için). */
export function serveMedia(req, res, id, variant, query) {
  const exp = Number(query.get('e'));
  const sig = query.get('s') || '';
  const expected = sign(id, variant, exp);
  if (!exp || exp * 1000 < Date.now() || sig.length !== expected.length ||
      !crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(expected))) {
    res.writeHead(403).end();
    return;
  }
  const m = q.get('SELECT * FROM media WHERE id = ?', id);
  if (!m) return res.writeHead(404).end();
  const rel = variant === 'thumb' ? m.thumb_file || m.file : m.file;
  const abs = path.join(config.mediaDir, rel);
  let stat;
  try {
    stat = fs.statSync(abs);
  } catch {
    return res.writeHead(404).end();
  }
  const type = variant === 'thumb' && m.thumb_file ? 'image/jpeg' : m.mime;
  const headers = {
    'Content-Type': type,
    'Accept-Ranges': 'bytes',
    'Cache-Control': 'private, max-age=604800, immutable',
  };
  const range = req.headers.range && /^bytes=(\d*)-(\d*)$/.exec(req.headers.range);
  if (range) {
    let start = range[1] === '' ? stat.size - Number(range[2]) : Number(range[1]);
    let end = range[1] !== '' && range[2] !== '' ? Number(range[2]) : stat.size - 1;
    if (start < 0) start = 0;
    if (end >= stat.size) end = stat.size - 1;
    if (start > end) {
      res.writeHead(416, { 'Content-Range': `bytes */${stat.size}` }).end();
      return;
    }
    res.writeHead(206, { ...headers, 'Content-Range': `bytes ${start}-${end}/${stat.size}`, 'Content-Length': end - start + 1 });
    if (req.method === 'HEAD') return res.end();
    fs.createReadStream(abs, { start, end }).pipe(res);
    return;
  }
  res.writeHead(200, { ...headers, 'Content-Length': stat.size });
  if (req.method === 'HEAD') return res.end();
  fs.createReadStream(abs).pipe(res);
}

/** Bir modül medyayı kullanmadan önce: var mı, bu kişinin mi, beklenen türde mi? */
export function requireOwnMedia(mediaId, userId, kinds) {
  const m = q.get('SELECT * FROM media WHERE id = ?', mediaId);
  if (!m) throw bad('Medya bulunamadı. Önce dosyayı yükle.');
  if (m.owner_id !== userId) throw bad('Bu medya sana ait değil.');
  if (kinds && !kinds.includes(m.kind)) throw bad(`Beklenen medya türü: ${kinds.join(', ')}`);
  return m;
}

export function deleteMediaFiles(mediaId) {
  const m = q.get('SELECT * FROM media WHERE id = ?', mediaId);
  if (!m) return;
  for (const rel of [m.file, m.thumb_file]) {
    if (rel) fs.rmSync(path.join(config.mediaDir, rel), { force: true });
  }
  q.run('DELETE FROM media WHERE id = ?', mediaId);
}
