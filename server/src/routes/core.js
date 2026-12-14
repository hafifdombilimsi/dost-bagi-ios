// Hesap, profil, gruplar, medya, tepkiler ve yorumlar.
import crypto from 'node:crypto';
import { route } from '../router.js';
import { q, tx } from '../db.js';
import { config } from '../config.js';
import {
  checkRateLimit, clearRateLimit, createSession, deleteSession, hashPassword, verifyPassword,
} from '../auth.js';
import {
  logEvent, memberIds, publicUser, requireAdmin, requireMember, sharesGroup, socialSummary,
} from '../common.js';
import { handleThumbUpload, handleUpload, mediaJson, requireOwnMedia } from '../media.js';
import { INTERVIEW_QUESTIONS, PROFILE_KEYS, PROFILE_QUESTIONS } from '../content.js';
import {
  bad, dateStr, forbidden, HttpError, newId, notFound, nowIso, num, oneOf, parseJson, str, toTurkeyDate,
} from '../util.js';

const USERNAME_RE = /^[a-z0-9._]{3,24}$/i;

function meJson(u) {
  return { ...publicUser(u), createdAt: u.created_at };
}

// ---------- Hesap ----------

route('POST', '/api/auth/register', ({ body, req }) => {
  checkRateLimit(`reg:${req.socket.remoteAddress}`);
  if (config.registrationCode && body.registrationCode !== config.registrationCode) {
    throw forbidden('Kayıt kodu hatalı.');
  }
  const username = str(body.username, 'Kullanıcı adı', { min: 3, max: 24 }).toLowerCase();
  if (!USERNAME_RE.test(username)) throw bad('Kullanıcı adı sadece harf, rakam, nokta ve alt çizgi içerebilir.');
  const password = str(body.password, 'Şifre', { min: 8, max: 200 });
  const displayName = str(body.displayName, 'Ad', { min: 1, max: 40 });
  const birthday = dateStr(body.birthday, 'Doğum günü', { required: false });
  if (q.get('SELECT 1 FROM users WHERE username = ?', username)) throw bad('Bu kullanıcı adı alınmış.');
  const id = newId();
  q.run('INSERT INTO users (id, username, display_name, password_hash, birthday, created_at) VALUES (?,?,?,?,?,?)',
    id, username, displayName, hashPassword(password), birthday, nowIso());
  const token = createSession(id, body.device);
  return { token, user: meJson(q.get('SELECT * FROM users WHERE id = ?', id)) };
}, { auth: false });

route('POST', '/api/auth/login', ({ body, req }) => {
  const username = str(body.username, 'Kullanıcı adı', { max: 24 }).toLowerCase();
  const password = str(body.password, 'Şifre', { max: 200 });
  const key = `login:${req.socket.remoteAddress}:${username}`;
  checkRateLimit(key);
  const u = q.get('SELECT * FROM users WHERE username = ?', username);
  if (!u || !verifyPassword(password, u.password_hash)) {
    throw new HttpError(401, 'Kullanıcı adı ya da şifre hatalı.', 'bad_credentials');
  }
  clearRateLimit(key);
  return { token: createSession(u.id, body.device), user: meJson(u) };
}, { auth: false });

route('POST', '/api/auth/logout', ({ user }) => {
  deleteSession(user.token);
  return { ok: true };
});

route('POST', '/api/auth/change-password', ({ user, body }) => {
  const current = str(body.currentPassword, 'Mevcut şifre');
  const next = str(body.newPassword, 'Yeni şifre', { min: 8, max: 200 });
  if (!verifyPassword(current, user.password_hash)) throw bad('Mevcut şifre hatalı.');
  q.run('UPDATE users SET password_hash = ? WHERE id = ?', hashPassword(next), user.id);
  return { ok: true };
});

route('GET', '/api/me', ({ user }) => meJson(user));

route('PATCH', '/api/me', ({ user, body }) => {
  const fields = [];
  const vals = [];
  if ('displayName' in body) { fields.push('display_name = ?'); vals.push(str(body.displayName, 'Ad', { min: 1, max: 40 })); }
  if ('birthday' in body) { fields.push('birthday = ?'); vals.push(dateStr(body.birthday, 'Doğum günü', { required: false })); }
  if ('bio' in body) { fields.push('bio = ?'); vals.push(str(body.bio, 'Hakkında', { max: 500, required: false })); }
  if ('color' in body) { fields.push('color = ?'); vals.push(str(body.color, 'Renk', { max: 20, required: false })); }
  if ('avatarMediaId' in body) {
    if (body.avatarMediaId) requireOwnMedia(body.avatarMediaId, user.id, ['photo']);
    fields.push('avatar_media_id = ?');
    vals.push(body.avatarMediaId || null);
  }
  if (fields.length) q.run(`UPDATE users SET ${fields.join(', ')} WHERE id = ?`, ...vals, user.id);
  return meJson(q.get('SELECT * FROM users WHERE id = ?', user.id));
});

