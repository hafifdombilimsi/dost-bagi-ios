import SwiftUI
import AVKit
import AVFoundation
import UIKit
import UniformTypeIdentifiers

enum Theme {
    static let accent = Color("AccentColor")
    static let warm = LinearGradient(colors: [Color(red: 1.0, green: 0.54, blue: 0.40), Color(red: 0.91, green: 0.33, blue: 0.47)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let card = Color(.secondarySystemGroupedBackground)
    static let background = Color(.systemGroupedBackground)

    static func color(for id: String) -> Color {
        let palette: [Color] = [.orange, .pink, .purple, .teal, .indigo, .green, .red, .blue, .mint, .brown]
        let sum = id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }
}

// MARK: - Hata uyarısı

struct ErrorAlert: ViewModifier {
    @Binding var error: String?
    func body(content: Content) -> some View {
        content.alert("Bir sorun oldu", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }
}

extension View {
    func errorAlert(_ error: Binding<String?>) -> some View { modifier(ErrorAlert(error: error)) }

    func cardStyle() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Görseller

struct RemoteImage: View {
    let path: String?
    var contentMode: ContentMode = .fill

    var body: some View {
        AsyncImage(url: APIClient.shared.mediaURL(path), transaction: Transaction(animation: .easeIn(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: contentMode)
            case .failure:
                ZStack { Color.gray.opacity(0.15); Image(systemName: "photo").foregroundStyle(.secondary) }
            default:
                ZStack { Color.gray.opacity(0.12); ProgressView() }
            }
        }
    }
}

struct AvatarView: View {
    let user: UserLite?
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            if let avatar = user?.avatar {
                RemoteImage(path: avatar.thumbUrl ?? avatar.url)
            } else {
                Circle().fill(Theme.color(for: user?.id ?? "x").gradient)
                Text((user?.displayName ?? "?").initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct AvatarStack: View {
    let users: [UserLite]
    var size: CGFloat = 26
    var max = 5

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(users.prefix(max)) { u in
                AvatarView(user: u, size: size).overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
            }
            if users.count > max {
                Text("+\(users.count - max)").font(.caption2.bold()).padding(.leading, size * 0.4).foregroundStyle(.secondary)
            }
        }
    }
}

/// Izgarada kare küçük resim; videoysa süre rozeti gösterir.
struct MediaThumb: View {
    let media: MediaRef

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay(RemoteImage(path: media.thumbUrl ?? media.url))
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if media.isVideo {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill")
                        if let d = media.duration { Text(DateFmt.duration(d)) }
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(5)
                }
            }
    }
}

// MARK: - Video ve ses oynatma

struct VideoPlayerView: View {
    let media: MediaRef
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                if player == nil, let url = APIClient.shared.mediaURL(media.url) {
                    try? AVAudioSession.sharedInstance().setCategory(.playback)
                    player = AVPlayer(url: url)
                }
            }
            .onDisappear { player?.pause() }
    }
}

final class AudioPlayerModel: ObservableObject {
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var current: Double = 0
    private var player: AVPlayer?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    let total: Double

    init(total: Double) { self.total = total }

    func toggle(url: URL?) {
        if isPlaying { player?.pause(); isPlaying = false; return }
        if player == nil, let url = url {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(url: url)
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
                guard let self = self else { return }
                self.current = t.seconds
                self.progress = self.total > 0 ? min(1, t.seconds / self.total) : 0
            }
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak self] _ in
                self?.isPlaying = false
                self?.progress = 0
                self?.player?.seek(to: .zero)
            }
            player = p
        }
        player?.play()
        isPlaying = true
    }

    func stop() {
        player?.pause()
        isPlaying = false
    }

    deinit {
        if let o = observer { player?.removeTimeObserver(o) }
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
    }
}

struct AudioPlayerView: View {
    let media: MediaRef
    var tint: Color = .accentColor
    @StateObject private var model: AudioPlayerModel

    init(media: MediaRef, tint: Color = .accentColor) {
        self.media = media
        self.tint = tint
        _model = StateObject(wrappedValue: AudioPlayerModel(total: media.duration ?? 0))
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.toggle(url: APIClient.shared.mediaURL(media.url))
            } label: {
                Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(tint)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: model.progress).tint(tint)
                Text(model.isPlaying ? DateFmt.duration(model.current) : DateFmt.duration(media.duration ?? 0))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .onDisappear { model.stop() }
    }
}

// MARK: - Ses kaydı (en fazla N saniye)

final class AudioRecorderModel: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var isRecording = false
    @Published var elapsed: Double = 0
    @Published var recordedURL: URL?
    @Published var level: Float = 0
    let maxDuration: Double
    private var recorder: AVAudioRecorder?
    private var timer: Timer?

    init(maxDuration: Double) { self.maxDuration = maxDuration }

    func start() async -> String? {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { return "Mikrofon izni verilmedi. Ayarlar > Dost Bağı'ndan açabilirsin." }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            let settings: [String: Any] = [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 44100,
                                           AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.delegate = self
            r.isMeteringEnabled = true
            r.record(forDuration: maxDuration)
            recorder = r
            await MainActor.run {
                self.recordedURL = nil
                self.elapsed = 0
                self.isRecording = true
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self = self, let r = self.recorder else { return }
                    r.updateMeters()
                    self.level = max(0, (r.averagePower(forChannel: 0) + 50) / 50)
                    self.elapsed = r.currentTime
                }
            }
            return nil
        } catch {
            return "Kayıt başlatılamadı: \(error.localizedDescription)"
        }
    }

    func stop() {
        let t = recorder?.currentTime ?? elapsed
        recorder?.stop()
        if t > 0 { elapsed = t }
    }

    func reset() {
        recorder?.stop()
        recorder = nil
        recordedURL = nil
        elapsed = 0
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.timer = nil
            self.isRecording = false
            if self.elapsed <= 0 { self.elapsed = self.maxDuration }
            self.recordedURL = flag ? recorder.url : nil
        }
    }
}

