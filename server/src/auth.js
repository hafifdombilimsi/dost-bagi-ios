import crypto from 'node:crypto';
import { q } from './db.js';
import { HttpError } from './util.js';

const SCRYPT = { N: 16384, r: 8, p: 1, keylen: 64 };

export function hashPassword(pw) {
  const salt = crypto.randomBytes(16);
  const hash = crypto.scryptSync(pw, salt, SCRYPT.keylen, { N: SCRYPT.N, r: SCRYPT.r, p: SCRYPT.p });
  return `scrypt$${salt.toString('base64')}$${hash.toString('base64')}`;
}

export function verifyPassword(pw, stored) {
  const [alg, saltB64, hashB64] = String(stored).split('$');
  if (alg !== 'scrypt') return false;
  const expected = Buffer.from(hashB64, 'base64');
  const got = crypto.scryptSync(pw, Buffer.from(saltB64, 'base64'), expected.length, {
    N: SCRYPT.N, r: SCRYPT.r, p: SCRYPT.p,
  });
  return crypto.timingSafeEqual(expected, got);
}

const sha = (t) => crypto.createHash('sha256').update(t).digest('hex');

export function createSession(userId, device) {
  const token = crypto.randomBytes(32).toString('base64url');
  const now = new Date().toISOString();
  q.run('INSERT INTO sessions (token_hash, user_id, device, created_at, last_used_at) VALUES (?,?,?,?,?)',
    sha(token), userId, device || null, now, now);
  return token;
}

export function deleteSession(token) {
  q.run('DELETE FROM sessions WHERE token_hash = ?', sha(token));
}

export function userFromRequest(req) {
  const h = req.headers.authorization || '';
  const m = h.match(/^Bearer\s+(.+)$/i);
  if (!m) return null;
  const s = q.get('SELECT user_id, last_used_at FROM sessions WHERE token_hash = ?', sha(m[1]));
  if (!s) return null;
  // Son kullanım zamanını en fazla saatte bir güncelle
  if (Date.now() - Date.parse(s.last_used_at) > 3600_000) {
    q.run('UPDATE sessions SET last_used_at = ? WHERE token_hash = ?', new Date().toISOString(), sha(m[1]));
  }
  const user = q.get('SELECT * FROM users WHERE id = ?', s.user_id);
  if (user) user.token = m[1];
  return user;
}

// Basit kaba kuvvet koruması: IP + kullanıcı adı başına 15 dakikada 10 deneme.
const attempts = new Map();
export function checkRateLimit(key) {
  const now = Date.now();
  const list = (attempts.get(key) || []).filter((t) => now - t < 15 * 60_000);
  if (list.length >= 10) throw new HttpError(429, 'Çok fazla deneme. 15 dakika sonra tekrar dene.', 'rate_limited');
  list.push(now);
  attempts.set(key, list);
}
export function clearRateLimit(key) {
  attempts.delete(key);
}
