// Anı odaklı modüller: kapsüller, zaman tüneli, geçen yıl bugün, özel günler, ses günlüğü, şakalar, haftalık soru.
import { route } from '../router.js';
import { q, tx } from '../db.js';
import {
  deleteEvents, eventJson, loadInGroup, logEvent, memberIds, publicUser, requireMember, socialSummary,
} from '../common.js';
import { deleteMediaFiles, mediaJson, requireOwnMedia } from '../media.js';
import { WEEKLY_QUESTIONS } from '../content.js';
import {
  bad, dateStr, forbidden, hashInt, isoDateTime, isoWeek, newId, notFound, nowIso, oneOf, str,
  todayStr, toTurkeyDate, WEEK_RE, weekRange,
} from '../util.js';

// ---------- Kapsüller ----------

function isLocked(c) {
  return !!c.unlock_at && Date.parse(c.unlock_at) > Date.now();
}

function capsuleJson(c, userId) {
  const stats = q.get(
    `SELECT COUNT(*) AS items, SUM(type = 'photo') AS photos, SUM(type = 'video') AS videos, SUM(type = 'note') AS notes,
            COUNT(DISTINCT author_id) AS contributors, SUM(author_id = ?) AS mine
     FROM capsule_items WHERE capsule_id = ?`, userId, c.id);
  const locked = isLocked(c);
  let cover = null;
  if (!locked) {
    cover = c.cover_media_id ? mediaJson(c.cover_media_id) : null;
    if (!cover) {
      const first = q.get(`SELECT media_id FROM capsule_items WHERE capsule_id = ? AND type IN ('photo','video') ORDER BY created_at DESC LIMIT 1`, c.id);
      cover = first ? mediaJson(first.media_id) : null;
    }
  }
  return {
    id: c.id, groupId: c.group_id, title: c.title, description: c.description, emoji: c.emoji,
    startDate: c.start_date, endDate: c.end_date, location: c.location,
    unlockAt: c.unlock_at, locked, cover,
    itemCount: stats.items || 0, photoCount: stats.photos || 0, videoCount: stats.videos || 0, noteCount: stats.notes || 0,
    contributorCount: stats.contributors || 0, myItemCount: stats.mine || 0,
    createdBy: publicUser(c.created_by), createdAt: c.created_at,
  };
}

function itemJson(i, userId) {
  return {
    id: i.id, capsuleId: i.capsule_id, type: i.type, text: i.text, location: i.location,
    takenAt: i.taken_at, createdAt: i.created_at, author: publicUser(i.author_id),
    media: i.media_id ? mediaJson(i.media_id) : null,
    ...socialSummary('item', i.id, userId),
  };
}

function capsuleFields(body, partial) {
  const f = {};
  if (!partial || 'title' in body) f.title = str(body.title, 'Başlık', { min: 1, max: 80 });
  if (!partial || 'description' in body) f.description = str(body.description, 'Açıklama', { max: 2000, required: false });
  if (!partial || 'emoji' in body) f.emoji = str(body.emoji, 'Emoji', { max: 16, required: false });
  if (!partial || 'startDate' in body) f.start_date = dateStr(body.startDate, 'Başlangıç', { required: false });
  if (!partial || 'endDate' in body) f.end_date = dateStr(body.endDate, 'Bitiş', { required: false });
  if (!partial || 'location' in body) f.location = str(body.location, 'Konum', { max: 120, required: false });
  if (!partial || 'unlockAt' in body) f.unlock_at = isoDateTime(body.unlockAt, 'Açılış tarihi', { required: false });
  if ('coverMediaId' in body) f.cover_media_id = body.coverMediaId || null;
  if (f.start_date && f.end_date && f.end_date < f.start_date) throw bad('Bitiş tarihi başlangıçtan önce olamaz.');
  return f;
}

route('GET', '/api/groups/:gid/capsules', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all('SELECT * FROM capsules WHERE group_id = ? ORDER BY COALESCE(start_date, substr(created_at,1,10)) DESC', params.gid)
    .map((c) => capsuleJson(c, user.id));
});

