// Birlikte yapılanlar: masa oyunları, spor, meydan okumalar, planlar, oylamalar, aylık görevler, ortak harcamalar, ana sayfa özeti.
import { route } from '../router.js';
import { q, tx } from '../db.js';
import {
  deleteEvents, loadInGroup, logEvent, memberIds, publicUser, requireMember, socialSummary, userGroups,
} from '../common.js';
import { mediaJson, requireOwnMedia } from '../media.js';
import { ACTIVITY_KEYS, ACTIVITY_TYPES } from '../content.js';
import {
  bad, dateStr, forbidden, isoDateTime, isoWeek, monthStr, newId, notFound, nowIso, num, oneOf, shuffle, str, todayStr,
} from '../util.js';

// ---------- Masa oyunları ----------

function computeLeaderboard(sessions, members) {
  // sessions: [{played_at, results:[{user_id, rank, score}]}] tarih sırasına göre
  const stats = new Map();
  const get = (id) => {
    if (!stats.has(id)) stats.set(id, { userId: id, plays: 0, wins: 0, elo: 1000, podiums: 0 });
    return stats.get(id);
  };
  for (const s of sessions) {
    const rs = s.results;
    const n = rs.length;
    if (n < 2) continue;
    const before = new Map(rs.map((r) => [r.user_id, get(r.user_id).elo]));
    const k = 32 / (n - 1);
    for (const a of rs) {
      const sa = get(a.user_id);
      sa.plays++;
      if (a.rank === 1) sa.wins++;
      if (a.rank <= 3) sa.podiums++;
      let delta = 0;
      for (const b of rs) {
        if (a === b) continue;
        const expected = 1 / (1 + 10 ** ((before.get(b.user_id) - before.get(a.user_id)) / 400));
        const actual = a.rank < b.rank ? 1 : a.rank === b.rank ? 0.5 : 0;
        delta += k * (actual - expected);
      }
      sa.elo += delta;
    }
  }
  return [...stats.values()]
    .filter((s) => !members || members.includes(s.userId) || s.plays > 0)
    .map((s) => ({ user: publicUser(s.userId), plays: s.plays, wins: s.wins, podiums: s.podiums,
      winRate: s.plays ? Math.round((s.wins / s.plays) * 100) : 0, elo: Math.round(s.elo) }))
    .sort((a, b) => b.elo - a.elo);
}

function loadSessions(gameIds) {
  if (!gameIds.length) return [];
  const sessions = q.all(`SELECT * FROM game_sessions WHERE game_id IN (${gameIds.map(() => '?').join(',')}) ORDER BY played_at`, ...gameIds);
  for (const s of sessions) s.results = q.all('SELECT * FROM game_results WHERE session_id = ? ORDER BY rank', s.id);
  return sessions;
}

function sessionJson(s, userId) {
  return {
    id: s.id, gameId: s.game_id, playedAt: s.played_at, notes: s.notes, createdBy: publicUser(s.created_by),
    results: s.results.map((r) => ({ user: publicUser(r.user_id), score: r.score, rank: r.rank })),
    ...socialSummary('session', s.id, userId),
  };
}

function gameJson(g) {
  const st = q.get('SELECT COUNT(*) AS n, MAX(played_at) AS last FROM game_sessions WHERE game_id = ?', g.id);
  return { id: g.id, groupId: g.group_id, name: g.name, emoji: g.emoji, scoring: g.scoring, sessionCount: st.n, lastPlayedAt: st.last };
}

route('GET', '/api/groups/:gid/games', ({ user, params }) => {
  requireMember(params.gid, user.id);
  const games = q.all('SELECT * FROM games WHERE group_id = ? ORDER BY name', params.gid);
  const sessions = loadSessions(games.map((g) => g.id));
  return {
    games: games.map(gameJson),
    leaderboard: computeLeaderboard(sessions, memberIds(params.gid)),
    recent: sessions.slice(-10).reverse().map((s) => ({ ...sessionJson(s, user.id), game: gameJson(games.find((g) => g.id === s.game_id)) })),
  };
});

route('POST', '/api/groups/:gid/games', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const id = newId();
  q.run('INSERT INTO games (id, group_id, name, emoji, scoring, created_by, created_at) VALUES (?,?,?,?,?,?,?)',
    id, params.gid, str(body.name, 'Oyun adı', { min: 1, max: 60 }), str(body.emoji, 'Emoji', { max: 16, required: false }) || '🎲',
    oneOf(body.scoring || 'high', 'Puanlama', ['high', 'low', 'rank']), user.id, nowIso());
  return gameJson(q.get('SELECT * FROM games WHERE id = ?', id));
});

route('GET', '/api/games/:id', ({ user, params }) => {
  const g = loadInGroup('games', params.id, user.id, 'Oyun');
  const sessions = loadSessions([g.id]);
  // Rakip istatistikleri: benim, diğer her oyuncuya karşı kazandığım/kaybettiğim
  const rivals = new Map();
  for (const s of sessions) {
    const me = s.results.find((r) => r.user_id === user.id);
    if (!me) continue;
    for (const r of s.results) {
      if (r.user_id === user.id) continue;
      const x = rivals.get(r.user_id) || { won: 0, lost: 0, tied: 0 };
      if (me.rank < r.rank) x.won++; else if (me.rank > r.rank) x.lost++; else x.tied++;
      rivals.set(r.user_id, x);
    }
  }
  const best = q.get(`SELECT r.user_id, r.score FROM game_results r JOIN game_sessions s ON s.id = r.session_id
    WHERE s.game_id = ? AND r.score IS NOT NULL ORDER BY r.score ${g.scoring === 'low' ? 'ASC' : 'DESC'} LIMIT 1`, g.id);
  return {
    ...gameJson(g),
    leaderboard: computeLeaderboard(sessions),
    sessions: sessions.reverse().map((s) => sessionJson(s, user.id)),
    rivals: [...rivals.entries()].map(([id, v]) => ({ user: publicUser(id), ...v })),
    record: best ? { user: publicUser(best.user_id), score: best.score } : null,
  };
});

