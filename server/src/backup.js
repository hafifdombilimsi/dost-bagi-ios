// Yedekleme:
//  1) Her gece 03:30'da veritabanının tutarlı bir kopyası alınır (VACUUM INTO) ve gzip'lenir. Son 14 gün tutulur.
//  2) BACKUP_MIRROR_DIR tanımlıysa (ör. başka bir disk, ağ paylaşımı ya da OneDrive/Google Drive klasörü)
//     veritabanı yedeği ve tüm medya oraya artımlı olarak kopyalanır.
//  3) BACKUP_RCLONE_REMOTE tanımlıysa (ör. "b2:dostbagi") ve rclone kuruluysa, rclone ile buluta eşitlenir.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { pipeline } from 'node:stream/promises';
import { spawn } from 'node:child_process';
import { config } from './config.js';
import { getDb } from './db.js';

const STATUS_FILE = () => path.join(config.dataDir, 'backup-status.json');
let status = { last: null, lastError: null };
try { status = JSON.parse(fs.readFileSync(STATUS_FILE(), 'utf8')); } catch {}

export function backupStatus() {
  return status;
}

function save() {
  try { fs.writeFileSync(STATUS_FILE(), JSON.stringify(status, null, 2)); } catch {}
}

async function snapshotDb() {
  fs.mkdirSync(config.backupDir, { recursive: true });
  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  const raw = path.join(config.backupDir, `dostbagi-${stamp}.db`);
  getDb().exec(`VACUUM INTO '${raw.replace(/'/g, "''")}'`);
  const gz = raw + '.gz';
  await pipeline(fs.createReadStream(raw), zlib.createGzip({ level: 9 }), fs.createWriteStream(gz));
  fs.rmSync(raw);
  // 14 günden eski yedekleri sil
  const cutoff = Date.now() - 14 * 86400_000;
  for (const f of fs.readdirSync(config.backupDir)) {
    const p = path.join(config.backupDir, f);
    if (f.endsWith('.db.gz') && fs.statSync(p).mtimeMs < cutoff) fs.rmSync(p);
  }
  return gz;
}

function mirrorDir(src, dst) {
  let copied = 0;
  if (!fs.existsSync(src)) return 0;
  fs.mkdirSync(dst, { recursive: true });
  for (const e of fs.readdirSync(src, { withFileTypes: true })) {
    const s = path.join(src, e.name);
    const d = path.join(dst, e.name);
    if (e.isDirectory()) copied += mirrorDir(s, d);
    else {
      const ss = fs.statSync(s);
      let need = true;
      try { need = fs.statSync(d).size !== ss.size; } catch {}
      if (need) { fs.copyFileSync(s, d); copied++; }
    }
  }
  return copied;
}

function rclone(args) {
  return new Promise((resolve, reject) => {
    const p = spawn(process.env.RCLONE_PATH || 'rclone', args, { stdio: 'ignore', windowsHide: true });
    p.on('error', reject);
    p.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`rclone çıkış kodu ${code}`))));
  });
}

export async function runBackup() {
  const started = new Date().toISOString();
  try {
    const gz = await snapshotDb();
    const notes = [`db: ${path.basename(gz)}`];
    // Anahtarlar da yedeklenir: discovery-key.json kaybolursa uygulama sunucunun yeni adresini doğrulayamaz.
    const keysDir = path.join(config.backupDir, 'keys');
    fs.mkdirSync(keysDir, { recursive: true });
    for (const f of ['discovery-key.json', 'media-secret.key']) {
      const src = path.join(config.dataDir, f);
      if (fs.existsSync(src)) fs.copyFileSync(src, path.join(keysDir, f));
    }
    const mirror = process.env.BACKUP_MIRROR_DIR;
    if (mirror) {
      const n = mirrorDir(config.backupDir, path.join(mirror, 'db')) + mirrorDir(config.mediaDir, path.join(mirror, 'media'));
      notes.push(`ayna: ${n} dosya kopyalandı`);
    }
    const remote = process.env.BACKUP_RCLONE_REMOTE;
    if (remote) {
      await rclone(['copy', config.backupDir, `${remote}/db`]);
      await rclone(['copy', config.mediaDir, `${remote}/media`]);
      notes.push(`rclone: ${remote}`);
    }
    status = { last: started, lastError: null, notes };
  } catch (e) {
    status = { ...status, lastError: `${started} ${e.message}` };
    console.error('[yedek] hata', e);
  }
  save();
  return status;
}

export function scheduleBackups() {
  const check = () => {
    const now = new Date();
    const lastDay = status.last ? status.last.slice(0, 10) : '';
    const today = now.toISOString().slice(0, 10);
    // UTC 00:30 = Türkiye 03:30
    if (lastDay !== today && now.getUTCHours() * 60 + now.getUTCMinutes() >= 30) runBackup();
  };
  setTimeout(check, 60_000).unref();
  setInterval(check, 10 * 60_000).unref();
}