route('POST', '/api/groups/:gid/capsules', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const f = capsuleFields(body, false);
  if (f.unlock_at && Date.parse(f.unlock_at) <= Date.now()) throw bad('Zaman kapsülünün açılış tarihi gelecekte olmalı.');
  const id = newId();
  q.run(`INSERT INTO capsules (id, group_id, title, description, emoji, cover_media_id, start_date, end_date, location, unlock_at, created_by, created_at)
         VALUES (?,?,?,?,?,?,?,?,?,?,?,?)`,
    id, params.gid, f.title, f.description, f.emoji || '📸', f.cover_media_id || null, f.start_date, f.end_date, f.location, f.unlock_at, user.id, nowIso());
  logEvent({ groupId: params.gid, actorId: user.id, type: f.unlock_at ? 'time_capsule_created' : 'capsule_created',
    refType: 'capsule', refId: id, payload: { capsuleId: id, title: f.title, emoji: f.emoji || '📸', unlockAt: f.unlock_at },
    occurredAt: f.start_date ? new Date(f.start_date + 'T12:00:00Z').toISOString() : undefined });
  return capsuleJson(q.get('SELECT * FROM capsules WHERE id = ?', id), user.id);
});

route('GET', '/api/capsules/:cid', ({ user, params }) => {
  const c = loadInGroup('capsules', params.cid, user.id, 'Kapsül');
  const json = capsuleJson(c, user.id);
  json.items = json.locked ? [] :
    q.all('SELECT * FROM capsule_items WHERE capsule_id = ? ORDER BY COALESCE(taken_at, created_at)', c.id).map((i) => itemJson(i, user.id));
  json.contributors = q.all('SELECT DISTINCT author_id FROM capsule_items WHERE capsule_id = ?', c.id).map((r) => publicUser(r.author_id));
  return json;
});

route('PATCH', '/api/capsules/:cid', ({ user, params, body }) => {
  const c = loadInGroup('capsules', params.cid, user.id, 'Kapsül');
  if (c.created_by !== user.id) throw forbidden('Kapsülü sadece oluşturan düzenleyebilir.');
  const f = capsuleFields(body, true);
  if ('unlock_at' in f && isLocked(c) && f.unlock_at !== c.unlock_at) throw bad('Kilitli bir zaman kapsülünün açılış tarihi değiştirilemez.');
  if (f.cover_media_id) {
    const m = q.get('SELECT group_id FROM media WHERE id = ?', f.cover_media_id);
    if (!m || m.group_id !== c.group_id) throw bad('Kapak bu gruptan bir fotoğraf olmalı.');
  }
  const keys = Object.keys(f);
  if (keys.length) q.run(`UPDATE capsules SET ${keys.map((k) => `${k} = ?`).join(', ')} WHERE id = ?`, ...keys.map((k) => f[k]), c.id);
  return capsuleJson(q.get('SELECT * FROM capsules WHERE id = ?', c.id), user.id);
});

route('DELETE', '/api/capsules/:cid', ({ user, params }) => {
  const c = loadInGroup('capsules', params.cid, user.id, 'Kapsül');
  if (c.created_by !== user.id) throw forbidden('Kapsülü sadece oluşturan silebilir.');
  const items = q.all('SELECT id, media_id FROM capsule_items WHERE capsule_id = ?', c.id);
  tx(() => {
    for (const i of items) {
      deleteEvents('item', i.id);
      if (i.media_id) deleteMediaFiles(i.media_id);
    }
    deleteEvents('capsule', c.id);
    q.run('DELETE FROM capsules WHERE id = ?', c.id);
  });
  return { ok: true };
});

