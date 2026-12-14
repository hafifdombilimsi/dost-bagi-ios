import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dataDir = process.env.DATA_DIR || path.join(root, 'data');

// server/.env (varsa) basit KEY=VALUE satırları olarak okunur. Repoya girmez.
const envFile = path.join(root, '.env');
if (fs.existsSync(envFile)) {
  for (const line of fs.readFileSync(envFile, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
    if (m && process.env[m[1]] === undefined) process.env[m[1]] = m[2].replace(/^"|"$/g, '');
  }
}

export const config = {
  root,
  dataDir,
  port: Number(process.env.PORT || 3002),
  host: process.env.HOST || '127.0.0.1',
  dbFile: process.env.DB_FILE || path.join(dataDir, 'dostbagi.db'),
  mediaDir: process.env.MEDIA_DIR || path.join(dataDir, 'media'),
  backupDir: process.env.BACKUP_DIR || path.join(dataDir, 'backups'),
  publicUrl: process.env.PUBLIC_URL || null,
  maxUploadBytes: Number(process.env.MAX_UPLOAD_MB || 300) * 1024 * 1024,
  // Bu boşsa herkes kayıt olabilir (gruplar yine de davet koduyla korunur).
  registrationCode: process.env.REGISTRATION_CODE || '',
};