// ---------- Profil soruları ----------

route('GET', '/api/content/profile-questions', () => PROFILE_QUESTIONS, { auth: false });
route('GET', '/api/content/interview-questions', () => INTERVIEW_QUESTIONS, { auth: false });

route('GET', '/api/users/:uid', ({ user, params }) => {
  if (!sharesGroup(user.id, params.uid)) throw forbidden('Bu kişiyle ortak bir grubun yok.');
  const u = q.get('SELECT * FROM users WHERE id = ?', params.uid);
  if (!u) throw notFound('Kişi bulunamadı.');
  const answers = Object.fromEntries(
    q.all('SELECT question_key, answer FROM profile_answers WHERE user_id = ?', u.id).map((r) => [r.question_key, r.answer]));
  const interviews = q.all('SELECT year, answers, updated_at FROM interviews WHERE user_id = ? ORDER BY year DESC', u.id)
    .map((r) => ({ year: r.year, answers: parseJson(r.answers, []), updatedAt: r.updated_at }));
  const groups = q.all(
    `SELECT g.id, g.name, g.emoji FROM groups g
     JOIN memberships a ON a.group_id = g.id AND a.user_id = ?
     JOIN memberships b ON b.group_id = g.id AND b.user_id = ?`, u.id, user.id);
  return { user: publicUser(u), answers, interviews, sharedGroups: groups };
});

route('PUT', '/api/me/profile-answers', ({ user, body }) => {
  const answers = body.answers;
  if (!answers || typeof answers !== 'object') throw bad('answers gerekli.');
  const now = nowIso();
  tx(() => {
    for (const [key, val] of Object.entries(answers)) {
      if (!PROFILE_KEYS.has(key)) continue;
      const text = typeof val === 'string' ? val.trim().slice(0, 1000) : '';
      if (text) {
        q.run(`INSERT INTO profile_answers (user_id, question_key, answer, updated_at) VALUES (?,?,?,?)
               ON CONFLICT(user_id, question_key) DO UPDATE SET answer = excluded.answer, updated_at = excluded.updated_at`,
          user.id, key, text, now);
      } else {
        q.run('DELETE FROM profile_answers WHERE user_id = ? AND question_key = ?', user.id, key);
      }
    }
  });
  return { ok: true };
});

// ---------- Doğum günü röportajı ----------

route('PUT', '/api/me/interviews/:year', ({ user, params, body }) => {
  const year = num(params.year, 'Yıl', { int: true, min: 2000, max: 2200 });
  const thisYear = toTurkeyDate().y;
  if (year !== thisYear && year !== thisYear - 1) throw bad('Sadece bu yılın (ya da kaçırdıysan geçen yılın) röportajını cevaplayabilirsin.');
  if (!Array.isArray(body.answers) || body.answers.length !== INTERVIEW_QUESTIONS.length) {
    throw bad(`${INTERVIEW_QUESTIONS.length} cevap gerekli.`);
  }
  const answers = body.answers.map((a, i) => str(a, `${i + 1}. cevap`, { max: 2000 }));
  const existed = q.get('SELECT 1 FROM interviews WHERE user_id = ? AND year = ?', user.id, year);
  q.run(`INSERT INTO interviews (user_id, year, answers, updated_at) VALUES (?,?,?,?)
         ON CONFLICT(user_id, year) DO UPDATE SET answers = excluded.answers, updated_at = excluded.updated_at`,
    user.id, year, JSON.stringify(answers), nowIso());
  if (!existed) {
    for (const g of q.all('SELECT group_id FROM memberships WHERE user_id = ?', user.id)) {
      logEvent({ groupId: g.group_id, actorId: user.id, type: 'interview', refType: 'interview', refId: `${user.id}:${year}`,
        payload: { year, firstAnswer: answers[0] } });
    }
  }
  return { year, answers };
});

// ---------- Gruplar ----------

function inviteCode() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  let s = '';
  for (let i = 0; i < 8; i++) s += alphabet[crypto.randomInt(alphabet.length)];
  return s;
}

function groupJson(g, userId) {
  const role = q.get('SELECT role FROM memberships WHERE group_id = ? AND user_id = ?', g.id, userId)?.role;
  const { c } = q.get('SELECT COUNT(*) AS c FROM memberships WHERE group_id = ?', g.id);
  return {
    id: g.id, name: g.name, emoji: g.emoji, color: g.color,
    inviteCode: g.invite_code, myRole: role || null, memberCount: c, createdAt: g.created_at,
  };
}