route('POST', '/api/capsules/:cid/items', ({ user, params, body }) => {
  const c = loadInGroup('capsules', params.cid, user.id, 'Kapsül');
  const type = oneOf(body.type, 'Tür', ['photo', 'video', 'note', 'audio']);
  let mediaId = null;
  if (type !== 'note') {
    const m = requireOwnMedia(body.mediaId, user.id, [type]);
    if (m.group_id !== c.group_id) throw bad('Medya bu gruba yüklenmeli.');
    mediaId = m.id;
  }
  const text = str(body.text, type === 'note' ? 'Not' : 'Açıklama', { max: 5000, required: type === 'note' });
  const takenAt = isoDateTime(body.takenAt, 'Çekim tarihi', { required: false });
  const id = newId();
  q.run(`INSERT INTO capsule_items (id, capsule_id, author_id, type, media_id, text, location, taken_at, created_at)
         VALUES (?,?,?,?,?,?,?,?,?)`,
    id, c.id, user.id, type, mediaId, text, str(body.location, 'Konum', { max: 120, required: false }), takenAt, nowIso());
  // Kilitli zaman kapsülüne eklenenler tünelde içerik göstermez.
  logEvent({ groupId: c.group_id, actorId: user.id, type: isLocked(c) ? 'time_capsule_item' : 'capsule_item',
    refType: 'item', refId: id,
    payload: isLocked(c) ? { capsuleId: c.id, title: c.title } : { capsuleId: c.id, title: c.title, itemType: type, mediaId, text: text?.slice(0, 280) },
    occurredAt: takenAt || undefined });
  return itemJson(q.get('SELECT * FROM capsule_items WHERE id = ?', id), user.id);
});

route('DELETE', '/api/items/:iid', ({ user, params }) => {
  const i = q.get('SELECT i.*, c.group_id, c.created_by AS capsule_owner FROM capsule_items i JOIN capsules c ON c.id = i.capsule_id WHERE i.id = ?', params.iid);
  if (!i) throw notFound();
  requireMember(i.group_id, user.id);
  if (i.author_id !== user.id && i.capsule_owner !== user.id) throw forbidden('Sadece kendi eklediğini silebilirsin.');
  tx(() => {
    deleteEvents('item', i.id);
    if (i.media_id) deleteMediaFiles(i.media_id);
    q.run('DELETE FROM capsule_items WHERE id = ?', i.id);
  });
  return { ok: true };
});

// ---------- Zaman tüneli, geçen yıl bugün, yıl özeti ----------

route('GET', '/api/groups/:gid/timeline', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const limit = Math.min(Number(query.get('limit')) || 30, 100);
  const before = query.get('before');
  const type = query.get('type');
  const rows = q.all(
    `SELECT * FROM events WHERE group_id = ? AND (? IS NULL OR occurred_at < ?) AND (? IS NULL OR type = ?)
     ORDER BY occurred_at DESC LIMIT ?`, params.gid, before, before, type, type, limit);
  return { events: rows.map(eventJson), nextBefore: rows.length === limit ? rows[rows.length - 1].occurred_at : null };
});

route('GET', '/api/groups/:gid/on-this-day', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const today = query.get('date') || todayStr();
  const md = today.slice(5);
  const rows = q.all(
    `SELECT * FROM events WHERE group_id = ? AND strftime('%m-%d', occurred_at) = ? AND substr(occurred_at,1,4) < ?
     AND type IN ('capsule_item','capsule_created','game_session','special_video','joke','plan_done','interview','voice_entry','weekly_answer')
     ORDER BY occurred_at DESC LIMIT 50`, params.gid, md, today.slice(0, 4));
  const byYear = {};
  for (const r of rows) {
    const y = r.occurred_at.slice(0, 4);
    (byYear[y] ||= []).push(eventJson(r));
  }
  // Bugün açılan zaman kapsülleri
  const unlocked = q.all(`SELECT * FROM capsules WHERE group_id = ? AND unlock_at IS NOT NULL AND substr(unlock_at,1,10) = ?`, params.gid, today)
    .map((c) => capsuleJson(c, user.id));
  return {
    date: today,
    years: Object.entries(byYear).map(([year, events]) => ({ year: Number(year), yearsAgo: Number(today.slice(0, 4)) - Number(year), events })),
    unlockedCapsules: unlocked,
  };
});

