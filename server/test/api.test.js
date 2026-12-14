// Uçtan uca API testleri: geçici bir veri klasörüyle gerçek HTTP sunucusu açılır.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'dostbagi-test-'));
process.env.DATA_DIR = tmp;
process.env.DB_FILE = path.join(tmp, 'test.db');
process.env.MEDIA_DIR = path.join(tmp, 'media');
process.env.BACKUP_DIR = path.join(tmp, 'backups');

const { openDb, closeDb } = await import('../src/db.js');
const { createServer } = await import('../src/app.js');
const { occurrences } = await import('../src/routes/together.js');
const { runBackup } = await import('../src/backup.js');
const { loadOrCreateKey, signAnnouncement } = await import('../src/discovery.js');
const { isoWeek } = await import('../src/util.js');

let server;
let base;

before(async () => {
  openDb();
  server = createServer();
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(() => {
  server.close();
  closeDb();
  try { fs.rmSync(tmp, { recursive: true, force: true }); } catch {}
});

async function api(method, p, { token, body, raw, headers } = {}) {
  const r = await fetch(base + p, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: raw ?? (body ? JSON.stringify(body) : undefined),
  });
  const text = await r.text();
  let json;
  try { json = JSON.parse(text); } catch { json = text; }
  return { status: r.status, json };
}

const ok = async (...a) => {
  const r = await api(...a);
  assert.equal(r.status, 200, `${a[0]} ${a[1]} → ${r.status} ${JSON.stringify(r.json)}`);
  return r.json;
};

const users = {};

test('kayıt, giriş ve profil', async () => {
  for (const [u, n, b] of [['selim', 'Selim', '1998-03-10'], ['ayse', 'Ayşe', '1997-12-14'], ['mert', 'Mert', null]]) {
    const r = await ok('POST', '/api/auth/register', { body: { username: u, password: 'gizli-sifre-1', displayName: n, birthday: b } });
    users[u] = r;
  }
  const dup = await api('POST', '/api/auth/register', { body: { username: 'Selim', password: 'gizli-sifre-1', displayName: 'X' } });
  assert.equal(dup.status, 400);
  const bad = await api('POST', '/api/auth/login', { body: { username: 'selim', password: 'yanlis-sifre' } });
  assert.equal(bad.status, 401);
  const login = await ok('POST', '/api/auth/login', { body: { username: 'SELIM', password: 'gizli-sifre-1' } });
  assert.ok(login.token);
  const me = await ok('PATCH', '/api/me', { token: login.token, body: { bio: 'Merhaba' } });
  assert.equal(me.bio, 'Merhaba');
  assert.equal((await api('GET', '/api/me')).status, 401);
});

let group;
test('grup kurma ve davet', async () => {
  const s = users.selim.token;
  group = await ok('POST', '/api/groups', { token: s, body: { name: 'Kanka Grubu', emoji: '🍻' } });
  assert.equal(group.myRole, 'admin');
  await ok('POST', '/api/groups/join', { token: users.ayse.token, body: { code: group.inviteCode.toLowerCase() } });
  await ok('POST', '/api/groups/join', { token: users.mert.token, body: { code: group.inviteCode } });
  const g = await ok('GET', `/api/groups/${group.id}`, { token: s });
  assert.equal(g.members.length, 3);
  // Üye olmayan erişemez
  const other = await ok('POST', '/api/auth/register', { body: { username: 'yabanci', password: 'gizli-sifre-1', displayName: 'Y' } });
  assert.equal((await api('GET', `/api/groups/${group.id}`, { token: other.token })).status, 403);
  assert.equal((await api('GET', `/api/users/${users.selim.user.id}`, { token: other.token })).status, 403);
});

let photo;
test('medya yükleme, imzalı adres ve Range', async () => {
  const bytes = Buffer.alloc(5000, 7);
  photo = await ok('POST', `/api/media?kind=photo&ext=jpg&groupId=${group.id}&width=10&height=10`, { token: users.selim.token, raw: bytes, headers: { 'Content-Type': 'image/jpeg' } });
  assert.match(photo.url, /^\/media\/.+\?e=\d+&s=/);
  const full = await fetch(base + photo.url);
  assert.equal(full.status, 200);
  assert.equal((await full.arrayBuffer()).byteLength, 5000);
  const part = await fetch(base + photo.url, { headers: { Range: 'bytes=100-199' } });
  assert.equal(part.status, 206);
  assert.equal((await part.arrayBuffer()).byteLength, 100);
  const tampered = await fetch(base + photo.url.replace(/s=./, 's=X'));
  assert.equal(tampered.status, 403);
  const badExt = await api('POST', `/api/media?kind=photo&ext=exe`, { token: users.selim.token, raw: bytes });
  assert.equal(badExt.status, 400);
  const thumb = await ok('POST', `/api/media/${photo.id}/thumb`, { token: users.selim.token, raw: Buffer.alloc(100, 1) });
  assert.ok(thumb.thumbUrl.includes('/thumb?'));
});

test('kapsül, öğeler, tepkiler, yorumlar ve zaman tüneli', async () => {
  const s = users.selim.token;
  const c = await ok('POST', `/api/groups/${group.id}/capsules`, { token: s, body: { title: 'Kayak Tatili', emoji: '⛷️', startDate: '2026-01-10', endDate: '2026-01-15', location: 'Uludağ' } });
  const item = await ok('POST', `/api/capsules/${c.id}/items`, { token: s, body: { type: 'photo', mediaId: photo.id, text: 'Zirvede' } });
  await ok('POST', `/api/capsules/${c.id}/items`, { token: users.ayse.token, body: { type: 'note', text: 'Mert yine düştü 😂' } });
  const r1 = await ok('POST', '/api/reactions', { token: users.ayse.token, body: { targetType: 'item', targetId: item.id, emoji: '❤️' } });
  assert.deepEqual(r1.reactions, [{ emoji: '❤️', count: 1, mine: true }]);
  await ok('POST', '/api/comments', { token: users.mert.token, body: { targetType: 'item', targetId: item.id, text: 'Efsane' } });
  const detail = await ok('GET', `/api/capsules/${c.id}`, { token: s });
  assert.equal(detail.items.length, 2);
  assert.equal(detail.items[0].commentCount + detail.items[1].commentCount, 1);
  assert.equal(detail.photoCount, 1);
  const list = await ok('GET', `/api/groups/${group.id}/capsules`, { token: s });
  assert.ok(list[0].cover);
  const tl = await ok('GET', `/api/groups/${group.id}/timeline`, { token: s });
  assert.ok(tl.events.some((e) => e.type === 'capsule_item' && e.payload.media));
  // Başkasının öğesini silemez
  assert.equal((await api('DELETE', `/api/items/${item.id}`, { token: users.mert.token })).status, 403);
});

test('zaman kapsülü kilitliyken içerik gizli', async () => {
  const s = users.selim.token;
  const unlockAt = new Date(Date.now() + 365 * 86400_000).toISOString();
  const c = await ok('POST', `/api/groups/${group.id}/capsules`, { token: s, body: { title: '5 yıl sonra', unlockAt } });
  assert.equal(c.locked, true);
  await ok('POST', `/api/capsules/${c.id}/items`, { token: users.ayse.token, body: { type: 'note', text: 'Gelecekteki bize' } });
  const d = await ok('GET', `/api/capsules/${c.id}`, { token: s });
  assert.equal(d.items.length, 0);
  assert.equal(d.itemCount, 1);
  const tl = await ok('GET', `/api/groups/${group.id}/timeline?type=time_capsule_item`, { token: s });
  assert.equal(tl.events[0].payload.text, undefined);
});

test('profil cevapları ve doğum günü röportajı', async () => {
  const s = users.selim.token;
  await ok('PUT', '/api/me/profile-answers', { token: s, body: { answers: { fav_food: 'Mantı', bilinmeyen: 'x' } } });
  const year = new Date().getFullYear();
  const bad = await api('PUT', `/api/me/interviews/${year}`, { token: s, body: { answers: ['a'] } });
  assert.equal(bad.status, 400);
  await ok('PUT', `/api/me/interviews/${year}`, { token: s, body: { answers: ['a', 'b', 'c', 'd', 'e'] } });
  const p = await ok('GET', `/api/users/${users.selim.user.id}`, { token: users.ayse.token });
  assert.equal(p.answers.fav_food, 'Mantı');
  assert.equal(p.answers.bilinmeyen, undefined);
  assert.equal(p.interviews[0].answers.length, 5);
  assert.equal((await api('PUT', `/api/me/interviews/${year - 5}`, { token: s, body: { answers: ['a', 'b', 'c', 'd', 'e'] } })).status, 400);
});

test('özel gün videoları: kutlanan kişiye sürpriz', async () => {
  const days = await ok('GET', `/api/groups/${group.id}/special-days`, { token: users.selim.token });
  const all = [...days.upcoming, ...days.past];
  assert.ok(all.some((d) => d.kind === 'birthday'));
  const future = new Date(Date.now() + 10 * 86400_000).toISOString().slice(0, 10);
  const sd = await ok('POST', `/api/groups/${group.id}/special-days`, { token: users.selim.token, body: { title: 'Mert terfi aldı', date: future, honoreeId: users.mert.user.id, kind: 'achievement' } });
  const vid = await ok('POST', `/api/media?kind=video&ext=mp4&groupId=${group.id}&duration=45`, { token: users.ayse.token, raw: Buffer.alloc(1000, 2) });
  await ok('POST', `/api/special-days/${sd.id}/videos`, { token: users.ayse.token, body: { mediaId: vid.id, message: 'Tebrikler!' } });
  const forMert = await ok('GET', `/api/special-days/${sd.id}`, { token: users.mert.token });
  assert.equal(forMert.revealed, false);
  assert.equal(forMert.videos.length, 0);
  assert.equal(forMert.videoCount, 1);
  const forSelim = await ok('GET', `/api/special-days/${sd.id}`, { token: users.selim.token });
  assert.equal(forSelim.videos.length, 1);
  const longVid = await ok('POST', `/api/media?kind=video&ext=mp4&groupId=${group.id}&duration=120`, { token: users.selim.token, raw: Buffer.alloc(1000, 2) });
  assert.equal((await api('POST', `/api/special-days/${sd.id}/videos`, { token: users.selim.token, body: { mediaId: longVid.id } })).status, 400);
  assert.equal((await api('POST', `/api/special-days/${sd.id}/videos`, { token: users.mert.token, body: { mediaId: vid.id } })).status, 400);
});

test('ses günlüğü: kendi kaydını atınca açılır', async () => {
  const a = await ok('POST', `/api/media?kind=audio&ext=m4a&groupId=${group.id}&duration=80`, { token: users.ayse.token, raw: Buffer.alloc(800, 3) });
  await ok('POST', `/api/groups/${group.id}/voice`, { token: users.ayse.token, body: { mediaId: a.id, mood: '😊' } });
  const before = await ok('GET', `/api/groups/${group.id}/voice`, { token: users.selim.token });
  assert.equal(before.revealed, false);
  assert.equal(before.entries.length, 0);
  assert.equal(before.submitted.length, 1);
  const b = await ok('POST', `/api/media?kind=audio&ext=m4a&groupId=${group.id}&duration=60`, { token: users.selim.token, raw: Buffer.alloc(800, 3) });
  await ok('POST', `/api/groups/${group.id}/voice`, { token: users.selim.token, body: { mediaId: b.id } });
  const after = await ok('GET', `/api/groups/${group.id}/voice`, { token: users.selim.token });
  assert.equal(after.entries.length, 2);
  assert.equal(after.week, isoWeek());
});

test('haftalık soru ve şakalar', async () => {
  const q1 = await ok('GET', `/api/groups/${group.id}/weekly-question`, { token: users.mert.token });
  assert.ok(q1.question);
  await ok('PUT', `/api/groups/${group.id}/weekly-question`, { token: users.selim.token, body: { answer: 'Kedi videoları' } });
  const q2 = await ok('GET', `/api/groups/${group.id}/weekly-question`, { token: users.mert.token });
  assert.equal(q2.answers.length, 0);
  assert.equal(q2.answeredCount, 1);
  assert.equal(q2.question, q1.question);
  const j = await ok('POST', `/api/groups/${group.id}/jokes`, { token: users.ayse.token, body: { title: 'Patates olayı', quote: 'Ben patates sevmem ki', saidById: users.mert.user.id } });
  assert.equal(j.saidBy.displayName, 'Mert');
});

test('masa oyunları: skor, sıralama ve ELO', async () => {
  const s = users.selim.token;
  const g = await ok('POST', `/api/groups/${group.id}/games`, { token: s, body: { name: 'Catan', emoji: '🐑' } });
  await ok('POST', `/api/games/${g.id}/sessions`, { token: s, body: { results: [
    { userId: users.selim.user.id, score: 10 }, { userId: users.ayse.user.id, score: 8 }, { userId: users.mert.user.id, score: 8 },
  ] } });
  const sess = await ok('POST', `/api/games/${g.id}/sessions`, { token: s, body: { results: [
    { userId: users.selim.user.id, score: 6 }, { userId: users.ayse.user.id, score: 10 },
  ] } });
  assert.equal(sess.results[0].user.id, users.ayse.user.id);
  const detail = await ok('GET', `/api/games/${g.id}`, { token: users.ayse.token });
  assert.equal(detail.sessions.length, 2);
  assert.equal(detail.record.score, 10);
  const selimRow = detail.leaderboard.find((r) => r.user.id === users.selim.user.id);
  assert.equal(selimRow.wins, 1);
  assert.equal(selimRow.plays, 2);
  const firstSession = detail.sessions[1];
  assert.equal(firstSession.results[1].rank, 2);
  assert.equal(firstSession.results[2].rank, 2);
  const all = await ok('GET', `/api/groups/${group.id}/games`, { token: s });
  assert.equal(all.games[0].sessionCount, 2);
});

test('spor ve meydan okuma', async () => {
  const today = new Date().toISOString().slice(0, 10);
  await ok('POST', '/api/me/activities', { token: users.selim.token, body: { type: 'kosu', amount: 5.5 } });
  await ok('POST', '/api/me/activities', { token: users.ayse.token, body: { type: 'kosu', amount: 10 } });
  await ok('POST', '/api/me/activities', { token: users.ayse.token, body: { type: 'yoga', amount: 30 } });
  const ch = await ok('POST', `/api/groups/${group.id}/challenges`, { token: users.selim.token, body: {
    title: 'Aralık 100 km', activityType: 'kosu', metric: 'km', target: 100, mode: 'team', startDate: today.slice(0, 8) + '01', endDate: '2099-12-31' } });
  assert.equal(ch.total, 15.5);
  assert.equal(ch.participants[0].user.displayName, 'Ayşe');
  const acts = await ok('GET', `/api/groups/${group.id}/activities`, { token: users.mert.token });
  assert.equal(acts.activities.length, 3);
  assert.ok(acts.summary.find((s) => s.user.displayName === 'Selim').streak >= 1);
});

test('plan tekrarları: her ayın ilk cuması, haftalık, son', () => {
  assert.deepEqual(occurrences({ recurrence: 'monthly', nth: 1, weekday: 5 }, '2026-12-01', 3), ['2026-12-04', '2027-01-01', '2027-02-05']);
  assert.deepEqual(occurrences({ recurrence: 'monthly', nth: -1, weekday: 7 }, '2026-12-01', 2), ['2026-12-27', '2027-01-31']);
  assert.deepEqual(occurrences({ recurrence: 'weekly', weekday: 3 }, '2026-12-14', 2), ['2026-12-16', '2026-12-23']);
  assert.deepEqual(occurrences({ recurrence: 'monthly', nth: 1, weekday: 5 }, '2026-12-05', 1), ['2027-01-01']);
  assert.deepEqual(occurrences({ recurrence: 'once', date: '2026-12-20' }, '2026-12-14', 3), ['2026-12-20']);
});

test('planlar, katılım ve oylama', async () => {
  const s = users.selim.token;
  const p = await ok('POST', `/api/groups/${group.id}/plans`, { token: s, body: { title: 'Aylık yemek', recurrence: 'monthly', nth: 1, weekday: 5, time: '20:00', rotateHost: true } });
  assert.equal(p.next.length, 3);
  assert.ok(p.next[0].host);
  const r = await ok('POST', `/api/plans/${p.id}/rsvp`, { token: users.ayse.token, body: { date: p.next[0].date, status: 'yes' } });
  assert.equal(r.next[0].yes.length, 1);
  const poll = await ok('POST', `/api/groups/${group.id}/polls`, { token: s, body: { question: 'Nerede?', options: ['Kadıköy', 'Beşiktaş'] } });
  const voted = await ok('POST', `/api/polls/${poll.id}/vote`, { token: users.mert.token, body: { optionIndexes: [1] } });
  assert.equal(voted.options[1].voters.length, 1);
  assert.equal((await api('POST', `/api/polls/${poll.id}/vote`, { token: users.mert.token, body: { optionIndexes: [0, 1] } })).status, 400);
});

test('aylık görev dağıtma ve tamamlama', async () => {
  const r = await ok('POST', `/api/groups/${group.id}/tasks/distribute`, { token: users.selim.token, body: { titles: ['Kitap öner', 'Yeni bir tarif dene', 'Fotoğraf çek', 'Mektup yaz'] } });
  assert.equal(r.tasks.length, 4);
  const counts = {};
  for (const t of r.tasks) counts[t.assignee.id] = (counts[t.assignee.id] || 0) + 1;
  assert.equal(Object.keys(counts).length, 3);
  const mine = r.tasks.find((t) => t.assignee.id === users.ayse.user.id);
  assert.equal((await api('POST', `/api/tasks/${mine.id}/complete`, { token: users.mert.token, body: {} })).status, 403);
  const done = await ok('POST', `/api/tasks/${mine.id}/complete`, { token: users.ayse.token, body: { note: 'Bitti' } });
  assert.equal(done.done, true);
});

test('ortak harcamalar ve hesaplaşma', async () => {
  const s = users.selim.token;
  await ok('POST', `/api/groups/${group.id}/expenses`, { token: s, body: { title: 'Market', amount: 300 } });
  await ok('POST', `/api/groups/${group.id}/expenses`, { token: s, body: { title: 'Benzin', amount: 100, paidById: users.ayse.user.id, participantIds: [users.ayse.user.id, users.mert.user.id] } });
  const e = await ok('GET', `/api/groups/${group.id}/expenses`, { token: users.mert.token });
  const bal = Object.fromEntries(e.summaries[0].balances.map((b) => [b.user.displayName, b.amount]));
  assert.deepEqual(bal, { Selim: 200, Ayşe: -50, Mert: -150 });
  const total = e.summaries[0].settlements.reduce((a, x) => a + x.amount, 0);
  assert.equal(total, 200);
  await ok('POST', `/api/groups/${group.id}/expenses`, { token: users.mert.token, body: { kind: 'settlement', amount: 150, participantIds: [users.selim.user.id] } });
  const e2 = await ok('GET', `/api/groups/${group.id}/expenses`, { token: s });
  assert.equal(e2.summaries[0].settlements.length, 1);
});

test('ana sayfa, geçen yıl bugün ve yıl özeti', async () => {
  const home = await ok('GET', `/api/groups/${group.id}/home`, { token: users.selim.token });
  assert.equal(home.voice.done, true);
  assert.equal(home.weeklyQuestion.done, true);
  const otd = await ok('GET', `/api/groups/${group.id}/on-this-day?date=2027-01-12`, { token: users.selim.token });
  assert.ok(Array.isArray(otd.years));
  const w = await ok('GET', `/api/groups/${group.id}/wrapped?year=${new Date().getFullYear()}`, { token: users.selim.token });
  assert.equal(w.photos, 1);
  assert.ok(w.gamesPlayed >= 2);
  assert.equal(w.topWinner.count, 1);
});

test('yedekleme ve keşif imzası', async () => {
  const st = await runBackup();
  assert.equal(st.lastError, null);
  assert.ok(fs.readdirSync(process.env.BACKUP_DIR).some((f) => f.endsWith('.db.gz')));
  const key = loadOrCreateKey();
  const a = signAnnouncement('https://ornek.trycloudflare.com', key, 1);
  const crypto = await import('node:crypto');
  const pub = crypto.createPublicKey({ key: Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), Buffer.from(key.publicKeyBase64, 'base64')]), format: 'der', type: 'spki' });
  assert.ok(crypto.verify(null, Buffer.from(`${a.u}|${a.t}`), pub, Buffer.from(a.s, 'base64')));
});

test('gruptan ayrılma kuralları', async () => {
  assert.equal((await api('DELETE', `/api/groups/${group.id}/members/me`, { token: users.selim.token })).status, 400);
  await ok('DELETE', `/api/groups/${group.id}/members/me`, { token: users.mert.token });
  assert.equal((await api('GET', `/api/groups/${group.id}/timeline`, { token: users.mert.token })).status, 403);
});
