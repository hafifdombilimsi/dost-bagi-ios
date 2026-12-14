// Sunucunun genel adresini bulur ve uygulamaya duyurur.
//
// - PUBLIC_URL tanımlıysa (kalıcı alan adı ile Cloudflare named tunnel) o kullanılır.
// - Tanımlı değilse cloudflared "quick tunnel" günlüğünden *.trycloudflare.com adresi okunur;
//   bu adres her yeniden başlatmada değişir. Adres Ed25519 ile imzalanıp ntfy.sh konusuna yazılır.
//   iOS uygulaması konuyu okur, imzayı gömülü açık anahtarla doğrular ve yeni adrese kendiliğinden geçer.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { config } from './config.js';

const LOG = path.join(config.dataDir, 'tunnel.log');
const URL_FILE = path.join(config.dataDir, 'public-url.txt');
const KEY_FILE = path.join(config.dataDir, 'discovery-key.json');
const URL_RE = /https:\/\/[a-z0-9-]+\.trycloudflare\.com/gi;
const REPUBLISH_MS = 60 * 60 * 1000;

let current = config.publicUrl;
let lastPublish = 0;
let lastResult = null;

export function loadOrCreateKey() {
  if (fs.existsSync(KEY_FILE)) return JSON.parse(fs.readFileSync(KEY_FILE, 'utf8'));
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  const raw = publicKey.export({ format: 'der', type: 'spki' }).subarray(-32);
  const key = {
    topic: `dostbagi-${crypto.randomBytes(12).toString('hex')}`,
    publicKeyBase64: raw.toString('base64'),
    privateKeyPem: privateKey.export({ format: 'pem', type: 'pkcs8' }),
  };
  fs.mkdirSync(config.dataDir, { recursive: true });
  fs.writeFileSync(KEY_FILE, JSON.stringify(key, null, 2));
  return key;
}

function readTunnelUrl() {
  try {
    const st = fs.statSync(LOG);
    const start = Math.max(0, st.size - 256 * 1024);
    const fd = fs.openSync(LOG, 'r');
    const buf = Buffer.alloc(st.size - start);
    fs.readSync(fd, buf, 0, buf.length, start);
    fs.closeSync(fd);
    const m = buf.toString('utf8').match(URL_RE);
    return m ? m[m.length - 1].toLowerCase() : null;
  } catch {
    return null;
  }
}

export function signAnnouncement(url, key, t = Date.now()) {
  const sig = crypto.sign(null, Buffer.from(`${url}|${t}`), crypto.createPrivateKey(key.privateKeyPem));
  return { u: url, t, s: sig.toString('base64') };
}

async function publish(url) {
  const key = loadOrCreateKey();
  const body = JSON.stringify(signAnnouncement(url, key));
  try {
    const r = await fetch(`https://ntfy.sh/${key.topic}`, { method: 'POST', body, headers: { Title: 'dost-bagi-url' } });
    lastResult = `${new Date().toISOString()} ${r.ok ? 'OK' : 'HATA ' + r.status}`;
    if (r.ok) lastPublish = Date.now();
  } catch (e) {
    lastResult = `${new Date().toISOString()} HATA ${e.message}`;
  }
}

async function tick() {
  const url = config.publicUrl || readTunnelUrl();
  if (!url) return;
  const changed = url !== current;
  if (changed) {
    current = url;
    fs.writeFileSync(URL_FILE, url + '\r\n');
    console.log(`[keşif] genel adres: ${url}`);
  }
  if (changed || Date.now() - lastPublish > REPUBLISH_MS) await publish(url);
}

export function startDiscovery() {
  loadOrCreateKey();
  tick();
  setInterval(tick, 15_000).unref();
}

export function discoveryStatus() {
  return { url: current, lastResult };
}
