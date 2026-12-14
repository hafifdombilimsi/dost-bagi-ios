import SwiftUI
import UIKit
import PhotosUI

struct CapsulesView: View {
    @EnvironmentObject var app: AppState
    @State private var capsules: [MemoryCapsule] = []
    @State private var loaded = false
    @State private var showNew = false
    @State private var error: String?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            if loaded && capsules.isEmpty {
                EmptyStateView(emoji: "📸", title: "İlk anı kapsülünü oluştur",
                               message: "Yaz tatili, kayak tatili, bir doğum günü... Herkes fotoğraf, video ve not ekleyebilir.")
                Button("Kapsül oluştur") { showNew = true }.buttonStyle(.borderedProminent)
            }
            let timeCapsules = capsules.filter { $0.isTimeCapsule }
            let normal = capsules.filter { !$0.isTimeCapsule }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(normal) { c in
                    NavigationLink { CapsuleDetailView(capsuleId: c.id) } label: { CapsuleCard(capsule: c) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            if !timeCapsules.isEmpty {
                VStack(alignment: .leading) {
                    SectionHeader(title: "Zaman kapsülleri", systemImage: "lock")
                    ForEach(timeCapsules) { c in
                        NavigationLink { CapsuleDetailView(capsuleId: c.id) } label: { TimeCapsuleRow(capsule: c) }
                            .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        }
        .background(Theme.background)
        .navigationTitle("Anılar")
        .toolbar {
            GroupSwitcher(app: app)
            ToolbarItem(placement: .primaryAction) {
                Button { showNew = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }
            }
        }
        .sheet(isPresented: $showNew) {
            NavigationStack { CapsuleEditorView(capsule: nil) { _ in Task { await load() } } }
        }
        .refreshable { await load() }
        .task(id: app.refreshTick) { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do {
            capsules = try await APIClient.shared.get("/api/groups/\(app.groupId)/capsules")
            loaded = true
        } catch { self.error = error.localizedDescription }
    }
}

struct CapsuleCard: View {
    let capsule: MemoryCapsule

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let cover = capsule.cover {
                        RemoteImage(path: cover.thumbUrl ?? cover.url)
                    } else {
                        ZStack {
                            Theme.warm.opacity(0.85)
                            Text(capsule.emoji ?? "📸").font(.system(size: 50))
                        }
                    }
                }
                .clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text("\(capsule.emoji ?? "📸") \(capsule.title)").font(.subheadline.bold()).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(10)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var subtitle: String {
        var parts: [String] = []
        if let s = capsule.startDate { parts.append(DateFmt.format(s, "MMM y")) }
        parts.append("\(capsule.itemCount) anı")
        return parts.joined(separator: " · ")
    }
}

struct TimeCapsuleRow: View {
    let capsule: MemoryCapsule

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(capsule.locked ? Color.indigo.gradient : Color.green.gradient).frame(width: 52, height: 52)
                Image(systemName: capsule.locked ? "lock.fill" : "lock.open.fill").foregroundStyle(.white).font(.title3)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(capsule.emoji ?? "📦") \(capsule.title)").font(.subheadline.bold())
                if capsule.locked {
                    Text("\(DateFmt.long(capsule.unlockAt)) tarihinde açılacak · \(capsule.itemCount) anı mühürlü").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Açıldı! \(capsule.itemCount) anı").font(.caption).foregroundStyle(.green)
                }
            }
            Spacer()
        }
        .cardStyle()
    }
}

