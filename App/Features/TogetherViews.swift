import SwiftUI
import UIKit
import PhotosUI

struct TogetherView: View {
    @EnvironmentObject var app: AppState
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                tile("🎲", "Masa oyunları", "Skorlar, sıralama, rekabet") { GamesView() }
                tile("🏃", "Spor", "Alışkanlıklar ve meydan okumalar") { SportsView() }
                tile("📅", "Planlar", "Yemek, oyun akşamı, oylamalar") { PlansView() }
                tile("✅", "Aylık görevler", "Herkese bir görev") { TasksView() }
                tile("🎙️", "Ses günlüğü", "Haftada 90 saniye") { VoiceDiaryView() }
                tile("💬", "Haftanın sorusu", "Cevapla, cevapları gör") { WeeklyQuestionView() }
                tile("🎉", "Özel günler", "60 saniyelik videolar") { SpecialDaysView() }
                tile("😂", "Şaka arşivi", "İç espriler sözlüğü") { JokesView() }
                tile("💸", "Ortak harcamalar", "Kim kime ne borçlu") { ExpensesView() }
                tile("🎁", "Yılın özeti", "Grubun yılı tek ekranda") { WrappedView() }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Birlikte")
        .toolbar { GroupSwitcher(app: app) }
    }

    private func tile<D: View>(_ emoji: String, _ title: String, _ subtitle: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink { destination() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(emoji).font(.system(size: 34))
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Masa oyunları

struct GamesView: View {
    @EnvironmentObject var app: AppState
    @State private var data: GamesResponse?
    @State private var showNewGame = false
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                if d.games.isEmpty {
                    EmptyStateView(emoji: "🎲", title: "Henüz oyun yok", message: "Oynadığınız masa oyunlarını ekleyin, her oyunun skorunu girin. Kim gerçekten en iyi, görelim.")
                }
                if !d.leaderboard.isEmpty {
                    Section("Genel sıralama") { LeaderboardRows(rows: d.leaderboard) }
                }
                Section("Oyunlar") {
                    ForEach(d.games) { g in
                        NavigationLink { GameDetailView(gameId: g.id) } label: {
                            HStack {
                                Text(g.emoji ?? "🎲").font(.title2)
                                VStack(alignment: .leading) {
                                    Text(g.name).font(.headline)
                                    Text(gameSubtitle(g)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !d.recent.isEmpty {
                    Section("Son oyunlar") {
                        ForEach(d.recent) { s in SessionRow(session: s, showGame: true) }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Masa oyunları")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { showNewGame = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showNewGame) { NavigationStack { GameEditor { Task { await load() } } } }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private func gameSubtitle(_ g: Game) -> String {
        var s = "\(g.sessionCount) oyun"
        if let last = g.lastPlayedAt { s += " · son: " + DateFmt.short(last) }
        return s
    }

    private func load() async {
        do { data = try await APIClient.shared.get("/api/groups/\(app.groupId)/games") } catch { self.error = error.localizedDescription }
    }
}

struct LeaderboardRows: View {
    let rows: [LeaderRow]
    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
            HStack(spacing: 10) {
                Text(i == 0 ? "🥇" : i == 1 ? "🥈" : i == 2 ? "🥉" : "\(i + 1).").frame(width: 30)
                AvatarView(user: r.user, size: 30)
                VStack(alignment: .leading) {
                    Text(r.user.displayName).font(.subheadline.bold())
                    Text("\(r.wins) galibiyet · \(r.plays) oyun · %\(r.winRate)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Text("\(r.elo)").font(.headline.monospacedDigit())
                    Text("puan").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct SessionRow: View {
    let session: GameSession
    var showGame = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if showGame, let g = session.game { Text("\(g.emoji ?? "🎲") \(g.name)").font(.subheadline.bold()) }
                Spacer()
                Text(DateFmt.long(session.playedAt)).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(session.results) { r in
                HStack {
                    Text(r.rank == 1 ? "🏆" : "\(r.rank).").frame(width: 28, alignment: .leading)
                    Text(r.user.displayName).fontWeight(r.rank == 1 ? .bold : .regular)
                    Spacer()
                    if let s = r.score { Text(NumFmt.short(s)).monospacedDigit() }
                }
                .font(.subheadline)
            }
            if let n = session.notes, !n.isEmpty { Text(n).font(.caption).foregroundStyle(.secondary) }
            ReactionBar(targetType: "session", targetId: session.id, reactions: session.reactions, commentCount: session.commentCount)
        }
        .padding(.vertical, 4)
    }
}

struct GameEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "🎲"
    @State private var scoring = "high"
    @State private var error: String?

    var body: some View {
        Form {
            HStack {
                TextField("🎲", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                TextField("Oyun adı (ör. Catan)", text: $name)
            }
            Picker("Puanlama", selection: $scoring) {
                Text("Yüksek skor kazanır").tag("high")
                Text("Düşük skor kazanır").tag("low")
                Text("Sadece sıralama").tag("rank")
            }
        }
        .navigationTitle("Yeni oyun")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle") {
                    Task {
                        do {
                            let _: Game = try await APIClient.shared.post("/api/groups/\(app.groupId)/games", ["name": name, "emoji": emoji, "scoring": scoring])
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(name.isEmpty)
            }
        }
        .errorAlert($error)
    }
}

struct GameDetailView: View {
    let gameId: String
    @EnvironmentObject var app: AppState
    @State private var data: GameDetail?
    @State private var showNew = false
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                if let r = d.record {
                    Section { Label("Rekor: \(NumFmt.short(r.score)) · \(r.user.displayName)", systemImage: "star.fill").foregroundStyle(.orange) }
                }
                if !d.leaderboard.isEmpty { Section("Sıralama") { LeaderboardRows(rows: d.leaderboard) } }
                if !d.rivals.isEmpty {
                    Section("Rakiplerine karşı sen") {
                        ForEach(d.rivals) { r in
                            HStack {
                                AvatarView(user: r.user, size: 26)
                                Text(r.user.displayName)
                                Spacer()
                                Text("\(r.won)G · \(r.lost)M\(r.tied > 0 ? " · \(r.tied)B" : "")").font(.subheadline.monospacedDigit())
                                    .foregroundStyle(r.won >= r.lost ? Color.green : Color.red)
                            }
                        }
                    }
                }
                Section("Oyunlar (\(d.sessionCount))") {
                    if d.sessions.isEmpty { Text("Henüz skor girilmedi.").foregroundStyle(.secondary) }
                    ForEach(d.sessions) { s in
                        SessionRow(session: s)
                            .swipeActions {
                                if s.createdBy?.id == app.me?.id {
                                    Button("Sil", role: .destructive) { deleteSession(s) }
                                }
                            }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("\(data?.emoji ?? "") \(data?.name ?? "")")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showNew = true } label: { Label("Skor gir", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $showNew) {
            if let d = data { NavigationStack { SessionEditor(gameId: gameId, scoring: d.scoring) { Task { await load() } } } }
        }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do { data = try await APIClient.shared.get("/api/games/\(gameId)") } catch { self.error = error.localizedDescription }
    }

    private func deleteSession(_ s: GameSession) {
        Task { do { try await APIClient.shared.delete("/api/sessions/\(s.id)"); await load() } catch { self.error = error.localizedDescription } }
    }
}

struct SessionEditor: View {
    let gameId: String
    let scoring: String
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var players: Set<String> = []
    @State private var scores: [String: String] = [:]
    @State private var playedAt = Date()
    @State private var notes = ""
    @State private var error: String?

    var body: some View {
        Form {
            MemberPicker(title: "Kimler oynadı?", members: app.members, selection: $players)
            if !players.isEmpty {
                Section(scoring == "rank" ? "Sıralama (1 = birinci)" : "Skorlar") {
                    ForEach(app.members.filter { players.contains($0.id) }) { m in
                        HStack {
                            Text(m.displayName)
                            Spacer()
                            TextField(scoring == "rank" ? "Sıra" : "Skor", text: Binding(get: { scores[m.id] ?? "" }, set: { scores[m.id] = $0 }))
                                .keyboardType(.numbersAndPunctuation)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                    }
                }
            }
            Section {
                DatePicker("Ne zaman?", selection: $playedAt)
                TextField("Not (isteğe bağlı)", text: $notes)
            }
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Skor gir")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { save() }.disabled(players.count < 2) }
        }
        .errorAlert($error)
    }

    private func save() {
        var results: [[String: Any]] = []
        for id in players {
            let raw = (scores[id] ?? "").replacingOccurrences(of: ",", with: ".")
            guard let v = Double(raw) else { error = "Her oyuncu için bir \(scoring == "rank" ? "sıra" : "skor") gir."; return }
            let entry: [String: Any] = scoring == "rank" ? ["userId": id, "rank": Int(v)] : ["userId": id, "score": v]
            results.append(entry)
        }
        Task {
            do {
                let _: GameSession = try await APIClient.shared.post("/api/games/\(gameId)/sessions",
                    ["results": results, "playedAt": DateFmt.isoString(playedAt), "notes": notes])
                onSave(); dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Spor

struct SportsView: View {
    @EnvironmentObject var app: AppState
    @State private var data: ActivitiesResponse?
    @State private var challenges: [Challenge] = []
    @State private var showLog = false
    @State private var showChallenge = false
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                Section("Bu hafta") {
                    ForEach(d.summary) { s in
                        HStack {
                            AvatarView(user: s.user, size: 30)
                            VStack(alignment: .leading) {
                                Text(s.user.displayName).font(.subheadline.bold())
                                Text("\(s.week.sessions) antrenman · \(NumFmt.short(s.week.km)) km · \(Int(s.week.minutes)) dk").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if s.streak > 0 { Text("🔥 \(s.streak)").font(.subheadline.bold()) }
                        }
                    }
                }
                Section("Meydan okumalar") {
                    if challenges.isEmpty { Text("Bir hedef koyun: \"Bu ay toplam 200 km\" ya da \"Herkes 12 antrenman\".").foregroundStyle(.secondary) }
                    ForEach(challenges) { c in ChallengeCard(challenge: c) }
                }
                Section("Son aktiviteler") {
                    if d.activities.isEmpty { Text("Henüz aktivite yok.").foregroundStyle(.secondary) }
                    ForEach(d.activities) { a in
                        HStack {
                            Text(a.emoji ?? "💪").font(.title3)
                            VStack(alignment: .leading) {
                                Text("\(a.user.displayName) · \(a.typeName ?? a.type)").font(.subheadline)
                                Text(NumFmt.short(a.amount) + " " + a.unit + ((a.note ?? "").isEmpty ? "" : " · " + (a.note ?? ""))).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(DateFmt.short(a.date)).font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            if a.user.id == app.me?.id { Button("Sil", role: .destructive) { delete(a) } }
                        }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Spor 🏃")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showLog = true } label: { Label("Aktivite ekle", systemImage: "figure.run") }
                    Button { showChallenge = true } label: { Label("Meydan okuma başlat", systemImage: "flag.checkered") }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showLog) { NavigationStack { ActivityEditor { Task { await load() } } } }
        .sheet(isPresented: $showChallenge) { NavigationStack { ChallengeEditor { Task { await load() } } } }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do {
            data = try await APIClient.shared.get("/api/groups/\(app.groupId)/activities")
            challenges = try await APIClient.shared.get("/api/groups/\(app.groupId)/challenges")
        } catch { self.error = error.localizedDescription }
    }

    private func delete(_ a: Activity) {
        Task { do { try await APIClient.shared.delete("/api/activities/\(a.id)"); await load() } catch { self.error = error.localizedDescription } }
    }
}

struct ChallengeCard: View {
    let challenge: Challenge
    var unit: String { challenge.metric == "count" ? "antrenman" : challenge.metric }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(challenge.emoji) \(challenge.title)").font(.headline)
                Spacer()
                Text(challenge.status == "active" ? "Sürüyor" : challenge.status == "finished" ? "Bitti" : "Yakında")
                    .font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
                    .background((challenge.status == "active" ? Color.green : Color.gray).opacity(0.15), in: Capsule())
            }
            Text("\(DateFmt.short(challenge.startDate)) – \(DateFmt.short(challenge.endDate)) · \(challenge.activityName) · hedef \(NumFmt.short(challenge.target)) \(unit)\(challenge.mode == "team" ? " (takım)" : " (kişi başı)")")
                .font(.caption).foregroundStyle(.secondary)
            if challenge.mode == "team" {
                ProgressView(value: challenge.progress ?? 0)
                Text("\(NumFmt.short(challenge.total)) / \(NumFmt.short(challenge.target)) \(unit)").font(.caption.bold())
            }
            ForEach(challenge.participants) { p in
                HStack {
                    AvatarView(user: p.user, size: 22)
                    Text(p.user.displayName).font(.subheadline)
                    Spacer()
                    if challenge.mode == "individual" {
                        ProgressView(value: min(1, p.value / max(challenge.target, 0.1))).frame(width: 80)
                    }
                    Text(NumFmt.short(p.value)).font(.subheadline.monospacedDigit())
                    if p.done { Text("✅") }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

struct ActivityEditor: View {
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var types: [ActivityType] = []
    @State private var type = "kosu"
    @State private var amount = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var error: String?

    private var selected: ActivityType? { types.first { $0.key == type } }

    var body: some View {
        Form {
            Picker("Aktivite", selection: $type) {
                ForEach(types) { t in Text("\(t.emoji) \(t.name)").tag(t.key) }
            }
            HStack {
                TextField("Miktar", text: $amount).keyboardType(.decimalPad)
                Text(selected?.unit == "km" ? "km" : "dakika").foregroundStyle(.secondary)
            }
            DatePicker("Tarih", selection: $date, in: ...Date(), displayedComponents: .date)
            TextField("Not (isteğe bağlı)", text: $note)
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Aktivite ekle")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") {
                    guard let v = Double(amount.replacingOccurrences(of: ",", with: ".")) else { error = "Geçerli bir miktar gir."; return }
                    Task {
                        do {
                            let _: Activity = try await APIClient.shared.post("/api/me/activities",
                                ["type": type, "amount": v, "unit": selected?.unit ?? "dk", "date": DateFmt.dayString(date), "note": note])
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(amount.isEmpty)
            }
        }
        .task { types = (try? await APIClient.shared.get("/api/content/activity-types")) ?? [] }
        .errorAlert($error)
    }
}

struct ChallengeEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var types: [ActivityType] = []
    @State private var title = ""
    @State private var activityType = "any"
    @State private var metric = "count"
    @State private var target = ""
    @State private var mode = "team"
    @State private var start = Date()
    @State private var end = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Başlık (ör. Ocak'ta 300 km)", text: $title)
            Picker("Aktivite", selection: $activityType) {
                Text("🔥 Her tür").tag("any")
                ForEach(types) { t in Text("\(t.emoji) \(t.name)").tag(t.key) }
            }
            Picker("Ölçüt", selection: $metric) {
                Text("Antrenman sayısı").tag("count")
                Text("Kilometre").tag("km")
                Text("Dakika").tag("dk")
            }
            TextField("Hedef", text: $target).keyboardType(.decimalPad)
            Picker("Tür", selection: $mode) {
                Text("Takım hedefi (toplam)").tag("team")
                Text("Herkes kendi hedefi").tag("individual")
            }
            DatePicker("Başlangıç", selection: $start, displayedComponents: .date)
            DatePicker("Bitiş", selection: $end, in: start..., displayedComponents: .date)
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Meydan okuma")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Başlat") {
                    guard let t = Double(target.replacingOccurrences(of: ",", with: ".")) else { error = "Geçerli bir hedef gir."; return }
                    Task {
                        do {
                            let _: Challenge = try await APIClient.shared.post("/api/groups/\(app.groupId)/challenges",
                                ["title": title, "activityType": activityType, "metric": metric, "target": t, "mode": mode,
                                 "startDate": DateFmt.dayString(start), "endDate": DateFmt.dayString(end)])
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(title.isEmpty || target.isEmpty)
            }
        }
        .task { types = (try? await APIClient.shared.get("/api/content/activity-types")) ?? [] }
        .errorAlert($error)
    }
}
