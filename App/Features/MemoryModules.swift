import SwiftUI
import UIKit
import PhotosUI

// MARK: - Özel günler ve 60 sn videolar

struct SpecialDaysView: View {
    @EnvironmentObject var app: AppState
    @State private var data: SpecialDaysResponse?
    @State private var showNew = false
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                Section("Yaklaşanlar") {
                    if d.upcoming.isEmpty { Text("Yaklaşan özel gün yok.").foregroundStyle(.secondary) }
                    ForEach(d.upcoming) { s in NavigationLink { SpecialDayDetailView(dayId: s.id) } label: { SpecialDayRow(day: s) } }
                }
                if !d.past.isEmpty {
                    Section("Geçmiş kutlamalar") {
                        ForEach(d.past) { s in NavigationLink { SpecialDayDetailView(dayId: s.id) } label: { SpecialDayRow(day: s) } }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Özel günler")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { showNew = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showNew) { NavigationStack { SpecialDayEditor { Task { await load() } } } }
        .refreshable { await load() }
        .task { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do { data = try await APIClient.shared.get("/api/groups/\(app.groupId)/special-days") } catch { self.error = error.localizedDescription }
    }
}

struct SpecialDayRow: View {
    let day: SpecialDay
    var body: some View {
        HStack(spacing: 12) {
            Text(day.emoji ?? "🎉").font(.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(day.title).font(.subheadline.bold())
                Text("\(DateFmt.long(day.date)) · \(DateFmt.untilText(day.date))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if day.videoCount > 0 { Label("\(day.videoCount)", systemImage: "video.fill").font(.caption).foregroundStyle(.secondary) }
            if day.myVideo { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        }
    }
}

struct SpecialDayEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var emoji = "🎉"
    @State private var date = Date()
    @State private var kind = "celebration"
    @State private var honoreeId = ""
    @State private var error: String?

    var body: some View {
        Form {
            HStack {
                TextField("🎉", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                TextField("Başlık (ör. Mert'in mezuniyeti)", text: $title)
            }
            Picker("Tür", selection: $kind) {
                Text("Kutlama").tag("celebration")
                Text("Başarı").tag("achievement")
                Text("Yıldönümü").tag("anniversary")
                Text("Diğer").tag("other")
            }
            DatePicker("Tarih", selection: $date, displayedComponents: .date)
            Picker("Kimin günü?", selection: $honoreeId) {
                Text("Herkesin").tag("")
                ForEach(app.members) { m in Text(m.displayName).tag(m.id) }
            }
            Section {
                EmptyView()
            } footer: {
                Text("Kutlanan kişi, gün gelene kadar videoları göremez. Sürpriz bozulmaz! Doğum günleri kendiliğinden eklenir.")
            }
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Özel gün ekle")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle") {
                    Task {
                        do {
                            var body: [String: Any] = ["title": title, "emoji": emoji, "date": DateFmt.dayString(date), "kind": kind]
                            if !honoreeId.isEmpty { body["honoreeId"] = honoreeId }
                            let _: SpecialDay = try await APIClient.shared.post("/api/groups/\(app.groupId)/special-days", body)
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(title.isEmpty)
            }
        }
        .errorAlert($error)
    }
}

struct SpecialDayDetailView: View {
    let dayId: String
    @EnvironmentObject var app: AppState
    @State private var day: SpecialDay?
    @State private var showCamera = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var message = ""
    @State private var uploading: String?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let d = day {
                VStack(spacing: 16) {
                    VStack(spacing: 6) {
                        Text(d.emoji ?? "🎉").font(.system(size: 60))
                        Text(d.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text("\(DateFmt.long(d.date)) · \(DateFmt.untilText(d.date))").foregroundStyle(.secondary)
                        if let h = d.honoree { HStack { AvatarView(user: h, size: 28); Text(h.displayName).bold() } }
                    }
                    .padding(.top)

                    if d.honoree?.id != app.me?.id {
                        recordCard(d)
                    }

                    if !d.revealed {
                        VStack(spacing: 8) {
                            Image(systemName: "gift.fill").font(.system(size: 44)).foregroundStyle(Color.accentColor)
                            Text("\(d.videoCount) arkadaşın sana video hazırladı").font(.headline)
                            Text("Videolar \(DateFmt.long(d.date)) günü açılacak. Sabırlı ol! 🤫").foregroundStyle(.secondary)
                            AvatarStack(users: d.contributors, size: 30)
                        }
                        .cardStyle()
                    }

                    ForEach(d.videos ?? []) { v in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { AvatarView(user: v.user, size: 28); Text(v.user.displayName).bold(); Spacer() }
                            if let m = v.media {
                                VideoPlayerView(media: m)
                                    .aspectRatio(m.aspectRatio ?? 9.0 / 16.0, contentMode: .fit)
                                    .frame(maxHeight: 520)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            if let msg = v.message, !msg.isEmpty { Text(msg) }
                            ReactionBar(targetType: "video", targetId: v.id, reactions: v.reactions, commentCount: v.commentCount)
                        }
                        .cardStyle()
                    }
                }
                .padding()
            } else {
                ProgressView().padding(40)
            }
        }
        .background(Theme.background)
        .navigationTitle("Özel gün")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(mode: .video(maxDuration: 60), onVideo: { url in upload(url) }).ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in
            guard let item = item else { return }
            Task {
                uploading = "Video hazırlanıyor"
                if let movie = try? await item.loadTransferable(type: MovieFile.self) { upload(movie.url) } else { uploading = nil }
                pickerItem = nil
            }
        }
        .overlay { if let u = uploading { LoadingOverlay(text: u) } }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private func recordCard(_ d: SpecialDay) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(d.myVideo ? "Videonu gönderdin ✅" : "60 saniyelik videonu çek 🎥").font(.headline)
            Text(d.myVideo ? "İstersen yeniden çekip değiştirebilirsin." : "Bir anı, bir dilek, bir itiraf... Kutlanan kişi videoları o gün görecek.")
                .font(.subheadline).foregroundStyle(.secondary)
            TextField("Kısa bir not (isteğe bağlı)", text: $message)
                .textFieldStyle(.roundedBorder)
            HStack {
                if CameraPicker.isAvailable {
                    Button { showCamera = true } label: { Label("Kaydet", systemImage: "video.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
                PhotosPicker(selection: $pickerItem, matching: .videos) {
                    Label("Galeriden", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .cardStyle()
    }

    private func load() async {
        do { day = try await APIClient.shared.get("/api/special-days/\(dayId)") } catch { self.error = error.localizedDescription }
    }

    private func upload(_ url: URL) {
        uploading = "Video yükleniyor"
        Task {
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let m = try await MediaService.uploadVideo(url, groupId: app.groupId, maxDuration: 60)
                day = try await APIClient.shared.post("/api/special-days/\(dayId)/videos", ["mediaId": m.id, "message": message])
                message = ""
            } catch { self.error = error.localizedDescription }
            uploading = nil
        }
    }
}

// MARK: - Haftalık ses günlüğü (90 sn)

struct VoiceDiaryView: View {
    var week: String? = nil
    @EnvironmentObject var app: AppState
    @StateObject private var recorder = AudioRecorderModel(maxDuration: 90)
    @State private var data: VoiceWeek?
    @State private var weeks: [VoiceWeekSummary] = []
    @State private var selectedWeek: String?
    @State private var mood = "😊"
    @State private var uploading = false
    @State private var error: String?
    private let moods = ["😊", "😌", "🤩", "😴", "😤", "😢", "🥳", "🤯"]

    var body: some View {
        List {
            if let d = data {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(DateFmt.short(d.range.start)) – \(DateFmt.short(d.range.end))").font(.headline)
                        Text("\(d.submitted.count) kişi kaydetti").font(.subheadline).foregroundStyle(.secondary)
                        if !d.waiting.isEmpty && d.current {
                            Text("Bekleniyor: \(d.waiting.map(\.displayName).joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if d.current { Section("Senin kaydın") { recorderView(d) } }
                Section(d.revealed ? "Kayıtlar" : "Kayıtlar kilitli 🔒") {
                    if !d.revealed {
                        Text("Kendi kaydını atınca herkesinkini dinleyebilirsin. Hafta bitince de herkese açılır.").font(.subheadline).foregroundStyle(.secondary)
                    } else if d.entries.isEmpty {
                        Text("Bu hafta kayıt yok.").foregroundStyle(.secondary)
                    }
                    ForEach(d.entries) { e in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                AvatarView(user: e.user, size: 30)
                                Text(e.user.displayName).bold()
                                Text(e.mood ?? "")
                                Spacer()
                                Text(DateFmt.relative(e.createdAt)).font(.caption).foregroundStyle(.secondary)
                            }
                            if let m = e.media { AudioPlayerView(media: m, tint: Theme.color(for: e.user.id)) }
                            ReactionBar(targetType: "voice", targetId: e.id, reactions: e.reactions, commentCount: e.commentCount)
                        }
                        .padding(.vertical, 4)
                    }
                }
                if !weeks.isEmpty {
                    Section("Geçmiş haftalar") {
                        ForEach(weeks) { w in
                            Button {
                                selectedWeek = w.week
                            } label: {
                                HStack {
                                    Text("\(DateFmt.short(w.range.start)) – \(DateFmt.short(w.range.end))")
                                    Spacer()
                                    Text("\(w.count) kayıt").foregroundStyle(.secondary)
                                    if w.week == d.week { Image(systemName: "checkmark") }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Ses günlüğü 🎙️")
        .task(id: selectedWeek) { await load() }
        .onAppear { if selectedWeek == nil { selectedWeek = week } }
        .refreshable { await load() }
        .errorAlert($error)
    }

    @ViewBuilder private func recorderView(_ d: VoiceWeek) -> some View {
        VStack(spacing: 12) {
            if d.submitted.contains(where: { $0.id == app.me?.id }) && recorder.recordedURL == nil && !recorder.isRecording {
                Label("Bu haftanın kaydını attın. İstersen yeniden kaydedebilirsin.", systemImage: "checkmark.seal.fill")
                    .font(.subheadline).foregroundStyle(.green)
            }
            ZStack {
                Circle().stroke(Color.gray.opacity(0.2), lineWidth: 8)
                Circle().trim(from: 0, to: recorder.elapsed / recorder.maxDuration)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack {
                    Text(DateFmt.duration(recorder.elapsed)).font(.title.monospacedDigit().bold())
                    Text("/ 1:30").font(.caption).foregroundStyle(.secondary)
                }
                Circle().fill(Color.accentColor.opacity(0.15)).scaleEffect(recorder.isRecording ? 0.6 + CGFloat(recorder.level) * 0.4 : 0.0)
                    .animation(.easeOut(duration: 0.1), value: recorder.level)
            }
            .frame(width: 150, height: 150)
            .frame(maxWidth: .infinity)

            if recorder.isRecording {
                Button { recorder.stop() } label: { Label("Bitir", systemImage: "stop.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(.red)
            } else if recorder.recordedURL != nil {
                HStack {
                    ForEach(moods, id: \.self) { m in
                        Text(m).font(.title2).padding(4)
                            .background(mood == m ? Color.accentColor.opacity(0.2) : .clear, in: Circle())
                            .onTapGesture { mood = m }
                    }
                }
                HStack {
                    Button("Sil") { recorder.reset() }.buttonStyle(.bordered)
                    Button { send() } label: {
                        HStack { if uploading { ProgressView() }; Text("Gönder") }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(uploading)
                }
            } else {
                Button {
                    Task { if let e = await recorder.start() { error = e } }
                } label: { Label("Kayda başla", systemImage: "mic.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 6)
    }

    private func load() async {
        do {
            var query: [String: String] = [:]
            if let w = selectedWeek { query["week"] = w }
            data = try await APIClient.shared.get("/api/groups/\(app.groupId)/voice", query: query)
            weeks = (try? await APIClient.shared.get("/api/groups/\(app.groupId)/voice/weeks")) ?? []
        } catch { self.error = error.localizedDescription }
    }

    private func send() {
        guard let url = recorder.recordedURL else { return }
        uploading = true
        Task {
            defer { uploading = false }
            do {
                let m = try await MediaService.uploadAudio(url, groupId: app.groupId, duration: min(90, recorder.elapsed))
                let _: WeekResult = try await APIClient.shared.post("/api/groups/\(app.groupId)/voice", ["mediaId": m.id, "mood": mood])
                recorder.reset()
                selectedWeek = nil
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Haftanın sorusu

struct WeeklyQuestionView: View {
    var week: String? = nil
    @EnvironmentObject var app: AppState
    @State private var data: WeeklyQuestion?
    @State private var history: [WeeklyQuestion] = []
    @State private var answer = ""
    @State private var editing = false
    @State private var error: String?

    var body: some View {
        List {
            if let q = data {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(DateFmt.short(q.range.start)) – \(DateFmt.short(q.range.end))").font(.caption).foregroundStyle(.secondary)
                        Text(q.question).font(.title3.bold())
                        Text("\(q.answeredCount)/\(q.memberCount) kişi cevapladı").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                if q.week == currentWeekKey(q) {
                    Section("Senin cevabın") {
                        if let mine = q.myAnswer, !editing {
                            Text(mine)
                            Button("Düzenle") { answer = mine; editing = true }
                        } else {
                            TextField("Cevabın...", text: $answer, axis: .vertical).lineLimit(3...8)
                            Button("Gönder") { send() }.disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                Section(q.revealed ? "Cevaplar" : "Cevaplar gizli 🔒") {
                    if !q.revealed { Text("Cevabını yazınca herkesin cevabını görebilirsin.").foregroundStyle(.secondary) }
                    ForEach(q.answers, id: \.user.id) { a in
                        HStack(alignment: .top) {
                            AvatarView(user: a.user, size: 30)
                            VStack(alignment: .leading) {
                                Text(a.user.displayName).font(.subheadline.bold())
                                Text(a.answer)
                            }
                        }
                    }
                }
                if week == nil && !history.isEmpty {
                    Section("Önceki sorular") {
                        ForEach(history) { h in
                            NavigationLink { WeeklyQuestionView(week: h.week) } label: {
                                VStack(alignment: .leading) {
                                    Text(h.question).font(.subheadline)
                                    Text("\(DateFmt.short(h.range.start)) · \(h.answeredCount) cevap").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Haftanın sorusu 💬")
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    /// Sunucu "geçmiş hafta" bilgisini vermiyor; geçmişte değilse ve tarih aralığı bugünü kapsıyorsa bu hafta.
    private func currentWeekKey(_ q: WeeklyQuestion) -> String {
        let today = DateFmt.dayString(Date())
        return (q.range.start <= today && today <= q.range.end) ? q.week : ""
    }

    private func load() async {
        do {
            var query: [String: String] = [:]
            if let w = week { query["week"] = w }
            data = try await APIClient.shared.get("/api/groups/\(app.groupId)/weekly-question", query: query)
            if week == nil { history = (try? await APIClient.shared.get("/api/groups/\(app.groupId)/weekly-question/history")) ?? [] }
        } catch { self.error = error.localizedDescription }
    }

    private func send() {
        Task {
            do {
                data = try await APIClient.shared.put("/api/groups/\(app.groupId)/weekly-question", ["answer": answer])
                editing = false
                answer = ""
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - İç şakalar ve sözlük

struct JokesView: View {
    @EnvironmentObject var app: AppState
    @State private var jokes: [Joke] = []
    @State private var showNew = false
    @State private var search = ""
    @State private var error: String?

    var body: some View {
        List {
            if jokes.isEmpty {
                EmptyStateView(emoji: "😂", title: "Şaka arşivi boş", message: "Grubun iç esprilerini, unutulmaz laflarını ve hikâyelerini buraya yaz ki hiç unutulmasın.")
            }
            ForEach(filtered) { j in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(j.emoji ?? "😂") \(j.title)").font(.headline)
                    if let q = j.quote, !q.isEmpty {
                        Text("“\(q)”").font(.title3).italic()
                        if let s = j.saidBy { Text("— \(s.displayName)").font(.caption).foregroundStyle(.secondary) }
                    }
                    if let s = j.story, !s.isEmpty { Text(s).font(.subheadline).foregroundStyle(.secondary) }
                    ReactionBar(targetType: "joke", targetId: j.id, reactions: j.reactions, commentCount: j.commentCount)
                }
                .padding(.vertical, 6)
                .swipeActions {
                    if j.createdBy?.id == app.me?.id {
                        Button("Sil", role: .destructive) { delete(j) }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Şaka ara")
        .navigationTitle("Şaka arşivi 😂")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { showNew = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showNew) { NavigationStack { JokeEditor { Task { await load() } } } }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private var filtered: [Joke] {
        guard !search.isEmpty else { return jokes }
        return jokes.filter { ($0.title + ($0.quote ?? "") + ($0.story ?? "")).localizedCaseInsensitiveContains(search) }
    }

    private func load() async {
        do { jokes = try await APIClient.shared.get("/api/groups/\(app.groupId)/jokes") } catch { self.error = error.localizedDescription }
    }

    private func delete(_ j: Joke) {
        Task { do { try await APIClient.shared.delete("/api/jokes/\(j.id)"); await load() } catch { self.error = error.localizedDescription } }
    }
}

struct JokeEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var emoji = "😂"
    @State private var quote = ""
    @State private var story = ""
    @State private var saidBy = ""
    @State private var error: String?

    var body: some View {
        Form {
            HStack {
                TextField("😂", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                TextField("Kısa ad (ör. Patates olayı)", text: $title)
            }
            Section("Unutulmaz söz") {
                TextField("Ne dedi?", text: $quote, axis: .vertical)
                Picker("Kim dedi?", selection: $saidBy) {
                    Text("—").tag("")
                    ForEach(app.members) { m in Text(m.displayName).tag(m.id) }
                }
            }
            Section("Hikâyesi") {
                TextField("Nasıl oldu, neden komik?", text: $story, axis: .vertical).lineLimit(3...10)
            }
        }
        .navigationTitle("Yeni şaka")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle") {
                    Task {
                        do {
                            var body: [String: Any] = ["title": title, "emoji": emoji, "quote": quote, "story": story]
                            if !saidBy.isEmpty { body["saidById"] = saidBy }
                            let _: Joke = try await APIClient.shared.post("/api/groups/\(app.groupId)/jokes", body)
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(title.isEmpty)
            }
        }
        .errorAlert($error)
    }
}