struct CapsuleEditorView: View {
    let capsule: MemoryCapsule?
    var onSave: (MemoryCapsule) -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var emoji = "📸"
    @State private var description = ""
    @State private var location = ""
    @State private var hasDates = true
    @State private var start = Date()
    @State private var end = Date()
    @State private var isTimeCapsule = false
    @State private var unlockAt = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("📸", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                    TextField("Başlık (ör. Kayak Tatili 2026)", text: $title)
                }
                TextField("Açıklama", text: $description, axis: .vertical).lineLimit(2...5)
                TextField("Yer (ör. Uludağ)", text: $location)
            }
            Section {
                Toggle("Tarih aralığı", isOn: $hasDates)
                if hasDates {
                    DatePicker("Başlangıç", selection: $start, displayedComponents: .date)
                    DatePicker("Bitiş", selection: $end, in: start..., displayedComponents: .date)
                }
            }
            if capsule == nil {
                Section {
                    Toggle("Zaman kapsülü 🔒", isOn: $isTimeCapsule)
                    if isTimeCapsule {
                        DatePicker("Açılış tarihi", selection: $unlockAt, in: Date().addingTimeInterval(86400)..., displayedComponents: .date)
                    }
                } footer: {
                    Text("Zaman kapsülüne eklenenler açılış gününe kadar kimseye görünmez. Ör. \"5 yıl sonra bize\".")
                }
            }
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle(capsule == nil ? "Yeni kapsül" : "Kapsülü düzenle")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
        }
        .onAppear {
            if let c = capsule {
                title = c.title; emoji = c.emoji ?? "📸"; description = c.description ?? ""; location = c.location ?? ""
                hasDates = c.startDate != nil
                start = DateFmt.parse(c.startDate) ?? Date()
                end = DateFmt.parse(c.endDate) ?? start
            }
        }
        .errorAlert($error)
    }

    private func save() {
        busy = true
        var body: [String: Any] = ["title": title, "emoji": emoji, "description": description, "location": location,
                                   "startDate": hasDates ? DateFmt.dayString(start) as Any : NSNull() as Any,
                                   "endDate": hasDates ? DateFmt.dayString(max(start, end)) as Any : NSNull() as Any]
        if capsule == nil && isTimeCapsule { body["unlockAt"] = DateFmt.isoString(Calendar.current.startOfDay(for: unlockAt)) }
        Task {
            defer { busy = false }
            do {
                let saved: MemoryCapsule
                if let c = capsule {
                    saved = try await APIClient.shared.patch("/api/capsules/\(c.id)", body)
                } else {
                    saved = try await APIClient.shared.post("/api/groups/\(app.groupId)/capsules", body)
                }
                onSave(saved)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct CapsuleDetailView: View {
    let capsuleId: String
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var capsule: MemoryCapsule?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var showNote = false
    @State private var showEdit = false
    @State private var uploading: String?
    @State private var viewerIndex: Int?
    @State private var error: String?
    @State private var confirmDelete = false

    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        ScrollView {
            if let c = capsule {
                header(c)
                if c.locked {
                    lockedView(c)
                } else {
                    let media = (c.items ?? []).filter { $0.media != nil && $0.type != "audio" }
                    let notes = (c.items ?? []).filter { $0.type == "note" }
                    if media.isEmpty && notes.isEmpty {
                        EmptyStateView(emoji: "✨", title: "Henüz anı yok", message: "Sağ üstteki + ile fotoğraf, video ya da not ekle.")
                    }
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(Array(media.enumerated()), id: \.element.id) { idx, item in
                            Button { viewerIndex = idx } label: { MediaThumb(media: item.media!) }
                                .buttonStyle(.plain)
                        }
                    }
                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "Notlar", systemImage: "note.text")
                            ForEach(notes) { n in NoteCard(item: n, canDelete: n.author?.id == app.me?.id) { delete(n) } }
                        }
                        .padding()
                    }
                }
            } else {
                ProgressView().padding(50)
            }
        }
        .background(Theme.background)
        .navigationTitle(capsule?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .any(of: [.images, .videos])) {
                        Label("Galeriden ekle", systemImage: "photo.on.rectangle")
                    }
                    if CameraPicker.isAvailable {
                        Button { showCamera = true } label: { Label("Fotoğraf çek", systemImage: "camera") }
                    }
                    Button { showNote = true } label: { Label("Not yaz", systemImage: "square.and.pencil") }
                    if capsule?.createdBy?.id == app.me?.id {
                        Divider()
                        Button { showEdit = true } label: { Label("Düzenle", systemImage: "pencil") }
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Kapsülü sil", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
            }
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            upload(items)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(mode: .photo, onPhoto: { img in uploadPhoto(img) }).ignoresSafeArea()
        }
        .sheet(isPresented: $showNote) {
            NoteEditor(capsuleId: capsuleId) { Task { await load() } }
        }
        .sheet(isPresented: $showEdit) {
            if let c = capsule {
                NavigationStack { CapsuleEditorView(capsule: c) { _ in Task { await load() } } }
            }
        }
        .fullScreenCover(item: Binding(get: { viewerIndex.map { IndexBox(index: $0) } }, set: { viewerIndex = $0?.index })) { box in
            let media = (capsule?.items ?? []).filter { $0.media != nil && $0.type != "audio" }
            MediaViewer(items: media, startIndex: box.index, myId: app.me?.id, capsuleOwnerId: capsule?.createdBy?.id) {
                Task { await load() }
            }
        }
        .confirmationDialog("Kapsül ve içindeki tüm anılar silinsin mi?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Sil", role: .destructive) { deleteCapsule() }
        }
        .overlay { if let u = uploading { LoadingOverlay(text: u) } }
        .refreshable { await load() }
        .task { await load() }
        .errorAlert($error)
    }

    private func header(_ c: MemoryCapsule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(c.emoji ?? "📸").font(.system(size: 44))
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.title2.bold())
                    if let s = c.startDate {
                        Text(c.endDate != nil && c.endDate != s ? "\(DateFmt.long(s)) – \(DateFmt.long(c.endDate))" : DateFmt.long(s))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let l = c.location, !l.isEmpty { Label(l, systemImage: "mappin").font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            if let d = c.description, !d.isEmpty { Text(d).font(.body) }
            HStack(spacing: 14) {
                Label("\(c.photoCount)", systemImage: "photo")
                Label("\(c.videoCount)", systemImage: "video")
                Label("\(c.noteCount)", systemImage: "note.text")
                Spacer()
                AvatarStack(users: c.contributors ?? [], size: 24)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
    }

    private func lockedView(_ c: MemoryCapsule) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill").font(.system(size: 50)).foregroundStyle(.indigo)
            Text("Bu bir zaman kapsülü").font(.title3.bold())
            Text("\(DateFmt.long(c.unlockAt)) tarihinde açılacak.\nŞu ana kadar \(c.contributorCount) kişi \(c.itemCount) anı mühürledi. Senin eklediğin: \(c.myItemCount).")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Text("Eklediklerin de açılana kadar görünmez. Geleceğe bir not bırak!").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(30)
    }

    private func load() async {
        do { capsule = try await APIClient.shared.get("/api/capsules/\(capsuleId)") } catch { self.error = error.localizedDescription }
    }

    private func upload(_ items: [PhotosPickerItem]) {
        Task {
            do {
                try await MediaService.addPickerItems(items, capsuleId: capsuleId, groupId: app.groupId) { done, total in
                    uploading = done < total ? "Yükleniyor \(done + 1)/\(total)" : nil
                }
            } catch { self.error = error.localizedDescription }
            uploading = nil
            pickerItems = []
            await load()
        }
    }

    private func uploadPhoto(_ img: UIImage) {
        uploading = "Fotoğraf yükleniyor"
        Task {
            do {
                let m = try await MediaService.uploadPhoto(img, groupId: app.groupId)
                let _: CapsuleItem = try await APIClient.shared.post("/api/capsules/\(capsuleId)/items", ["type": "photo", "mediaId": m.id])
            } catch { self.error = error.localizedDescription }
            uploading = nil
            await load()
        }
    }

    private func delete(_ item: CapsuleItem) {
        Task {
            do { try await APIClient.shared.delete("/api/items/\(item.id)"); await load() } catch { self.error = error.localizedDescription }
        }
    }

    private func deleteCapsule() {
        Task {
            do { try await APIClient.shared.delete("/api/capsules/\(capsuleId)"); app.bump(); dismiss() } catch { self.error = error.localizedDescription }
        }
    }
}

