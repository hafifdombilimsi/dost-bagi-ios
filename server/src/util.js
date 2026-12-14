import crypto from 'node:crypto';

export class HttpError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code || 'error';
  }
}

export const bad = (msg) => new HttpError(400, msg, 'bad_request');
export const forbidden = (msg = 'Bu işlem için yetkin yok.') => new HttpError(403, msg, 'forbidden');
export const notFound = (msg = 'Bulunamadı.') => new HttpError(404, msg, 'not_found');

export const newId = () => crypto.randomUUID();
export const nowIso = () => new Date().toISOString();

/** Basit doğrulayıcılar: hata mesajları Türkçe, uygulamada doğrudan gösterilir. */
export function str(v, name, { min = 0, max = 2000, required = true } = {}) {
  if (v === undefined || v === null || v === '') {
    if (required) throw bad(`${name} gerekli.`);
    return null;
  }
  if (typeof v !== 'string') throw bad(`${name} metin olmalı.`);
  const t = v.trim();
  if (t.length < min) throw bad(`${name} en az ${min} karakter olmalı.`);
  if (t.length > max) throw bad(`${name} en fazla ${max} karakter olabilir.`);
  return t;
}

export function num(v, name, { min = -Infinity, max = Infinity, required = true, int = false } = {}) {
  if (v === undefined || v === null || v === '') {
    if (required) throw bad(`${name} gerekli.`);
    return null;
  }
  const n = typeof v === 'number' ? v : Number(v);
  if (!Number.isFinite(n)) throw bad(`${name} sayı olmalı.`);
  if (int && !Number.isInteger(n)) throw bad(`${name} tam sayı olmalı.`);
  if (n < min || n > max) throw bad(`${name} ${min} ile ${max} arasında olmalı.`);
  return n;
}

export function oneOf(v, name, list, { required = true } = {}) {
  if (v === undefined || v === null || v === '') {
    if (required) throw bad(`${name} gerekli.`);
    return null;
  }
  if (!list.includes(v)) throw bad(`${name} geçersiz.`);
  return v;
}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
export function dateStr(v, name, { required = true } = {}) {
  if (v === undefined || v === null || v === '') {
    if (required) throw bad(`${name} gerekli.`);
    return null;
  }
  if (typeof v !== 'string' || !DATE_RE.test(v) || Number.isNaN(Date.parse(v + 'T00:00:00Z'))) {
    throw bad(`${name} YYYY-AA-GG biçiminde olmalı.`);
  }
  return v;
}

export function isoDateTime(v, name, { required = true } = {}) {
  if (v === undefined || v === null || v === '') {
    if (required) throw bad(`${name} gerekli.`);
    return null;
  }
  const t = Date.parse(v);
  if (typeof v !== 'string' || Number.isNaN(t)) throw bad(`${name} geçerli bir tarih olmalı.`);
  return new Date(t).toISOString();
}

/** ISO 8601 hafta kodu, ör. 2026-W50. Türkiye saatine göre hesaplanır. */
export function isoWeek(date = new Date()) {
  const local = toTurkeyDate(date);
  const d = new Date(Date.UTC(local.y, local.m - 1, local.d));
  const day = d.getUTCDay() || 7;
  d.setUTCDate(d.getUTCDate() + 4 - day);
  const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1));
  const week = Math.ceil(((d - yearStart) / 86400000 + 1) / 7);
  return `${d.getUTCFullYear()}-W${String(week).padStart(2, '0')}`;
}

export const WEEK_RE = /^\d{4}-W\d{2}$/;

/** Bir ISO haftasının pazartesi ve pazar tarihleri (YYYY-AA-GG). */
export function weekRange(week) {
  const [y, w] = week.split('-W').map(Number);
  const jan4 = new Date(Date.UTC(y, 0, 4));
  const day = jan4.getUTCDay() || 7;
  const monday = new Date(jan4);
  monday.setUTCDate(jan4.getUTCDate() - day + 1 + (w - 1) * 7);
  const sunday = new Date(monday);
  sunday.setUTCDate(monday.getUTCDate() + 6);
  return { start: monday.toISOString().slice(0, 10), end: sunday.toISOString().slice(0, 10) };
}

/** Uygulama Türkiye'de kullanılıyor: "bugün" hesapları Europe/Istanbul saatine göre. */
export function toTurkeyDate(date = new Date()) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: process.env.APP_TIMEZONE || 'Europe/Istanbul',
    year: 'numeric', month: '2-digit', day: '2-digit',
  }).formatToParts(date);
  const get = (t) => Number(parts.find((p) => p.type === t).value);
  return { y: get('year'), m: get('month'), d: get('day') };
}

export function todayStr(date = new Date()) {
  const { y, m, d } = toTurkeyDate(date);
  return `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
}

export function monthStr(date = new Date()) {
  return todayStr(date).slice(0, 7);
}

export function hashInt(s) {
  return crypto.createHash('sha256').update(s).digest().readUInt32BE(0);
}

export function shuffle(arr) {
  const a = [...arr];
  for (let i = a.length - 1; i > 0; i--) {
    const j = crypto.randomInt(i + 1);
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

export function parseJson(s, fallback = null) {
  try {
    return s ? JSON.parse(s) : fallback;
  } catch {
    return fallback;
  }
}