route('GET', '/api/groups', ({ user }) =>
  q.all(`SELECT g.* FROM groups g JOIN memberships m ON m.group_id = g.id WHERE m.user_id = ? ORDER BY m.joined_at`, user.id)
    .map((g) => groupJson(g, user.id)));

route('POST', '/api/groups', ({ user, body }) => {
  const name = str(body.name, 'Grup adı', { min: 1, max: 50 });
  const id = newId();
  const now = nowIso();
  tx(() => {
    q.run('INSERT INTO groups (id, name, emoji, color, invite_code, created_by, created_at) VALUES (?,?,?,?,?,?,?)',
      id, name, str(body.emoji, 'Emoji', { max: 16, required: false }) || '🫶',
      str(body.color, 'Renk', { max: 20, required: false }), inviteCode(), user.id, now);
    q.run('INSERT INTO memberships (group_id, user_id, role, joined_at) VALUES (?,?,?,?)', id, user.id, 'admin', now);
  });
  logEvent({ groupId: id, actorId: user.id, type: 'group_created', refType: 'group', refId: id, payload: { name } });
  return groupJson(q.get('SELECT * FROM groups WHERE id = ?', id), user.id);
});

route('GET', '/api/groups/:gid', ({ user, params }) => {
  requireMember(params.gid, user.id);
  const g = q.get('SELECT * FROM groups WHERE id = ?', params.gid);
  const members = q.all(
    'SELECT u.*, m.role, m.joined_at FROM memberships m JOIN users u ON u.id = m.user_id WHERE m.group_id = ? ORDER BY m.joined_at',
    g.id).map((u) => ({ ...publicUser(u), role: u.role, joinedAt: u.joined_at }));
  return { ...groupJson(g, user.id), members };
});

route('PATCH', '/api/groups/:gid', ({ user, params, body }) => {
  requireAdmin(params.gid, user.id);
  if ('name' in body) q.run('UPDATE groups SET name = ? WHERE id = ?', str(body.name, 'Grup adı', { min: 1, max: 50 }), params.gid);
  if ('emoji' in body) q.run('UPDATE groups SET emoji = ? WHERE id = ?', str(body.emoji, 'Emoji', { max: 16, required: false }), params.gid);
  if ('color' in body) q.run('UPDATE groups SET color = ? WHERE id = ?', str(body.color, 'Renk', { max: 20, required: false }), params.gid);
  return groupJson(q.get('SELECT * FROM groups WHERE id = ?', params.gid), user.id);
});

route('POST', '/api/groups/:gid/invite/regenerate', ({ user, params }) => {
  requireAdmin(params.gid, user.id);
  q.run('UPDATE groups SET invite_code = ? WHERE id = ?', inviteCode(), params.gid);
  return groupJson(q.get('SELECT * FROM groups WHERE id = ?', params.gid), user.id);
});

route('POST', '/api/groups/join', ({ user, body, req }) => {
  checkRateLimit(`join:${user.id}`);
  const code = str(body.code, 'Davet kodu', { max: 20 }).toUpperCase().replace(/[^A-Z0-9]/g, '');
  const g = q.get('SELECT * FROM groups WHERE invite_code = ?', code);
  if (!g) throw notFound('Bu davet kodu geçersiz.');
  const already = q.get('SELECT 1 FROM memberships WHERE group_id = ? AND user_id = ?', g.id, user.id);
  if (!already) {
    q.run('INSERT INTO memberships (group_id, user_id, role, joined_at) VALUES (?,?,?,?)', g.id, user.id, 'member', nowIso());
    logEvent({ groupId: g.id, actorId: user.id, type: 'member_joined', refType: 'group', refId: g.id, payload: {} });
  }
  void req;
  return groupJson(g, user.id);
});

route('POST', '/api/groups/:gid/members/:uid/role', ({ user, params, body }) => {
  requireAdmin(params.gid, user.id);
  const role = oneOf(body.role, 'Rol', ['admin', 'member']);
  requireMember(params.gid, params.uid);
  if (role === 'member') {
    const { c } = q.get("SELECT COUNT(*) AS c FROM memberships WHERE group_id = ? AND role = 'admin'", params.gid);
    if (c <= 1 && params.uid === user.id) throw bad('Grupta en az bir yönetici kalmalı.');
  }
  q.run('UPDATE memberships SET role = ? WHERE group_id = ? AND user_id = ?', role, params.gid, params.uid);
  return { ok: true };
});