route('GET', '/api/groups/:gid/wrapped', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const year = Number(query.get('year')) || toTurkeyDate().y;
  const from = `${year}-01-01`;
  const to = `${year + 1}-01-01`;
  const gid = params.gid;
  const members = memberIds(gid);
  const inMembers = members.map(() => '?').join(',') || "''";
  const one = (sql, ...p) => q.get(sql, ...p) || {};
  const media = one(
    `SELECT SUM(i.type='photo') AS photos, SUM(i.type='video') AS videos, SUM(i.type='note') AS notes, COUNT(*) AS items
     FROM capsule_items i JOIN capsules c ON c.id = i.capsule_id WHERE c.group_id = ? AND i.created_at >= ? AND i.created_at < ?`, gid, from, to);
  const topContributor = one(
    `SELECT i.author_id AS id, COUNT(*) AS n FROM capsule_items i JOIN capsules c ON c.id = i.capsule_id
     WHERE c.group_id = ? AND i.created_at >= ? AND i.created_at < ? GROUP BY i.author_id ORDER BY n DESC LIMIT 1`, gid, from, to);
  const topCapsule = one(
    `SELECT c.id, c.title, c.emoji, COUNT(i.id) AS n FROM capsules c JOIN capsule_items i ON i.capsule_id = c.id
     WHERE c.group_id = ? AND i.created_at >= ? AND i.created_at < ? GROUP BY c.id ORDER BY n DESC LIMIT 1`, gid, from, to);
  const capsules = one(`SELECT COUNT(*) AS n FROM capsules WHERE group_id = ? AND created_at >= ? AND created_at < ?`, gid, from, to);
  const games = one(
    `SELECT COUNT(*) AS n FROM game_sessions s JOIN games g ON g.id = s.game_id WHERE g.group_id = ? AND s.played_at >= ? AND s.played_at < ?`, gid, from, to);
  const topWinner = one(
    `SELECT r.user_id AS id, COUNT(*) AS n FROM game_results r JOIN game_sessions s ON s.id = r.session_id JOIN games g ON g.id = s.game_id
     WHERE g.group_id = ? AND r.rank = 1 AND s.played_at >= ? AND s.played_at < ? GROUP BY r.user_id ORDER BY n DESC LIMIT 1`, gid, from, to);
  const topGame = one(
    `SELECT g.name, g.emoji, COUNT(*) AS n FROM game_sessions s JOIN games g ON g.id = s.game_id
     WHERE g.group_id = ? AND s.played_at >= ? AND s.played_at < ? GROUP BY g.id ORDER BY n DESC LIMIT 1`, gid, from, to);
  const sport = one(
    `SELECT SUM(CASE WHEN unit='km' THEN amount ELSE 0 END) AS km, SUM(CASE WHEN unit='dk' THEN amount ELSE 0 END) AS minutes, COUNT(*) AS n
     FROM activities WHERE user_id IN (${inMembers}) AND date >= ? AND date < ?`, ...members, from, to);
  const topAthlete = one(
    `SELECT user_id AS id, COUNT(*) AS n FROM activities WHERE user_id IN (${inMembers}) AND date >= ? AND date < ?
     GROUP BY user_id ORDER BY n DESC LIMIT 1`, ...members, from, to);
  const voice = one(`SELECT COUNT(*) AS n FROM voice_entries WHERE group_id = ? AND created_at >= ? AND created_at < ?`, gid, from, to);
  const jokes = one(`SELECT COUNT(*) AS n FROM jokes WHERE group_id = ? AND created_at >= ? AND created_at < ?`, gid, from, to);
  const plans = one(`SELECT COUNT(*) AS n FROM plan_rsvps r JOIN plans p ON p.id = r.plan_id WHERE p.group_id = ? AND r.status = 'yes' AND r.date >= ? AND r.date < ?`, gid, from, to);
  const tasks = one(`SELECT COUNT(*) AS n FROM tasks WHERE group_id = ? AND done_at IS NOT NULL AND month >= ? AND month < ?`, gid, `${year}-01`, `${year + 1}-01`);
  const specials = one(`SELECT COUNT(*) AS n FROM special_videos v JOIN special_days d ON d.id = v.special_day_id WHERE d.group_id = ? AND d.date >= ? AND d.date < ?`, gid, from, to);
  const mostActive = one(
    `SELECT actor_id AS id, COUNT(*) AS n FROM events WHERE group_id = ? AND actor_id IS NOT NULL AND created_at >= ? AND created_at < ?
     GROUP BY actor_id ORDER BY n DESC LIMIT 1`, gid, from, to);
  const busiestMonth = one(
    `SELECT substr(occurred_at,1,7) AS month, COUNT(*) AS n FROM events WHERE group_id = ? AND occurred_at >= ? AND occurred_at < ?
     GROUP BY month ORDER BY n DESC LIMIT 1`, gid, from, to);
  const withUser = (r) => (r.id ? { user: publicUser(r.id), count: r.n } : null);
  return {
    year,
    photos: media.photos || 0, videos: media.videos || 0, notes: media.notes || 0, capsules: capsules.n || 0,
    topContributor: withUser(topContributor),
    topCapsule: topCapsule.id ? { id: topCapsule.id, title: topCapsule.title, emoji: topCapsule.emoji, count: topCapsule.n } : null,
    gamesPlayed: games.n || 0, topWinner: withUser(topWinner), topGame: topGame.name ? { name: topGame.name, emoji: topGame.emoji, count: topGame.n } : null,
    sportKm: Math.round((sport.km || 0) * 10) / 10, sportMinutes: Math.round(sport.minutes || 0), sportSessions: sport.n || 0,
    topAthlete: withUser(topAthlete),
    voiceEntries: voice.n || 0, jokes: jokes.n || 0, planAttendances: plans.n || 0, tasksDone: tasks.n || 0, specialVideos: specials.n || 0,
    mostActive: withUser(mostActive), busiestMonth: busiestMonth.month || null,
  };
});

