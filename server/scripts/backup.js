// Elle yedek almak için: npm run backup (sunucu çalışırken de güvenlidir).
import { openDb } from '../src/db.js';
import { runBackup } from '../src/backup.js';

openDb();
const s = await runBackup();
console.log(JSON.stringify(s, null, 2));
process.exit(s.lastError ? 1 : 0);
