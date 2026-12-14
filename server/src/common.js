import { q } from './db.js';
import { mediaJson } from './media.js';
import { forbidden, newId, notFound, nowIso, parseJson } from './util.js';

export function requireMember(groupId, userId) {
  const m = q.get('SELECT role FROM memberships WHERE group_id = ? AND user_id = ?', groupId, userId);
  if (!m) {
    if (!q.get('SELECT 1 FROM groups WHERE id = ?', groupId)) throw notFound('Grup bulunamadı.');
    throw forbidden('Bu grubun üyesi değilsin.');
  }
  return m.role;
}

export function requireAdmin(groupId, userId) {
  if (requireMember(groupId, userId) !== 'admin') throw forbidden('Bunu sadece grup yöneticisi yapabilir.');
}

/** Bir satırın grubunu bul ve üyelik kontrolü yap. */
export function loadInGroup(table, id, userId, label = 'Kayıt') {
  const row = q.get(`SELECT * FROM ${table} WHERE id = ?`, id);
  if (!row) throw notFound(`${label} bulunamadı.`);
  requireMember(row.group_id, userId);
  return row;
}

export function memberIds(groupId) {
  return q.all('SELECT user_id FROM memberships WHERE group_id = ? ORDER BY joined_at', groupId).map((r) => r.user_id);
}

export function userGroups(userId) {
  return q.all('SELECT group_id FROM memberships WHERE user_id = ?', userId).map((r) => r.group_id);
}

export function sharesGroup(a, b) {
  if (a === b) return true;
  return !!q.get(
    `SELECT 1 FROM memberships m1 JOIN memberships m2 ON m1.group_id = m2.group_id
     WHERE m1.user_id = ? AND m2.user_id = ? LIMIT 1`, a, b);
}

export function publicUser(u) {
  if (!u) return null;
  if (typeof u === 'string') u = q.get('SELECT * FROM users WHERE id = ?', u);
  if (!u) return null;
  return {
    id: u.id,
    username: u.username,
    displayName: u.display_name,
    birthday: u.birthday,
    bio: u.bio,
    color: u.color,
    avatar: u.avatar_media_id ? mediaJson(u.avatar_media_id) : null,
  };
}

/** Zaman tüneli kaydı. payload küçük bir özet; medya kimlikleri okunurken adrese dönüştürülür. */
export function logEvent({ groupId, actorId, type, refType, refId, payload = {}, occurredAt }) {
  const now = nowIso();
  q.run(`INSERT INTO events (id, group_id, actor_id, type, ref_type, ref_id, payload, occurred_at, created_at)
         VALUES (?,?,?,?,?,?,?,?,?)`,
    newId(), groupId, actorId || null, type, refType || null, refId || null, JSON.stringify(payload), occurredAt || now, now);
}

export function deleteEvents(refType, refId) {
  q.run('DELETE FROM events WHERE ref_type = ? AND ref_id = ?', refType, refId);
}

export function eventJson(e) {
  const payload = parseJson(e.payload, {});
  if (payload.mediaId) payload.media = mediaJson(payload.mediaId);
  if (Array.isArray(payload.mediaIds)) payload.media = payload.mediaIds.map((id) => mediaJson(id)).filter(Boolean);
  return {
    id: e.id,
    groupId: e.group_id,
    type: e.type,
    refType: e.ref_type,
    refId: e.ref_id,
    actor: e.actor_id ? publicUser(e.actor_id) : null,
    payload,
    occurredAt: e.occurred_at,
    createdAt: e.created_at,
  };
}

/** Tepki ve yorum özetleri (kapsül ögeleri, şakalar vb. için). */
export function socialSummary(targetType, targetId, userId) {
  const reactions = q.all(
    'SELECT emoji, COUNT(*) AS count, SUM(user_id = ?) AS mine FROM reactions WHERE target_type = ? AND target_id = ? GROUP BY emoji ORDER BY count DESC',
    userId, targetType, targetId);
  const { c } = q.get('SELECT COUNT(*) AS c FROM comments WHERE target_type = ? AND target_id = ?', targetType, targetId);
  return { reactions: reactions.map((r) => ({ emoji: r.emoji, count: r.count, mine: !!r.mine })), commentCount: c };
}