// ---------- Özel günler ve 60 sn videolar ----------

/** Üyelerin doğum günlerini bu yıl ve gelecek yıl için kendiliğinden özel gün yapar. */
function ensureBirthdays(groupId) {
  const y = toTurkeyDate().y;
  const users = q.all('SELECT u.id, u.display_name, u.birthday FROM memberships m JOIN users u ON u.id = m.user_id WHERE m.group_id = ? AND u.birthday IS NOT NULL', groupId);
  for (const u of users) {
    for (const year of [y, y + 1]) {
      let md = u.birthday.slice(5);
      if (md === '02-29' && !(year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0))) md = '02-28';
      q.run(`INSERT OR IGNORE INTO special_days (id, group_id, kind, title, emoji, date, honoree_id, created_by, created_at)
             VALUES (?,?,?,?,?,?,?,?,?)`, newId(), groupId, 'birthday', `${u.display_name} doğum günü`, '🎂', `${year}-${md}`, u.id, null, nowIso());
    }
  }
}

function specialJson(d, userId, withVideos) {
  const today = todayStr();
  const isHonoree = d.honoree_id === userId;
  // Sürpriz: kutlanan kişi videoları ancak o gün gelince görür.
  const revealed = !isHonoree || d.date <= today;
  const videos = q.all('SELECT * FROM special_videos WHERE special_day_id = ? ORDER BY created_at', d.id);
  const json = {
    id: d.id, groupId: d.group_id, kind: d.kind, title: d.title, emoji: d.emoji, date: d.date,
    honoree: d.honoree_id ? publicUser(d.honoree_id) : null,
    videoCount: videos.length, myVideo: !!videos.find((v) => v.user_id === userId), revealed,
    isPast: d.date < today, isToday: d.date === today,
    contributors: videos.map((v) => publicUser(v.user_id)),
  };
  if (withVideos) {
    json.videos = videos
      .filter((v) => revealed || v.user_id === userId)
      .map((v) => ({ id: v.id, user: publicUser(v.user_id), message: v.message, media: mediaJson(v.media_id), createdAt: v.created_at,
        ...socialSummary('video', v.id, userId) }));
  }
  return json;
}