route('DELETE', '/api/groups/:gid/members/:uid', ({ user, params }) => {
  const self = params.uid === 'me' || params.uid === user.id;
  const uid = self ? user.id : params.uid;
  if (self) requireMember(params.gid, user.id);
  else requireAdmin(params.gid, user.id);
  const members = memberIds(params.gid);
  if (!members.includes(uid)) throw notFound('Üye bulunamadı.');
  const role = q.get('SELECT role FROM memberships WHERE group_id = ? AND user_id = ?', params.gid, uid).role;
  if (role === 'admin' && members.length > 1) {
    const { c } = q.get("SELECT COUNT(*) AS c FROM memberships WHERE group_id = ? AND role = 'admin'", params.gid);
    if (c <= 1) throw bad('Ayrılmadan önce başka birini yönetici yap.');
  }
  q.run('DELETE FROM memberships WHERE group_id = ? AND user_id = ?', params.gid, uid);
  return { ok: true };
});

// ---------- Medya ----------

route('POST', '/api/media', (ctx) => handleUpload(ctx, requireMember), { raw: true });
route('POST', '/api/media/:id/thumb', (ctx) => handleThumbUpload(ctx), { raw: true });
route('GET', '/api/media/:id', ({ user, params }) => {
  const m = q.get('SELECT * FROM media WHERE id = ?', params.id);
  if (!m) throw notFound();
  if (m.group_id) requireMember(m.group_id, user.id);
  else if (!sharesGroup(user.id, m.owner_id)) throw forbidden();
  return mediaJson(m);
});

// ---------- Tepkiler ve yorumlar (her modülde ortak) ----------

const TARGET_TABLES = {
  item: { table: 'capsule_items', group: 'SELECT c.group_id FROM capsule_items i JOIN capsules c ON c.id = i.capsule_id WHERE i.id = ?' },
  capsule: { group: 'SELECT group_id FROM capsules WHERE id = ?' },
  joke: { group: 'SELECT group_id FROM jokes WHERE id = ?' },
  session: { group: 'SELECT g.group_id FROM game_sessions s JOIN games g ON g.id = s.game_id WHERE s.id = ?' },
  voice: { group: 'SELECT group_id FROM voice_entries WHERE id = ?' },
  video: { group: 'SELECT d.group_id FROM special_videos v JOIN special_days d ON d.id = v.special_day_id WHERE v.id = ?' },
  task: { group: 'SELECT group_id FROM tasks WHERE id = ?' },
  event: { group: 'SELECT group_id FROM events WHERE id = ?' },
};

function requireTarget(type, id, userId) {
  const t = TARGET_TABLES[type];
  if (!t) throw bad('Geçersiz hedef türü.');
  const row = q.get(t.group, id);
  if (!row) throw notFound();
  requireMember(row.group_id, userId);
}

route('POST', '/api/reactions', ({ user, body }) => {
  const type = str(body.targetType, 'Hedef türü', { max: 20 });
  const id = str(body.targetId, 'Hedef', { max: 100 });
  const emoji = str(body.emoji, 'Emoji', { max: 16 });
  requireTarget(type, id, user.id);
  const exists = q.get('SELECT 1 FROM reactions WHERE target_type = ? AND target_id = ? AND user_id = ? AND emoji = ?', type, id, user.id, emoji);
  if (exists) q.run('DELETE FROM reactions WHERE target_type = ? AND target_id = ? AND user_id = ? AND emoji = ?', type, id, user.id, emoji);
  else q.run('INSERT INTO reactions (target_type, target_id, user_id, emoji, created_at) VALUES (?,?,?,?,?)', type, id, user.id, emoji, nowIso());
  return socialSummary(type, id, user.id);
});

route('GET', '/api/comments', ({ user, query }) => {
  const type = query.get('targetType');
  const id = query.get('targetId');
  requireTarget(type, id, user.id);
  return q.all('SELECT * FROM comments WHERE target_type = ? AND target_id = ? ORDER BY created_at', type, id)
    .map((c) => ({ id: c.id, text: c.text, user: publicUser(c.user_id), createdAt: c.created_at }));
});

route('POST', '/api/comments', ({ user, body }) => {
  const type = str(body.targetType, 'Hedef türü', { max: 20 });
  const id = str(body.targetId, 'Hedef', { max: 100 });
  const text = str(body.text, 'Yorum', { min: 1, max: 1000 });
  requireTarget(type, id, user.id);
  const cid = newId();
  q.run('INSERT INTO comments (id, target_type, target_id, user_id, text, created_at) VALUES (?,?,?,?,?,?)', cid, type, id, user.id, text, nowIso());
  return { id: cid, text, user: publicUser(user), createdAt: nowIso() };
});

route('DELETE', '/api/comments/:id', ({ user, params }) => {
  const c = q.get('SELECT * FROM comments WHERE id = ?', params.id);
  if (!c) throw notFound();
  if (c.user_id !== user.id) throw forbidden('Sadece kendi yorumunu silebilirsin.');
  q.run('DELETE FROM comments WHERE id = ?', c.id);
  return { ok: true };
});