route('PATCH', '/api/games/:id', ({ user, params, body }) => {
  const g = loadInGroup('games', params.id, user.id, 'Oyun');
  if ('name' in body) q.run('UPDATE games SET name = ? WHERE id = ?', str(body.name, 'Oyun adı', { min: 1, max: 60 }), g.id);
  if ('emoji' in body) q.run('UPDATE games SET emoji = ? WHERE id = ?', str(body.emoji, 'Emoji', { max: 16, required: false }), g.id);
  return gameJson(q.get('SELECT * FROM games WHERE id = ?', g.id));
});

route('DELETE', '/api/games/:id', ({ user, params }) => {
  const g = loadInGroup('games', params.id, user.id, 'Oyun');
  if (g.created_by !== user.id) throw forbidden('Oyunu sadece ekleyen silebilir.');
  tx(() => {
    for (const s of q.all('SELECT id FROM game_sessions WHERE game_id = ?', g.id)) deleteEvents('session', s.id);
    q.run('DELETE FROM games WHERE id = ?', g.id);
  });
  return { ok: true };
});

route('POST', '/api/games/:id/sessions', ({ user, params, body }) => {
  const g = loadInGroup('games', params.id, user.id, 'Oyun');
  if (!Array.isArray(body.results) || body.results.length < 2) throw bad('En az iki oyuncu gerekli.');
  const members = memberIds(g.group_id);
  const seen = new Set();
  let results = body.results.map((r, i) => {
    if (!members.includes(r.userId)) throw bad('Oyuncular grubun üyesi olmalı.');
    if (seen.has(r.userId)) throw bad('Bir oyuncu iki kez eklenemez.');
    seen.add(r.userId);
    return {
      userId: r.userId,
      score: num(r.score, `${i + 1}. oyuncunun skoru`, { required: g.scoring !== 'rank' }),
      rank: num(r.rank, `${i + 1}. oyuncunun sırası`, { required: g.scoring === 'rank', int: true, min: 1, max: 100 }),
    };
  });
  if (g.scoring !== 'rank') {
    // Skora göre sıra (eşit skor = eşit sıra)
    const sorted = [...results].sort((a, b) => (g.scoring === 'low' ? a.score - b.score : b.score - a.score));
    sorted.forEach((r, i) => { r.rank = i > 0 && sorted[i - 1].score === r.score ? sorted[i - 1].rank : i + 1; });
    results = sorted;
  }
  const id = newId();
  const playedAt = isoDateTime(body.playedAt, 'Oynanma zamanı', { required: false }) || nowIso();
  tx(() => {
    q.run('INSERT INTO game_sessions (id, game_id, played_at, notes, created_by, created_at) VALUES (?,?,?,?,?,?)',
      id, g.id, playedAt, str(body.notes, 'Not', { max: 1000, required: false }), user.id, nowIso());
    for (const r of results) q.run('INSERT INTO game_results (session_id, user_id, score, rank) VALUES (?,?,?,?)', id, r.userId, r.score, r.rank);
  });
  const winners = results.filter((r) => r.rank === 1).map((r) => r.userId);
  logEvent({ groupId: g.group_id, actorId: user.id, type: 'game_session', refType: 'session', refId: id,
    payload: { gameId: g.id, game: g.name, emoji: g.emoji, winnerIds: winners, players: results.length }, occurredAt: playedAt });
  const s = q.get('SELECT * FROM game_sessions WHERE id = ?', id);
  s.results = q.all('SELECT * FROM game_results WHERE session_id = ? ORDER BY rank', id);
  return sessionJson(s, user.id);
});

route('DELETE', '/api/sessions/:id', ({ user, params }) => {
  const s = q.get('SELECT s.*, g.group_id FROM game_sessions s JOIN games g ON g.id = s.game_id WHERE s.id = ?', params.id);
  if (!s) throw notFound();
  requireMember(s.group_id, user.id);
  if (s.created_by !== user.id) throw forbidden('Sadece kaydı giren silebilir.');
  deleteEvents('session', s.id);
  q.run('DELETE FROM game_sessions WHERE id = ?', s.id);
  return { ok: true };
});

// ---------- Spor ve alışkanlıklar ----------

route('GET', '/api/content/activity-types', () => ACTIVITY_TYPES, { auth: false });

function activityJson(a) {
  const t = ACTIVITY_TYPES.find((x) => x.key === a.type);
  return { id: a.id, user: publicUser(a.user_id), type: a.type, typeName: t?.name, emoji: t?.emoji, amount: a.amount, unit: a.unit, date: a.date, note: a.note, createdAt: a.created_at };
}

