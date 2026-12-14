import Foundation
import UIKit
import AVFoundation
import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import UserNotifications

/// Galeriden seçilen videoyu geçici bir dosyaya alır.
struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return MovieFile(url: dest)
        }
    }
}

enum MediaService {
    // MARK: Fotoğraf

    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func uploadPhoto(_ image: UIImage, groupId: String?) async throws -> MediaRef {
        let big = resized(image, maxSide: 2048)
        guard let data = big.jpegData(compressionQuality: 0.82) else { throw APIError(status: 0, message: "Fotoğraf hazırlanamadı.") }
        var query = ["kind": "photo", "ext": "jpg",
                     "width": String(Int(big.size.width)), "height": String(Int(big.size.height))]
        if let g = groupId { query["groupId"] = g }
        let media: MediaRef = try await APIClient.shared.upload("/api/media", query: query, data: data, contentType: "image/jpeg")
        let thumb = resized(image, maxSide: 480)
        if let tdata = thumb.jpegData(compressionQuality: 0.7) {
            let withThumb: MediaRef? = try? await APIClient.shared.upload("/api/media/\(media.id)/thumb", query: [:], data: tdata, contentType: "image/jpeg")
            return withThumb ?? media
        }
        return media
    }

    static func loadImage(from item: PhotosPickerItem) async -> UIImage? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return UIImage(data: data)
    }

    static func isVideo(_ item: PhotosPickerItem) -> Bool {
        item.supportedContentTypes.contains { $0.conforms(to: .movie) }
    }

    // MARK: Video

    /// Videoyu 720p MP4'e dönüştürür, kapak karesini çıkarır ve yükler.
    static func uploadVideo(_ source: URL, groupId: String?, maxDuration: Double? = nil) async throws -> MediaRef {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        if let maxDuration = maxDuration, duration > maxDuration + 1.5 {
            throw APIError(status: 0, message: "Video en fazla \(Int(maxDuration)) saniye olabilir. Bu video \(Int(duration)) saniye.")
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
            throw APIError(status: 0, message: "Video hazırlanamadı.")
        }
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { cont.resume() }
        }
        guard export.status == .completed else {
            throw APIError(status: 0, message: "Video dönüştürülemedi: \(export.error?.localizedDescription ?? "bilinmeyen hata")")
        }
        defer { try? FileManager.default.removeItem(at: out) }

        var width = 0.0, height = 0.0
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let r = CGRect(origin: .zero, size: size).applying(transform)
            width = abs(r.width); height = abs(r.height)
        }
        var query = ["kind": "video", "ext": "mp4", "duration": String(format: "%.1f", duration)]
        if width > 0 { query["width"] = String(Int(width)); query["height"] = String(Int(height)) }
        if let g = groupId { query["groupId"] = g }
        let media: MediaRef = try await APIClient.shared.upload("/api/media", query: query, fileURL: out, contentType: "video/mp4")

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        if let frame = try? await gen.image(at: CMTime(seconds: min(1, duration / 2), preferredTimescale: 600)).image,
           let tdata = UIImage(cgImage: frame).jpegData(compressionQuality: 0.7) {
            let withThumb: MediaRef? = try? await APIClient.shared.upload("/api/media/\(media.id)/thumb", query: [:], data: tdata, contentType: "image/jpeg")
            return withThumb ?? media
        }
        return media
    }

    // MARK: Ses

    static func uploadAudio(_ file: URL, groupId: String, duration: Double) async throws -> MediaRef {
        let query = ["kind": "audio", "ext": "m4a", "groupId": groupId, "duration": String(format: "%.1f", duration)]
        return try await APIClient.shared.upload("/api/media", query: query, fileURL: file, contentType: "audio/mp4")
    }

    /// Kapsüle seçilen galeri ögelerini sırayla yükler ve ekler.
    static func addPickerItems(_ items: [PhotosPickerItem], capsuleId: String, groupId: String,
                               progress: @escaping (Int, Int) -> Void) async throws {
        for (i, item) in items.enumerated() {
            await MainActor.run { progress(i, items.count) }
            if isVideo(item) {
                guard let movie = try await item.loadTransferable(type: MovieFile.self) else { continue }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                let media = try await uploadVideo(movie.url, groupId: groupId)
                let _: CapsuleItem = try await APIClient.shared.post("/api/capsules/\(capsuleId)/items", ["type": "video", "mediaId": media.id])
            } else if let image = await loadImage(from: item) {
                let media = try await uploadPhoto(image, groupId: groupId)
                let _: CapsuleItem = try await APIClient.shared.post("/api/capsules/\(capsuleId)/items", ["type": "photo", "mediaId": media.id])
            }
        }
        await MainActor.run { progress(items.count, items.count) }
    }
}

// MARK: - Bildirimler (yerel hatırlatıcılar)


enum Notifications {
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Pazar 20:00 ses günlüğü ve haftalık soru, her ayın 1'i 10:00 görev hatırlatıcısı.
    static func scheduleWeeklyReminders() {
        Task {
            guard await requestPermission() else { return }
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ["weekly-voice", "weekly-question", "monthly-tasks"])

            func add(_ id: String, _ title: String, _ body: String, _ comps: DateComponents) {
                let c = UNMutableNotificationContent()
                c.title = title
                c.body = body
                c.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
            }
            var sunday = DateComponents(); sunday.weekday = 1; sunday.hour = 20
            add("weekly-voice", "Haftanı anlat 🎙️", "90 saniyelik ses günlüğünü kaydet, arkadaşlarının kayıtları açılsın.", sunday)
            var wednesday = DateComponents(); wednesday.weekday = 4; wednesday.hour = 19
            add("weekly-question", "Haftanın sorusu 💬", "Cevabını yaz, herkesin cevabını gör.", wednesday)
            var monthly = DateComponents(); monthly.day = 1; monthly.hour = 10
            add("monthly-tasks", "Yeni ay, yeni görevler ✅", "Bu ayın görevlerine göz at.", monthly)
        }
    }

    /// Grubun yaklaşan özel günleri için o sabah 09:00 hatırlatıcı.
    static func scheduleSpecialDays(_ days: [SpecialDay], myId: String?) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix("special-") })
            for d in days.prefix(30) {
                guard let date = DateFmt.parse(d.date) else { continue }
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
                comps.hour = 9
                let c = UNMutableNotificationContent()
                c.title = "\(d.emoji ?? "🎉") \(d.title)"
                c.body = d.honoree?.id == myId ? "Bugün senin günün! Arkadaşlarının videolarını izle." : "Bugün özel bir gün. 60 saniyelik videonu gönderdin mi?"
                c.sound = .default
                center.add(UNNotificationRequest(identifier: "special-\(d.id)", content: c,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
            }
        }
    }
}
