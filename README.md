# Dost Bağı 🫶

Arkadaş gruplarının ortak hafızası. Native iOS (SwiftUI) uygulaması ve kendi sunucumuzda çalışan bir arka uç.

## Modüller

| Modül | Ne yapar |
| --- | --- |
| Gruplar | Bir kişi birden çok grupta olabilir. Davet koduyla katılım, yönetici/üye rolleri. |
| Anı kapsülleri | "Yaz Tatili", "Kayak Tatili" gibi kapsüllere fotoğraf, video ve not. Tepkiler ve yorumlar. |
| Zaman kapsülleri | Belirli bir tarihe kadar mühürlü kapsül; eklenenler açılış gününe kadar kimseye görünmez. |
| Zaman tüneli | Her modül aynı akışa yazar: anılar, oyunlar, sporlar, planlar, videolar... |
| Geçen yıllarda bugün | Önceki yılların aynı gününe ait anılar ve o gün açılan zaman kapsülleri. |
| Yılın özeti | Grubun yılı: fotoğraf sayısı, en çok kazanan, toplam km, yılın kapsülü... |
| Profiller | Kategorili, detaylı "hakkımda" soruları; diğer üyeler görebilir. |
| Doğum günü röportajı | Her yıl aynı 5 soru; yıllar içindeki cevaplar yan yana. |
| Özel günler | Doğum günleri kendiliğinden eklenir; başarı/kutlama günleri eklenebilir. Herkes 60 sn video çeker, kutlanan kişi videoları ancak o gün görür. |
| Ses günlüğü | Haftada bir 90 sn kayıt. Kendi kaydını atınca diğerleri açılır. |
| Haftanın sorusu | Herkes aynı soruyu cevaplar; cevaplar sen cevaplayınca görünür. |
| Masa oyunları | Oyunlar, skorlar, ELO sıralaması, rakip istatistikleri, rekorlar. |
| Spor | Aktivite kaydı, seriler (🔥), takım ya da kişisel meydan okumalar. |
| Planlar | Tek seferlik, haftalık ya da "her ayın ilk cuması" gibi planlar, katılım durumu, sırayla ev sahipliği. Tarih/mekân oylamaları. |
| Aylık görevler | Görev listesini üyelere rastgele dağıtma, kanıt fotoğrafıyla tamamlama. |
| Şaka arşivi | Grubun iç esprileri ve unutulmaz sözleri. |
| Ortak harcamalar | Eşit bölüşüm, bakiyeler ve en az transferle hesaplaşma önerisi. |

## Yapı

```
App/                 SwiftUI uygulaması (iOS 17+)
  Core/              API istemcisi, adres keşfi, medya yükleme, bildirimler, modeller
  Components/        Ortak görünümler (avatar, medya, ses kaydı, tepkiler, yorumlar)
  Features/          Ekranlar
project.yml          XcodeGen tanımı (DostBagi.xcodeproj CI'da üretilir)
server/              Node.js arka ucu (dış bağımlılık yok: yerleşik http + node:sqlite)
  src/routes/        core (hesap, grup, medya), memories (anı modülleri), together (birlikte modüller)
  scripts/           Windows görevi, Cloudflare tüneli, yedek
  test/              Uçtan uca API testleri (npm test)
.github/workflows/   iOS derleme + TestFlight, sunucu testleri
```

## Sunucu

- Node.js 22.13+ (bu makinede 24). `cd server && npm start`, testler `npm test`.
- Veriler `server/data/` altında: SQLite veritabanı, medya dosyaları, yedekler. Repoya girmez.
- İnternete Cloudflare Tunnel ile açılır. Ücretsiz tünelin adresi değişirse sunucu yeni adresi Ed25519 ile imzalayıp ntfy.sh'a yazar; uygulama imzayı doğrulayıp yeni adrese geçer.
- Medya imzalı ve süreli adreslerle sunulur; video/ses için Range desteği vardır.

Kurulum adımları için [KURULUM.md](KURULUM.md).