function streakFor(userId) {
  // Art arda aktif gün sayısı (bugün ya da dün biten)
  const days = q.all('SELECT DISTINCT date FROM activities WHERE user_id = ? ORDER BY date DESC LIMIT 400', userId).map((r) => r.date);
  if (!days.length) return 0;
  const set = new Set(days);
  const d = new Date(todayStr() + 'T00:00:00Z');
  if (!set.has(d.toISOString().slice(0, 10))) d.setUTCDate(d.getUTCDate() - 1);
  let n = 0;
  while (set.has(d.toISOString().slice(0, 10))) { n++; d.setUTCDate(d.getUTCDate() - 1); }
  return n;
}

route('POST', '/api/me/activities', ({ user, body }) => {
  const type = oneOf(body.type, 'Aktivite', ACTIVITY_KEYS);
  const t = ACTIVITY_TYPES.find((x) => x.key === type);
  const unit = oneOf(body.unit || t.unit, 'Birim', ['km', 'dk']);
  const amount = num(body.amount, 'Miktar', { min: 0.01, max: 100000 });
  const date = dateStr(body.date || todayStr(), 'Tarih');
  const id = newId();
  q.run('INSERT INTO activities (id, user_id, type, amount, unit, date, note, created_at) VALUES (?,?,?,?,?,?,?,?)',
    id, user.id, type, amount, unit, date, str(body.note, 'Not', { max: 500, required: false }), nowIso());
  for (const gid of userGroups(user.id)) {
    logEvent({ groupId: gid, actorId: user.id, type: 'activity', refType: 'activity', refId: id,
      payload: { activityType: type, name: t.name, emoji: t.emoji, amount, unit }, occurredAt: new Date(date + 'T12:00:00Z').toISOString() });
  }
  return activityJson(q.get('SELECT * FROM activities WHERE id = ?', id));
});

route('DELETE', '/api/activities/:id', ({ user, params }) => {
  const a = q.get('SELECT * FROM activities WHERE id = ?', params.id);
  if (!a) throw notFound();
  if (a.user_id !== user.id) throw forbidden();
  deleteEvents('activity', a.id);
  q.run('DELETE FROM activities WHERE id = ?', a.id);
  return { ok: true };
});

route('GET', '/api/groups/:gid/activities', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const members = memberIds(params.gid);
  const from = query.get('from') || '0000-00-00';
  const to = query.get('to') || '9999-99-99';
  const ph = members.map(() => '?').join(',');
  const list = q.all(`SELECT * FROM activities WHERE user_id IN (${ph}) AND date >= ? AND date <= ? ORDER BY date DESC, created_at DESC LIMIT 200`, ...members, from, to);
  const week = isoWeek();
  const weekStart = (() => { const d = new Date(todayStr() + 'T00:00:00Z'); const wd = d.getUTCDay() || 7; d.setUTCDate(d.getUTCDate() - wd + 1); return d.toISOString().slice(0, 10); })();
  const monthStart = todayStr().slice(0, 8) + '01';
  const summary = members.map((id) => {
    const w = q.get(`SELECT COUNT(*) AS n, SUM(CASE WHEN unit='km' THEN amount ELSE 0 END) AS km, SUM(CASE WHEN unit='dk' THEN amount ELSE 0 END) AS dk FROM activities WHERE user_id = ? AND date >= ?`, id, weekStart);
    const m = q.get(`SELECT COUNT(*) AS n, SUM(CASE WHEN unit='km' THEN amount ELSE 0 END) AS km, SUM(CASE WHEN unit='dk' THEN amount ELSE 0 END) AS dk FROM activities WHERE user_id = ? AND date >= ?`, id, monthStart);
    return { user: publicUser(id), streak: streakFor(id),
      week: { sessions: w.n, km: Math.round((w.km || 0) * 10) / 10, minutes: Math.round(w.dk || 0) },
      month: { sessions: m.n, km: Math.round((m.km || 0) * 10) / 10, minutes: Math.round(m.dk || 0) } };
  }).sort((a, b) => b.week.sessions - a.week.sessions);
  return { week, activities: list.map(activityJson), summary };
});

function challengeJson(c) {
  const members = memberIds(c.group_id);
  const ph = members.map(() => '?').join(',');
  const typeFilter = c.activity_type === 'any' ? '' : 'AND type = ?';
  const typeArgs = c.activity_type === 'any' ? [] : [c.activity_type];
  const agg = c.metric === 'count' ? 'COUNT(*)' : 'SUM(amount)';
  const unitFilter = c.metric === 'count' ? '' : 'AND unit = ?';
  const unitArgs = c.metric === 'count' ? [] : [c.metric];
  const rows = q.all(`SELECT user_id, ${agg} AS v FROM activities WHERE user_id IN (${ph}) AND date >= ? AND date <= ? ${typeFilter} ${unitFilter} GROUP BY user_id`,
    ...members, c.start_date, c.end_date, ...typeArgs, ...unitArgs);
  const per = members.map((id) => {
    const v = rows.find((r) => r.user_id === id)?.v || 0;
    return { user: publicUser(id), value: Math.round(v * 10) / 10, done: c.mode === 'individual' && v >= c.target };
  }).sort((a, b) => b.value - a.value);
  const total = Math.round(per.reduce((s, p) => s + p.value, 0) * 10) / 10;
  const t = ACTIVITY_TYPES.find((x) => x.key === c.activity_type);
  const today = todayStr();
  return {
    id: c.id, groupId: c.group_id, title: c.title, activityType: c.activity_type, activityName: t?.name || 'Her tür',
    emoji: t?.emoji || '🔥', metric: c.metric, target: c.target, mode: c.mode, startDate: c.start_date, endDate: c.end_date,
    status: today < c.start_date ? 'upcoming' : today > c.end_date ? 'finished' : 'active',
    total, progress: c.mode === 'team' ? Math.min(1, total / c.target) : null, participants: per,
    createdBy: publicUser(c.created_by),
  };
}