route('GET', '/api/groups/:gid/special-days', ({ user, params }) => {
  requireMember(params.gid, user.id);
  ensureBirthdays(params.gid);
  const today = todayStr();
  const all = q.all('SELECT * FROM special_days WHERE group_id = ? ORDER BY date', params.gid);
  const upcoming = all.filter((d) => d.date >= today).slice(0, 30).map((d) => specialJson(d, user.id, false));
  const past = all.filter((d) => d.date < today).reverse().filter((d) =>
    d.kind !== 'birthday' || q.get('SELECT 1 FROM special_videos WHERE special_day_id = ?', d.id)).slice(0, 50)
    .map((d) => specialJson(d, user.id, false));
  return { upcoming, past };
});

route('POST', '/api/groups/:gid/special-days', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const kind = oneOf(body.kind || 'celebration', 'Tür', ['celebration', 'achievement', 'anniversary', 'other']);
  const title = str(body.title, 'Başlık', { min: 1, max: 80 });
  const date = dateStr(body.date, 'Tarih');
  let honoree = null;
  if (body.honoreeId) {
    requireMember(params.gid, body.honoreeId);
    honoree = body.honoreeId;
  }
  const id = newId();
  q.run(`INSERT INTO special_days (id, group_id, kind, title, emoji, date, honoree_id, created_by, created_at) VALUES (?,?,?,?,?,?,?,?,?)`,
    id, params.gid, kind, title, str(body.emoji, 'Emoji', { max: 16, required: false }) || '🎉', date, honoree, user.id, nowIso());
  logEvent({ groupId: params.gid, actorId: user.id, type: 'special_day', refType: 'special', refId: id,
    payload: { title, date, emoji: body.emoji || '🎉', honoreeId: honoree }, occurredAt: new Date(date + 'T12:00:00Z').toISOString() });
  return specialJson(q.get('SELECT * FROM special_days WHERE id = ?', id), user.id, true);
});

route('GET', '/api/special-days/:sid', ({ user, params }) => {
  const d = loadInGroup('special_days', params.sid, user.id, 'Özel gün');
  return specialJson(d, user.id, true);
});

route('DELETE', '/api/special-days/:sid', ({ user, params }) => {
  const d = loadInGroup('special_days', params.sid, user.id, 'Özel gün');
  if (d.kind === 'birthday' || d.created_by !== user.id) throw forbidden('Bu özel günü silemezsin.');
  const vids = q.all('SELECT id, media_id FROM special_videos WHERE special_day_id = ?', d.id);
  tx(() => {
    for (const v of vids) { deleteEvents('video', v.id); deleteMediaFiles(v.media_id); }
    deleteEvents('special', d.id);
    q.run('DELETE FROM special_days WHERE id = ?', d.id);
  });
  return { ok: true };
});

route('POST', '/api/special-days/:sid/videos', ({ user, params, body }) => {
  const d = loadInGroup('special_days', params.sid, user.id, 'Özel gün');
  if (d.honoree_id === user.id) throw bad('Kendi özel günün için video çekemezsin, sürprizi bozma!');
  const m = requireOwnMedia(body.mediaId, user.id, ['video']);
  if (m.group_id !== d.group_id) throw bad('Video bu gruba yüklenmeli.');
  if (m.duration && m.duration > 62) throw bad('Video en fazla 60 saniye olabilir.');
  const old = q.get('SELECT * FROM special_videos WHERE special_day_id = ? AND user_id = ?', d.id, user.id);
  const id = old?.id || newId();
  tx(() => {
    if (old) {
      if (old.media_id !== m.id) deleteMediaFiles(old.media_id);
      q.run('UPDATE special_videos SET media_id = ?, message = ?, created_at = ? WHERE id = ?', m.id, str(body.message, 'Mesaj', { max: 500, required: false }), nowIso(), id);
      deleteEvents('video', id);
    } else {
      q.run('INSERT INTO special_videos (id, special_day_id, user_id, media_id, message, created_at) VALUES (?,?,?,?,?,?)',
        id, d.id, user.id, m.id, str(body.message, 'Mesaj', { max: 500, required: false }), nowIso());
    }
  });
  logEvent({ groupId: d.group_id, actorId: user.id, type: 'special_video', refType: 'video', refId: id,
    payload: { specialDayId: d.id, title: d.title, emoji: d.emoji, honoreeId: d.honoree_id },
    occurredAt: new Date(d.date + 'T12:00:00Z').toISOString() });
  return specialJson(d, user.id, true);
});

