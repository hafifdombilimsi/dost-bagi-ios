# Kurulum: Selim'in yapacakları

Sunucu tarafı hazır ve bu bilgisayarda çalışıyor. Aşağıdakiler senin hesaplarına bağlı olduğu için senin elinden geçmeli. Şifre hiçbir yerde istenmez.

## 1. GitHub reposu (2 dakika)

1. https://github.com/new → Ad: `dost-bagi-ios` → **Private** ya da Public, fark etmez → "Create repository" (README ekleme, boş kalsın).
2. Bu bilgisayarda PowerShell'de:

   ```powershell
   cd "C:\Users\Administrator\Desktop\Dost Bağı"
   git remote add origin https://github.com/hafifdombilimsi/dost-bagi-ios.git
   git push -u origin main
   ```

   İlk push'ta tarayıcıda GitHub girişi açılır, onaylaman yeterli.

İlk push'tan sonra **Actions** sekmesinde "iOS" iş akışı uygulamayı derler. Derleme hatası çıkarsa Claude düzeltir.

## 2. Apple anahtarları (Ajan'da yaptığın gibi, 5 dakika)

Ajan için kullandığın App Store Connect API anahtarını (masaüstündeki `AuthKey_55PB56ND77.p8`) aynen kullanabilirsin, yeni anahtar gerekmez.

Repo → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**. Dört secret (Ajan reposundakilerle aynı değerler):

| Ad | Değer |
| --- | --- |
| `APPLE_TEAM_ID` | Team ID (developer.apple.com → Membership) |
| `ASC_KEY_ID` | `55PB56ND77` |
| `ASC_ISSUER_ID` | App Store Connect → Users and Access → Integrations sayfasındaki Issuer ID |
| `ASC_KEY_P8` | `.p8` dosyasını Not Defteri ile aç, **tüm içeriğini** yapıştır |

## 3. App Store Connect'te uygulama kaydı

1. Repo → **Actions** → **iOS** → **Run workflow** (main). İlk çalışma bundle ID'yi (`com.hafifdombilimsi.dostbagi`) Apple hesabına kaydeder. Uygulama kaydı henüz olmadığı için yükleme adımı bu ilk seferde hata verebilir, normal.
2. https://appstoreconnect.apple.com → **Apps** → **+** → **New App**: Platform iOS, Ad **Dost Bağı** (alınmışsa "Dost Bağı Anılar"), Dil Türkçe, Bundle ID `com.hafifdombilimsi.dostbagi`, SKU `dost-bagi-ios`.
3. Workflow'u tekrar çalıştır. Birkaç dakika sonra build **TestFlight** sekmesinde görünür.

## 4. Arkadaşlarını TestFlight'a ekle

- **Harici test (önerilen):** TestFlight → **External Testing** → **+** grup oluştur ("Dostlar") → build'i ekle → **Public Link**'i aç. İlk build için Apple kısa bir beta incelemesi yapar (genelde 1 gün). Sonra linki iki grubuna gönderirsin, herkes TestFlight'tan kurar.
- Kendin hemen denemek için: **Internal Testing** grubuna kendini ekle.

## 5. Uygulamada ilk adımlar

1. Uygulamayı aç → **Hesap aç** (kullanıcı adı, şifre, doğum günü).
2. **Yeni grup kur** → ör. "Lise Tayfası". Profil sekmesinde **Arkadaşını davet et** ile kodu paylaş.
3. İkinci grubun için Profil → **Yeni grup kur ya da katıl**.

## İsteğe bağlı ama önemli

### Makine dışı yedek
Sunucu her gece veritabanını `server\data\backups` klasörüne yedekliyor ama bu klasör aynı diskte. Disk bozulursa anılar gider. Birini seç ve `server\.env` dosyasına ekle (Claude yapabilir, sadece hedefi söyle):

- **OneDrive / Google Drive masaüstü uygulaması** kuruluysa: `BACKUP_MIRROR_DIR=C:\Users\Administrator\OneDrive\DostBagiYedek`
- **Backblaze B2 / Cloudflare R2** (ücretsiz katman yeterli): rclone kurulur, `BACKUP_RCLONE_REMOTE=b2:dostbagi-yedek`

### Kalıcı adres (alan adın varsa)
Şu an ücretsiz Cloudflare tüneli kullanılıyor. Adresi her yeniden başlatmada değişir ama uygulama yeni adresi kendiliğinden bulur (imzalı duyuru), kimsenin bir şey yapması gerekmez. Kendi alan adın olursa Cloudflare Zero Trust'ta bir tünel açıp token'ı `server\.env` dosyasına `TUNNEL_TOKEN=...` ve `PUBLIC_URL=https://...` olarak yazmak yeterli.

### Disk alanı
Sunucunun C: diski 64 GB ve şu an yaklaşık 4,5 GB boş. Fotoğraflar küçültülerek (2048 px), videolar 720p'ye dönüştürülerek yükleniyor ama iki grup için birkaç ay içinde dolabilir. Sanal makinenin diskini büyütmek (ör. +100 GB) ya da medya için ayrı bir disk eklemek gerekiyor. Ayrı disk eklersen `server\.env` içine `MEDIA_DIR=E:\DostBagiMedya` yazılır.

## Sunucu yönetimi (bilgi için)

- Windows açılışında **"Dost Bagi Sunucu"** zamanlanmış görevi olarak kendiliğinden başlar, çökerse yeniden başlar. Port: 3002 (Viamigo 3001'de, birbirine dokunmazlar).
- Güncel adres: `server\data\public-url.txt`. Kayıtlar: `server\data\server.log`.
- Yeniden kurmak/başlatmak: `powershell -ExecutionPolicy Bypass -File server\scripts\install-task.ps1`
- Elle yedek: `cd server; npm run backup`
- **`server\data\discovery-key.json` dosyasını kaybetme.** Uygulama sunucunun adresini bu anahtarla doğruluyor. Yedeklerine dahil et.