route('GET', '/api/groups/:gid/challenges', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all('SELECT * FROM challenges WHERE group_id = ? ORDER BY end_date DESC', params.gid).map(challengeJson);
});

route('POST', '/api/groups/:gid/challenges', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const startDate = dateStr(body.startDate || todayStr(), 'Başlangıç');
  const endDate = dateStr(body.endDate, 'Bitiş');
  if (endDate < startDate) throw bad('Bitiş başlangıçtan önce olamaz.');
  const id = newId();
  const title = str(body.title, 'Başlık', { min: 1, max: 80 });
  q.run(`INSERT INTO challenges (id, group_id, title, activity_type, metric, target, mode, start_date, end_date, created_by, created_at)
         VALUES (?,?,?,?,?,?,?,?,?,?,?)`, id, params.gid, title,
    oneOf(body.activityType || 'any', 'Aktivite', ['any', ...ACTIVITY_KEYS]),
    oneOf(body.metric || 'count', 'Ölçüt', ['count', 'km', 'dk']),
    num(body.target, 'Hedef', { min: 0.1, max: 1e6 }),
    oneOf(body.mode || 'individual', 'Tür', ['individual', 'team']), startDate, endDate, user.id, nowIso());
  logEvent({ groupId: params.gid, actorId: user.id, type: 'challenge', refType: 'challenge', refId: id, payload: { title } });
  return challengeJson(q.get('SELECT * FROM challenges WHERE id = ?', id));
});

route('DELETE', '/api/challenges/:id', ({ user, params }) => {
  const c = loadInGroup('challenges', params.id, user.id, 'Meydan okuma');
  if (c.created_by !== user.id) throw forbidden();
  deleteEvents('challenge', c.id);
  q.run('DELETE FROM challenges WHERE id = ?', c.id);
  return { ok: true };
});

// ---------- Planlar (tek seferlik, haftalık, aylık "ilk cuma" gibi) ----------

/** weekday: 1=Pazartesi ... 7=Pazar. nth: 1..4 ya da -1 (son). */
export function occurrences(p, fromDate, count) {
  const out = [];
  const from = new Date(fromDate + 'T00:00:00Z');
  const iso = (d) => d.toISOString().slice(0, 10);
  if (p.recurrence === 'once') {
    if (p.date >= fromDate) out.push(p.date);
    return out;
  }
  if (p.recurrence === 'weekly') {
    const d = new Date(from);
    const wd = d.getUTCDay() || 7;
    d.setUTCDate(d.getUTCDate() + ((p.weekday - wd + 7) % 7));
    while (out.length < count) { out.push(iso(d)); d.setUTCDate(d.getUTCDate() + 7); }
    return out;
  }
  if (p.recurrence === 'monthly') {
    let y = from.getUTCFullYear();
    let m = from.getUTCMonth();
    for (let guard = 0; out.length < count && guard < 36; guard++) {
      let d;
      if (p.nth === -1) {
        d = new Date(Date.UTC(y, m + 1, 0));
        while ((d.getUTCDay() || 7) !== p.weekday) d.setUTCDate(d.getUTCDate() - 1);
      } else {
        d = new Date(Date.UTC(y, m, 1));
        while ((d.getUTCDay() || 7) !== p.weekday) d.setUTCDate(d.getUTCDate() + 1);
        d.setUTCDate(d.getUTCDate() + 7 * (p.nth - 1));
        if (d.getUTCMonth() !== m) d = null;
      }
      if (d && iso(d) >= fromDate) out.push(iso(d));
      m++;
      if (m > 11) { m = 0; y++; }
    }
  }
  return out;
}

function hostFor(p, date, members) {
  if (!p.rotate_host || !members.length) return null;
  // Geçmiş "geldim" sayılarına bakmadan, başlangıçtan bu yana kaçıncı tekrar olduğuna göre sırayla
  const start = (p.created_at || '').slice(0, 10);
  const idx = occurrences({ ...p, recurrence: p.recurrence }, start, 500).indexOf(date);
  return publicUser(members[(idx < 0 ? 0 : idx) % members.length]);
}

function planJson(p, userId) {
  const members = memberIds(p.group_id);
  const next = occurrences(p, todayStr(), 3);
  const rsvpsFor = (date) => {
    const rows = q.all('SELECT * FROM plan_rsvps WHERE plan_id = ? AND date = ?', p.id, date);
    return {
      date, host: hostFor(p, date, members),
      yes: rows.filter((r) => r.status === 'yes').map((r) => publicUser(r.user_id)),
      maybe: rows.filter((r) => r.status === 'maybe').map((r) => publicUser(r.user_id)),
      no: rows.filter((r) => r.status === 'no').map((r) => publicUser(r.user_id)),
      mine: rows.find((r) => r.user_id === userId)?.status || null,
    };
  };
  return {
    id: p.id, groupId: p.group_id, title: p.title, description: p.description, emoji: p.emoji, location: p.location,
    recurrence: p.recurrence, date: p.date, weekday: p.weekday, nth: p.nth, time: p.time, rotateHost: !!p.rotate_host,
    createdBy: publicUser(p.created_by), next: next.map(rsvpsFor),
  };
}