struct IndexBox: Identifiable {
    let index: Int
    var id: Int { index }
}

struct NoteCard: View {
    let item: CapsuleItem
    var canDelete = false
    var onDelete: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.text ?? "").font(.body)
            HStack {
                AvatarView(user: item.author, size: 22)
                Text(item.author?.displayName ?? "").font(.caption.bold())
                Text(DateFmt.relative(item.createdAt)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if canDelete {
                    Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }.font(.caption)
                }
            }
            ReactionBar(targetType: "item", targetId: item.id, reactions: item.reactions, commentCount: item.commentCount)
        }
        .cardStyle()
    }
}

struct NoteEditor: View {
    let capsuleId: String
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Bu anıyla ilgili ne hatırlamak istersin?", text: $text, axis: .vertical).lineLimit(5...15)
            }
            .navigationTitle("Not")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ekle") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                let _: CapsuleItem = try await APIClient.shared.post("/api/capsules/\(capsuleId)/items", ["type": "note", "text": text])
                                onSave()
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                }
            }
            .errorAlert($error)
        }
    }
}

/// Tam ekran fotoğraf/video gezgini; altta tepkiler ve yorumlar.
struct MediaViewer: View {
    let items: [CapsuleItem]
    let startIndex: Int
    let myId: String?
    let capsuleOwnerId: String?
    var onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var error: String?

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    VStack {
                        Spacer(minLength: 0)
                        if let m = item.media {
                            if m.isVideo {
                                VideoPlayerView(media: m).aspectRatio(m.aspectRatio ?? 9.0 / 16.0, contentMode: .fit)
                            } else {
                                RemoteImage(path: m.url, contentMode: .fit)
                            }
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .leading, spacing: 8) {
                            if let t = item.text, !t.isEmpty { Text(t).foregroundStyle(.white) }
                            HStack {
                                AvatarView(user: item.author, size: 24)
                                Text(item.author?.displayName ?? "").font(.caption.bold()).foregroundStyle(.white)
                                Text(DateFmt.long(item.takenAt ?? item.createdAt)).font(.caption).foregroundStyle(.white.opacity(0.7))
                                Spacer()
                                if item.author?.id == myId || capsuleOwnerId == myId {
                                    Button(role: .destructive) { delete(item) } label: { Image(systemName: "trash").foregroundStyle(.white) }
                                }
                                if let m = item.media, !m.isVideo, let url = APIClient.shared.mediaURL(m.url) {
                                    ShareLink(item: url) { Image(systemName: "square.and.arrow.up").foregroundStyle(.white) }
                                }
                            }
                            ReactionBar(targetType: "item", targetId: item.id, reactions: item.reactions, commentCount: item.commentCount)
                                .environment(\.colorScheme, .dark)
                        }
                        .padding()
                        .background(.black.opacity(0.5))
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack {
                Text("\(index + 1) / \(items.count)").font(.caption.bold()).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title).symbolRenderingMode(.hierarchical).foregroundStyle(.white)
                }
            }
            .padding()
        }
        .onAppear { index = startIndex }
        .errorAlert($error)
    }

    private func delete(_ item: CapsuleItem) {
        Task {
            do {
                try await APIClient.shared.delete("/api/items/\(item.id)")
                onChange()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