// ---------- Haftalık 90 sn ses günlüğü ----------

route('GET', '/api/groups/:gid/voice', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const current = isoWeek();
  const week = query.get('week') || current;
  if (!WEEK_RE.test(week)) throw bad('Hafta biçimi 2026-W50 gibi olmalı.');
  const entries = q.all('SELECT * FROM voice_entries WHERE group_id = ? AND week = ? ORDER BY created_at', params.gid, week);
  const mine = entries.find((e) => e.user_id === user.id);
  // Herkes kendi kaydını atınca dinleyebilir; hafta bitince herkese açılır.
  const revealed = !!mine || week < current;
  const members = memberIds(params.gid);
  return {
    week, current: week === current, range: weekRange(week), revealed,
    submitted: entries.map((e) => publicUser(e.user_id)),
    waiting: members.filter((id) => !entries.find((e) => e.user_id === id)).map((id) => publicUser(id)),
    entries: revealed ? entries.map((e) => ({
      id: e.id, user: publicUser(e.user_id), mood: e.mood, media: mediaJson(e.media_id), createdAt: e.created_at,
      ...socialSummary('voice', e.id, user.id),
    })) : [],
  };
});

route('GET', '/api/groups/:gid/voice/weeks', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all(`SELECT week, COUNT(*) AS count, SUM(user_id = ?) AS mine FROM voice_entries WHERE group_id = ? GROUP BY week ORDER BY week DESC LIMIT 104`,
    user.id, params.gid).map((r) => ({ week: r.week, count: r.count, mine: !!r.mine, range: weekRange(r.week) }));
});

route('POST', '/api/groups/:gid/voice', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const m = requireOwnMedia(body.mediaId, user.id, ['audio']);
  if (m.group_id !== params.gid) throw bad('Kayıt bu gruba yüklenmeli.');
  if (m.duration && m.duration > 92) throw bad('Ses kaydı en fazla 90 saniye olabilir.');
  const week = isoWeek();
  const mood = str(body.mood, 'Ruh hali', { max: 16, required: false });
  const old = q.get('SELECT * FROM voice_entries WHERE group_id = ? AND user_id = ? AND week = ?', params.gid, user.id, week);
  const id = old?.id || newId();
  tx(() => {
    if (old) {
      if (old.media_id !== m.id) deleteMediaFiles(old.media_id);
      q.run('UPDATE voice_entries SET media_id = ?, mood = ?, created_at = ? WHERE id = ?', m.id, mood, nowIso(), id);
    } else {
      q.run('INSERT INTO voice_entries (id, group_id, user_id, week, media_id, mood, created_at) VALUES (?,?,?,?,?,?,?)',
        id, params.gid, user.id, week, m.id, mood, nowIso());
      logEvent({ groupId: params.gid, actorId: user.id, type: 'voice_entry', refType: 'voice', refId: id, payload: { week, mood } });
    }
  });
  return { ok: true, week };
});

// ---------- İç şakalar ve sözlük ----------

function jokeJson(j, userId) {
  return {
    id: j.id, groupId: j.group_id, title: j.title, story: j.story, quote: j.quote, emoji: j.emoji,
    saidBy: j.said_by ? publicUser(j.said_by) : null, createdBy: publicUser(j.created_by), createdAt: j.created_at,
    ...socialSummary('joke', j.id, userId),
  };
}

route('GET', '/api/groups/:gid/jokes', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all('SELECT * FROM jokes WHERE group_id = ? ORDER BY created_at DESC', params.gid).map((j) => jokeJson(j, user.id));
});