function planFields(body) {
  const recurrence = oneOf(body.recurrence, 'Tekrar', ['once', 'weekly', 'monthly']);
  const f = {
    title: str(body.title, 'Başlık', { min: 1, max: 80 }),
    description: str(body.description, 'Açıklama', { max: 1000, required: false }),
    emoji: str(body.emoji, 'Emoji', { max: 16, required: false }) || '📅',
    location: str(body.location, 'Yer', { max: 120, required: false }),
    recurrence,
    date: recurrence === 'once' ? dateStr(body.date, 'Tarih') : null,
    weekday: recurrence !== 'once' ? num(body.weekday, 'Gün', { int: true, min: 1, max: 7 }) : null,
    nth: recurrence === 'monthly' ? num(body.nth, 'Kaçıncı', { int: true, min: -1, max: 4 }) : null,
    time: body.time ? (/^\d{2}:\d{2}$/.test(body.time) ? body.time : (() => { throw bad('Saat SS:DD biçiminde olmalı.'); })()) : null,
    rotate_host: body.rotateHost ? 1 : 0,
  };
  if (f.nth === 0) throw bad('Kaçıncı 1-4 ya da -1 (son) olmalı.');
  return f;
}

route('GET', '/api/groups/:gid/plans', ({ user, params }) => {
  requireMember(params.gid, user.id);
  const today = todayStr();
  return q.all('SELECT * FROM plans WHERE group_id = ? ORDER BY created_at', params.gid)
    .filter((p) => p.recurrence !== 'once' || p.date >= today)
    .map((p) => planJson(p, user.id))
    .sort((a, b) => (a.next[0]?.date || '9').localeCompare(b.next[0]?.date || '9'));
});

route('GET', '/api/groups/:gid/plans/past', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all(`SELECT * FROM plans WHERE group_id = ? AND recurrence = 'once' AND date < ? ORDER BY date DESC LIMIT 50`, params.gid, todayStr())
    .map((p) => ({ ...planJson(p, user.id), attended: q.all(`SELECT user_id FROM plan_rsvps WHERE plan_id = ? AND status = 'yes'`, p.id).map((r) => publicUser(r.user_id)) }));
});