// MARK: - Kamera (fotoğraf ya da en fazla N saniyelik video)

struct CameraPicker: UIViewControllerRepresentable {
    enum Mode { case photo, video(maxDuration: Double) }
    let mode: Mode
    var onPhoto: (UIImage) -> Void = { _ in }
    var onVideo: (URL) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        switch mode {
        case .photo:
            p.mediaTypes = [UTType.image.identifier]
        case .video(let max):
            p.mediaTypes = [UTType.movie.identifier]
            p.cameraCaptureMode = .video
            p.videoMaximumDuration = max
            p.videoQuality = .typeHigh
            p.cameraDevice = .front
        }
        return p
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
                try? FileManager.default.copyItem(at: url, to: dest)
                parent.onVideo(dest)
            } else if let img = info[.originalImage] as? UIImage {
                parent.onPhoto(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - Tepkiler ve yorumlar

struct ReactionBar: View {
    let targetType: String
    let targetId: String
    @State var reactions: [ReactionSum]
    @State var commentCount: Int
    @State private var showComments = false
    @State private var error: String?
    static let choices = ["❤️", "😂", "🥹", "🔥", "👏", "😮"]

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(reactions, id: \.emoji) { r in
                        Button { toggle(r.emoji) } label: {
                            Text("\(r.emoji) \(r.count)")
                                .font(.subheadline)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(r.mine ? Color.accentColor.opacity(0.18) : Color.gray.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Menu {
                        ForEach(Self.choices, id: \.self) { e in
                            Button(e) { toggle(e) }
                        }
                    } label: {
                        Image(systemName: "face.smiling")
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.gray.opacity(0.12), in: Capsule())
                    }
                }
            }
            Button { showComments = true } label: {
                Label("\(commentCount)", systemImage: "bubble.left")
                    .font(.subheadline)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.gray.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showComments) {
            CommentsSheet(targetType: targetType, targetId: targetId) { commentCount = $0 }
                .presentationDetents([.medium, .large])
        }
        .errorAlert($error)
    }

    private func toggle(_ emoji: String) {
        Task {
            do {
                let s: SocialSummary = try await APIClient.shared.post("/api/reactions", ["targetType": targetType, "targetId": targetId, "emoji": emoji])
                reactions = s.reactions
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct CommentsSheet: View {
    let targetType: String
    let targetId: String
    var onCount: (Int) -> Void = { _ in }
    @EnvironmentObject var app: AppState
    @State private var comments: [Comment] = []
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    if comments.isEmpty {
                        Text("İlk yorumu sen yaz.").foregroundStyle(.secondary)
                    }
                    ForEach(comments) { c in
                        HStack(alignment: .top, spacing: 10) {
                            AvatarView(user: c.user, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(c.user?.displayName ?? "").font(.subheadline.bold())
                                    Text(DateFmt.relative(c.createdAt)).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(c.text)
                            }
                        }
                        .swipeActions {
                            if c.user?.id == app.me?.id {
                                Button("Sil", role: .destructive) { delete(c) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                HStack {
                    TextField("Yorum yaz...", text: $text, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Button { send() } label: { Image(systemName: "paperplane.fill") }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding()
            }
            .navigationTitle("Yorumlar")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .errorAlert($error)
        }
    }

    private func load() async {
        do {
            comments = try await APIClient.shared.get("/api/comments", query: ["targetType": targetType, "targetId": targetId])
            onCount(comments.count)
        } catch { self.error = error.localizedDescription }
    }

    private func send() {
        let t = text
        text = ""
        Task {
            do {
                let c: Comment = try await APIClient.shared.post("/api/comments", ["targetType": targetType, "targetId": targetId, "text": t])
                comments.append(c)
                onCount(comments.count)
            } catch { self.error = error.localizedDescription; text = t }
        }
    }

    private func delete(_ c: Comment) {
        Task {
            do {
                try await APIClient.shared.delete("/api/comments/\(c.id)")
                comments.removeAll { $0.id == c.id }
                onCount(comments.count)
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Üye seçici

struct MemberPicker: View {
    let title: String
    let members: [Member]
    @Binding var selection: Set<String>

    var body: some View {
        Section(title) {
            ForEach(members) { m in
                Button {
                    if selection.contains(m.id) { selection.remove(m.id) } else { selection.insert(m.id) }
                } label: {
                    HStack {
                        AvatarView(user: m.asUser, size: 28)
                        Text(m.displayName).foregroundStyle(.primary)
                        Spacer()
                        if selection.contains(m.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                        else { Image(systemName: "circle").foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }
}

struct EmptyStateView: View {
    let emoji: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Text(emoji).font(.system(size: 54))
            Text(title).font(.title3.bold())
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}

struct SectionHeader: View {
    let title: String
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let s = systemImage { Image(systemName: s).foregroundStyle(Color.accentColor) }
            Text(title).font(.headline)
            Spacer()
        }
    }
}

/// Bir dizi ögeyi yükleyen ekranlar için ortak "yükleniyor / hata / içerik" kabuğu.
struct LoadingOverlay: View {
    let text: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(text).font(.subheadline)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
