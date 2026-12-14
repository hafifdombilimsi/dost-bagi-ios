import { config } from './config.js';
import { openDb } from './db.js';
import { createServer, setHealthExtra } from './app.js';
import { startDiscovery, discoveryStatus } from './discovery.js';
import { scheduleBackups, backupStatus } from './backup.js';

openDb();
const server = createServer();
server.requestTimeout = 0; // büyük video yüklemeleri uzun sürebilir
server.headersTimeout = 60_000;
server.listen(config.port, config.host, () => {
  console.log(`[dost-bagi] ${new Date().toISOString()} http://${config.host}:${config.port} üzerinde çalışıyor`);
});

setHealthExtra(() => ({ publicUrl: discoveryStatus().url, lastBackup: backupStatus().last }));
startDiscovery();
scheduleBackups();

const shutdown = () => {
  console.log('[dost-bagi] kapanıyor');
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 3000).unref();
};
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