route('POST', '/api/groups/:gid/plans', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const f = planFields(body);
  const id = newId();
  q.run(`INSERT INTO plans (id, group_id, title, description, emoji, location, recurrence, date, weekday, nth, time, rotate_host, created_by, created_at)
         VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
    id, params.gid, f.title, f.description, f.emoji, f.location, f.recurrence, f.date, f.weekday, f.nth, f.time, f.rotate_host, user.id, nowIso());
  logEvent({ groupId: params.gid, actorId: user.id, type: 'plan', refType: 'plan', refId: id, payload: { title: f.title, emoji: f.emoji, recurrence: f.recurrence } });
  return planJson(q.get('SELECT * FROM plans WHERE id = ?', id), user.id);
});

route('PATCH', '/api/plans/:id', ({ user, params, body }) => {
  const p = loadInGroup('plans', params.id, user.id, 'Plan');
  const f = planFields({ ...{ title: p.title, description: p.description, emoji: p.emoji, location: p.location, recurrence: p.recurrence,
    date: p.date, weekday: p.weekday, nth: p.nth, time: p.time, rotateHost: !!p.rotate_host }, ...body });
  const keys = Object.keys(f);
  q.run(`UPDATE plans SET ${keys.map((k) => `${k} = ?`).join(', ')} WHERE id = ?`, ...keys.map((k) => f[k]), p.id);
  return planJson(q.get('SELECT * FROM plans WHERE id = ?', p.id), user.id);
});

route('DELETE', '/api/plans/:id', ({ user, params }) => {
  const p = loadInGroup('plans', params.id, user.id, 'Plan');
  if (p.created_by !== user.id) throw forbidden('Planı sadece oluşturan silebilir.');
  deleteEvents('plan', p.id);
  q.run('DELETE FROM plans WHERE id = ?', p.id);
  return { ok: true };
});

route('POST', '/api/plans/:id/rsvp', ({ user, params, body }) => {
  const p = loadInGroup('plans', params.id, user.id, 'Plan');
  const date = dateStr(body.date, 'Tarih');
  const status = oneOf(body.status, 'Durum', ['yes', 'maybe', 'no', 'none']);
  if (status === 'none') q.run('DELETE FROM plan_rsvps WHERE plan_id = ? AND date = ? AND user_id = ?', p.id, date, user.id);
  else q.run(`INSERT INTO plan_rsvps (plan_id, date, user_id, status, updated_at) VALUES (?,?,?,?,?)
              ON CONFLICT(plan_id, date, user_id) DO UPDATE SET status = excluded.status, updated_at = excluded.updated_at`,
    p.id, date, user.id, status, nowIso());
  return planJson(p, user.id);
});

// ---------- Oylamalar (tarih/mekân seçimi vb.) ----------

function pollJson(p, userId) {
  const options = JSON.parse(p.options);
  const votes = q.all('SELECT * FROM poll_votes WHERE poll_id = ?', p.id);
  return {
    id: p.id, groupId: p.group_id, question: p.question, multi: !!p.multi, closesAt: p.closes_at,
    closed: !!p.closes_at && Date.parse(p.closes_at) < Date.now(), createdBy: publicUser(p.created_by), createdAt: p.created_at,
    options: options.map((text, i) => ({ index: i, text, voters: votes.filter((v) => v.option_index === i).map((v) => publicUser(v.user_id)) })),
    myVotes: votes.filter((v) => v.user_id === userId).map((v) => v.option_index),
    voterCount: new Set(votes.map((v) => v.user_id)).size,
  };
}

route('GET', '/api/groups/:gid/polls', ({ user, params }) => {
  requireMember(params.gid, user.id);
  return q.all('SELECT * FROM polls WHERE group_id = ? ORDER BY created_at DESC LIMIT 50', params.gid).map((p) => pollJson(p, user.id));
});

route('POST', '/api/groups/:gid/polls', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  if (!Array.isArray(body.options)) throw bad('Seçenekler gerekli.');
  const options = body.options.map((o, i) => str(o, `${i + 1}. seçenek`, { min: 1, max: 120 }));
  if (options.length < 2 || options.length > 12) throw bad('2 ile 12 arası seçenek olmalı.');
  const id = newId();
  q.run('INSERT INTO polls (id, group_id, question, options, multi, closes_at, created_by, created_at) VALUES (?,?,?,?,?,?,?,?)',
    id, params.gid, str(body.question, 'Soru', { min: 1, max: 200 }), JSON.stringify(options), body.multi ? 1 : 0,
    isoDateTime(body.closesAt, 'Bitiş', { required: false }), user.id, nowIso());
  return pollJson(q.get('SELECT * FROM polls WHERE id = ?', id), user.id);
});

route('POST', '/api/polls/:id/vote', ({ user, params, body }) => {
  const p = loadInGroup('polls', params.id, user.id, 'Oylama');
  if (p.closes_at && Date.parse(p.closes_at) < Date.now()) throw bad('Oylama kapandı.');
  const n = JSON.parse(p.options).length;
  const picks = [...new Set((body.optionIndexes || []).map(Number))];
  if (picks.some((i) => !Number.isInteger(i) || i < 0 || i >= n)) throw bad('Geçersiz seçenek.');
  if (!p.multi && picks.length > 1) throw bad('Bu oylamada tek seçim yapılabilir.');
  tx(() => {
    q.run('DELETE FROM poll_votes WHERE poll_id = ? AND user_id = ?', p.id, user.id);
    for (const i of picks) q.run('INSERT INTO poll_votes (poll_id, user_id, option_index) VALUES (?,?,?)', p.id, user.id, i);
  });
  return pollJson(p, user.id);
});

route('DELETE', '/api/polls/:id', ({ user, params }) => {
  const p = loadInGroup('polls', params.id, user.id, 'Oylama');
  if (p.created_by !== user.id) throw forbidden();
  q.run('DELETE FROM polls WHERE id = ?', p.id);
  return { ok: true };
});

// ---------- Aylık görevler ----------

function taskJson(t, userId) {
  return {
    id: t.id, groupId: t.group_id, month: t.month, title: t.title, description: t.description,
    assignee: publicUser(t.assignee_id), done: !!t.done_at, doneAt: t.done_at, doneNote: t.done_note,
    doneMedia: t.done_media_id ? mediaJson(t.done_media_id) : null, createdBy: publicUser(t.created_by),
    ...socialSummary('task', t.id, userId),
  };
}

route('GET', '/api/groups/:gid/tasks', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const month = query.get('month') || monthStr();
  if (!/^\d{4}-\d{2}$/.test(month)) throw bad('Ay YYYY-AA biçiminde olmalı.');
  const months = q.all('SELECT DISTINCT month FROM tasks WHERE group_id = ? ORDER BY month DESC LIMIT 24', params.gid).map((r) => r.month);
  return { month, months, tasks: q.all('SELECT * FROM tasks WHERE group_id = ? AND month = ? ORDER BY created_at', params.gid, month).map((t) => taskJson(t, user.id)) };
});

route('POST', '/api/groups/:gid/tasks', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const month = body.month || monthStr();
  if (!/^\d{4}-\d{2}$/.test(month)) throw bad('Ay YYYY-AA biçiminde olmalı.');
  requireMember(params.gid, body.assigneeId);
  const id = newId();
  q.run('INSERT INTO tasks (id, group_id, month, title, description, assignee_id, created_by, created_at) VALUES (?,?,?,?,?,?,?,?)',
    id, params.gid, month, str(body.title, 'Görev', { min: 1, max: 120 }), str(body.description, 'Açıklama', { max: 1000, required: false }),
    body.assigneeId, user.id, nowIso());
  return taskJson(q.get('SELECT * FROM tasks WHERE id = ?', id), user.id);
});

/** Görev listesini üyelere rastgele dağıt (herkese en az bir görev düşecek şekilde döngüyle). */
route('POST', '/api/groups/:gid/tasks/distribute', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const month = body.month || monthStr();
  if (!/^\d{4}-\d{2}$/.test(month)) throw bad('Ay YYYY-AA biçiminde olmalı.');
  if (!Array.isArray(body.titles) || !body.titles.length) throw bad('En az bir görev yaz.');
  const titles = body.titles.map((t, i) => str(t, `${i + 1}. görev`, { min: 1, max: 120 }));
  const members = shuffle(body.memberIds?.length ? body.memberIds.filter((id) => memberIds(params.gid).includes(id)) : memberIds(params.gid));
  const tasks = shuffle(titles);
  const now = nowIso();
  tx(() => {
    tasks.forEach((title, i) => {
      q.run('INSERT INTO tasks (id, group_id, month, title, assignee_id, created_by, created_at) VALUES (?,?,?,?,?,?,?)',
        newId(), params.gid, month, title, members[i % members.length], user.id, now);
    });
  });
  logEvent({ groupId: params.gid, actorId: user.id, type: 'tasks_assigned', refType: 'tasks', refId: `${params.gid}:${month}`, payload: { month, count: tasks.length } });
  return { month, tasks: q.all('SELECT * FROM tasks WHERE group_id = ? AND month = ? ORDER BY created_at', params.gid, month).map((t) => taskJson(t, user.id)) };
});

route('POST', '/api/tasks/:id/complete', ({ user, params, body }) => {
  const t = loadInGroup('tasks', params.id, user.id, 'Görev');
  if (t.assignee_id !== user.id) throw forbidden('Sadece görevli kişi tamamlayabilir.');
  let mediaId = null;
  if (body.mediaId) {
    const m = requireOwnMedia(body.mediaId, user.id, ['photo', 'video']);
    mediaId = m.id;
  }
  q.run('UPDATE tasks SET done_at = ?, done_note = ?, done_media_id = ? WHERE id = ?', nowIso(), str(body.note, 'Not', { max: 1000, required: false }), mediaId, t.id);
  deleteEvents('task', t.id);
  logEvent({ groupId: t.group_id, actorId: user.id, type: 'task_done', refType: 'task', refId: t.id, payload: { title: t.title, mediaId } });
  return taskJson(q.get('SELECT * FROM tasks WHERE id = ?', t.id), user.id);
});

route('POST', '/api/tasks/:id/reopen', ({ user, params }) => {
  const t = loadInGroup('tasks', params.id, user.id, 'Görev');
  if (t.assignee_id !== user.id) throw forbidden();
  q.run('UPDATE tasks SET done_at = NULL, done_note = NULL, done_media_id = NULL WHERE id = ?', t.id);
  deleteEvents('task', t.id);
  return taskJson(q.get('SELECT * FROM tasks WHERE id = ?', t.id), user.id);
});

route('DELETE', '/api/tasks/:id', ({ user, params }) => {
  const t = loadInGroup('tasks', params.id, user.id, 'Görev');
  if (t.created_by !== user.id) throw forbidden('Görevi sadece oluşturan silebilir.');
  deleteEvents('task', t.id);
  q.run('DELETE FROM tasks WHERE id = ?', t.id);
  return { ok: true };
});

// ---------- Ortak harcamalar ----------

function expenseJson(e) {
  const shares = q.all('SELECT * FROM expense_shares WHERE expense_id = ?', e.id);
  return {
    id: e.id, groupId: e.group_id, title: e.title, kind: e.kind, amount: e.amount_cents / 100, currency: e.currency,
    paidBy: publicUser(e.paid_by), date: e.date, capsuleId: e.capsule_id, createdBy: publicUser(e.created_by),
    shares: shares.map((s) => ({ user: publicUser(s.user_id), amount: s.share_cents / 100 })),
  };
}

/** Bakiyeler ve en az sayıda transferle hesaplaşma önerisi. */
function balances(groupId, currency) {
  const bal = new Map(memberIds(groupId).map((id) => [id, 0]));
  for (const e of q.all('SELECT * FROM expenses WHERE group_id = ? AND currency = ?', groupId, currency)) {
    bal.set(e.paid_by, (bal.get(e.paid_by) || 0) + e.amount_cents);
    for (const s of q.all('SELECT * FROM expense_shares WHERE expense_id = ?', e.id)) bal.set(s.user_id, (bal.get(s.user_id) || 0) - s.share_cents);
  }
  const creditors = [...bal].filter(([, v]) => v > 0).map(([id, v]) => ({ id, v })).sort((a, b) => b.v - a.v);
  const debtors = [...bal].filter(([, v]) => v < 0).map(([id, v]) => ({ id, v: -v })).sort((a, b) => b.v - a.v);
  const settlements = [];
  let i = 0;
  let j = 0;
  while (i < debtors.length && j < creditors.length) {
    const x = Math.min(debtors[i].v, creditors[j].v);
    if (x > 0) settlements.push({ from: publicUser(debtors[i].id), to: publicUser(creditors[j].id), amount: x / 100 });
    debtors[i].v -= x;
    creditors[j].v -= x;
    if (debtors[i].v === 0) i++;
    if (creditors[j].v === 0) j++;
  }
  return {
    currency,
    balances: [...bal].map(([id, v]) => ({ user: publicUser(id), amount: v / 100 })).sort((a, b) => b.amount - a.amount),
    settlements,
  };
}

route('GET', '/api/groups/:gid/expenses', ({ user, params, query }) => {
  requireMember(params.gid, user.id);
  const capsuleId = query.get('capsuleId');
  const list = q.all(`SELECT * FROM expenses WHERE group_id = ? AND (? IS NULL OR capsule_id = ?) ORDER BY date DESC, created_at DESC LIMIT 300`,
    params.gid, capsuleId, capsuleId);
  const currencies = q.all('SELECT DISTINCT currency FROM expenses WHERE group_id = ?', params.gid).map((r) => r.currency);
  if (!currencies.length) currencies.push('TRY');
  return { expenses: list.map(expenseJson), summaries: currencies.map((c) => balances(params.gid, c)) };
});

route('POST', '/api/groups/:gid/expenses', ({ user, params, body }) => {
  requireMember(params.gid, user.id);
  const kind = oneOf(body.kind || 'expense', 'Tür', ['expense', 'settlement']);
  const cents = Math.round(num(body.amount, 'Tutar', { min: 0.01, max: 10_000_000 }) * 100);
  const members = memberIds(params.gid);
  const paidBy = body.paidById || user.id;
  if (!members.includes(paidBy)) throw bad('Ödeyen kişi grubun üyesi olmalı.');
  const participants = [...new Set(body.participantIds?.length ? body.participantIds : members)];
  if (participants.some((id) => !members.includes(id))) throw bad('Katılımcılar grubun üyesi olmalı.');
  if (kind === 'settlement' && participants.length !== 1) throw bad('Ödeme tek bir kişiye yapılır.');
  if (body.capsuleId) loadInGroup('capsules', body.capsuleId, user.id, 'Kapsül');
  const id = newId();
  const base = Math.floor(cents / participants.length);
  let rest = cents - base * participants.length;
  tx(() => {
    q.run(`INSERT INTO expenses (id, group_id, title, kind, amount_cents, currency, paid_by, capsule_id, date, created_by, created_at)
           VALUES (?,?,?,?,?,?,?,?,?,?,?)`, id, params.gid,
      kind === 'settlement' ? (str(body.title, 'Başlık', { max: 80, required: false }) || 'Hesaplaşma') : str(body.title, 'Başlık', { min: 1, max: 80 }),
      kind, cents, oneOf(body.currency || 'TRY', 'Para birimi', ['TRY', 'EUR', 'USD', 'GBP']), paidBy, body.capsuleId || null,
      dateStr(body.date || todayStr(), 'Tarih'), user.id, nowIso());
    for (const pid of participants) {
      const extra = rest > 0 ? 1 : 0;
      rest -= extra;
      q.run('INSERT INTO expense_shares (expense_id, user_id, share_cents) VALUES (?,?,?)', id, pid, base + extra);
    }
  });
  return expenseJson(q.get('SELECT * FROM expenses WHERE id = ?', id));
});

route('DELETE', '/api/expenses/:id', ({ user, params }) => {
  const e = loadInGroup('expenses', params.id, user.id, 'Harcama');
  if (e.created_by !== user.id) throw forbidden('Sadece ekleyen silebilir.');
  q.run('DELETE FROM expenses WHERE id = ?', e.id);
  return { ok: true };
});

// ---------- Ana sayfa özeti: "bugün ne yapmalıyım?" ----------

route('GET', '/api/groups/:gid/home', ({ user, params }) => {
  requireMember(params.gid, user.id);
  const gid = params.gid;
  const week = isoWeek();
  const today = todayStr();
  const voiceDone = !!q.get('SELECT 1 FROM voice_entries WHERE group_id = ? AND user_id = ? AND week = ?', gid, user.id, week);
  const voiceCount = q.get('SELECT COUNT(*) AS n FROM voice_entries WHERE group_id = ? AND week = ?', gid, week).n;
  const weeklyDone = !!q.get('SELECT 1 FROM weekly_answers WHERE group_id = ? AND user_id = ? AND week = ?', gid, user.id, week);
  const myTasks = q.all('SELECT * FROM tasks WHERE group_id = ? AND assignee_id = ? AND month = ? AND done_at IS NULL', gid, user.id, monthStr())
    .map((t) => taskJson(t, user.id));
  const nextPlans = q.all('SELECT * FROM plans WHERE group_id = ?', gid)
    .map((p) => planJson(p, user.id)).filter((p) => p.next.length)
    .sort((a, b) => a.next[0].date.localeCompare(b.next[0].date)).slice(0, 3);
  const in30 = new Date(Date.now() + 30 * 86400_000).toISOString().slice(0, 10);
  const specials = q.all('SELECT * FROM special_days WHERE group_id = ? AND date >= ? AND date <= ? ORDER BY date LIMIT 5', gid, today, in30)
    .map((d) => ({ id: d.id, title: d.title, emoji: d.emoji, date: d.date, honoree: d.honoree_id ? publicUser(d.honoree_id) : null,
      needsMyVideo: d.honoree_id !== user.id && !q.get('SELECT 1 FROM special_videos WHERE special_day_id = ? AND user_id = ?', d.id, user.id) }));
  const birthdayToday = user.birthday && user.birthday.slice(5) === today.slice(5);
  const year = Number(today.slice(0, 4));
  const interviewPending = !!user.birthday && user.birthday.slice(5) <= today.slice(5) &&
    !q.get('SELECT 1 FROM interviews WHERE user_id = ? AND year = ?', user.id, year);
  const md = today.slice(5);
  const onThisDay = q.get(`SELECT COUNT(*) AS n FROM events WHERE group_id = ? AND strftime('%m-%d', occurred_at) = ? AND substr(occurred_at,1,4) < ?`, gid, md, today.slice(0, 4)).n;
  const openPolls = q.all('SELECT * FROM polls WHERE group_id = ? AND (closes_at IS NULL OR closes_at > ?) ORDER BY created_at DESC LIMIT 5', gid, nowIso())
    .map((p) => pollJson(p, user.id)).filter((p) => !p.myVotes.length);
  return {
    week, today, birthdayToday, interviewPending, interviewYear: year,
    voice: { done: voiceDone, count: voiceCount, memberCount: memberIds(gid).length },
    weeklyQuestion: { done: weeklyDone },
    myOpenTasks: myTasks, nextPlans, upcomingSpecialDays: specials, onThisDayCount: onThisDay, openPolls,
  };
});