route('POST', '/api/groups/:gid/jokes', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const title = str(body.title, 'Başlık', { min: 1, max: 100 });
  let saidBy = null;
  if (body.saidById) { requireMember(params.gid, body.saidById); saidBy = body.saidById; }
  const id = newId();
  q.run('INSERT INTO jokes (id, group_id, title, story, quote, said_by, emoji, created_by, created_at) VALUES (?,?,?,?,?,?,?,?,?)',
    id, params.gid, title, str(body.story, 'Hikâye', { max: 3000, required: false }), str(body.quote, 'Söz', { max: 500, required: false }),
    saidBy, str(body.emoji, 'Emoji', { max: 16, required: false }) || '😂', user.id, nowIso());
  logEvent({ groupId: params.gid, actorId: user.id, type: 'joke', refType: 'joke', refId: id, payload: { title, quote: body.quote || null } });
  return jokeJson(q.get('SELECT * FROM jokes WHERE id = ?', id), user.id);
});

route('DELETE', '/api/jokes/:id', ({ user, params }) => {
  const j = loadInGroup('jokes', params.id, user.id, 'Şaka');
  if (j.created_by !== user.id) throw forbidden('Sadece ekleyen silebilir.');
  deleteEvents('joke', j.id);
  q.run('DELETE FROM jokes WHERE id = ?', j.id);
  return { ok: true };
});

// ---------- Haftalık soru ----------

function questionFor(groupId, week) {
  const row = q.get('SELECT question FROM weekly_questions WHERE group_id = ? AND week = ?', groupId, week);
  if (row) return row.question;
  // Grubun daha önce sorulmamış sorularından deterministik seçim
  const used = new Set(q.all('SELECT question FROM weekly_questions WHERE group_id = ?', groupId).map((r) => r.question));
  let pool = WEEKLY_QUESTIONS.filter((x) => !used.has(x));
  if (!pool.length) pool = WEEKLY_QUESTIONS;
  const question = pool[hashInt(groupId + week) % pool.length];
  q.run('INSERT OR IGNORE INTO weekly_questions (group_id, week, question) VALUES (?,?,?)', groupId, week, question);
  return q.get('SELECT question FROM weekly_questions WHERE group_id = ? AND week = ?', groupId, week).question;
}

function weeklyJson(groupId, week, userId) {
  const question = questionFor(groupId, week);
  const answers = q.all('SELECT * FROM weekly_answers WHERE group_id = ? AND week = ? ORDER BY created_at', groupId, week);
  const mine = answers.find((a) => a.user_id === userId);
  const revealed = !!mine || week < isoWeek();
  return {
    week, question, range: weekRange(week), myAnswer: mine?.answer || null, revealed, answeredCount: answers.length,
    memberCount: memberIds(groupId).length,
    answered: answers.map((a) => publicUser(a.user_id)),
    answers: revealed ? answers.map((a) => ({ user: publicUser(a.user_id), answer: a.answer, createdAt: a.created_at })) : [],
  };
}

route('GET', '/api/groups/:gid/weekly-question', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const week = query.get('week') || isoWeek();
  if (!WEEK_RE.test(week)) throw bad('Hafta biçimi 2026-W50 gibi olmalı.');
  return weeklyJson(params.gid, week, user.id);
});

route('PUT', '/api/groups/:gid/weekly-question', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const week = isoWeek();
  const answer = str(body.answer, 'Cevap', { min: 1, max: 2000 });
  const question = questionFor(params.gid, week);
  const existed = q.get('SELECT 1 FROM weekly_answers WHERE group_id = ? AND week = ? AND user_id = ?', params.gid, week, user.id);
  q.run(`INSERT INTO weekly_answers (group_id, week, user_id, answer, created_at) VALUES (?,?,?,?,?)
         ON CONFLICT(group_id, week, user_id) DO UPDATE SET answer = excluded.answer`, params.gid, week, user.id, answer, nowIso());
  if (!existed) logEvent({ groupId: params.gid, actorId: user.id, type: 'weekly_answer', refType: 'weekly', refId: `${params.gid}:${week}:${user.id}`, payload: { week, question } });
  return weeklyJson(params.gid, week, user.id);
});

route('GET', '/api/groups/:gid/weekly-question/history', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all('SELECT week FROM weekly_questions WHERE group_id = ? AND week < ? ORDER BY week DESC LIMIT 52', params.gid, isoWeek())
    .map((r) => weeklyJson(params.gid, r.week, user.id));
});

export { capsuleJson };
