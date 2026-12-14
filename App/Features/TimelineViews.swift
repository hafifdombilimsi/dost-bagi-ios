import SwiftUI
import UIKit

struct GroupTimelineView: View {
    @EnvironmentObject var app: AppState
    @State private var events: [TimelineEvent] = []
    @State private var nextBefore: String?
    @State private var loaded = false
    @State private var loadingMore = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    NavigationLink { OnThisDayView() } label: { shortcut("⏳", "Geçen yıl bugün") }
                    NavigationLink { WrappedView() } label: { shortcut("🎁", "Yılın özeti") }
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if loaded && events.isEmpty {
                EmptyStateView(emoji: "🕰️", title: "Tünel boş", message: "Kapsüllere anı ekledikçe, oyun oynadıkça, plan yaptıkça her şey burada birikir.")
                    .listRowBackground(Color.clear)
            }
            ForEach(groupedByMonth) { g in
                Section(DateFmt.month(g.month)) {
                    ForEach(g.events) { e in
                        EventRow(event: e)
                            .onAppear { if e.id == events.last?.id { Task { await loadMore() } } }
                    }
                }
            }
            if loadingMore { ProgressView().frame(maxWidth: .infinity) }
        }
        .navigationTitle("Zaman tüneli")
        .toolbar { GroupSwitcher(app: app) }
        .refreshable { await load() }
        .task(id: app.refreshTick) { await load() }
        .errorAlert($error)
    }

    private var groupedByMonth: [MonthGroup] {
        var order: [String] = []
        var map: [String: [TimelineEvent]] = [:]
        for e in events {
            let m = String(e.occurredAt.prefix(7))
            if map[m] == nil { order.append(m) }
            map[m, default: []].append(e)
        }
        return order.map { MonthGroup(month: $0, events: map[$0] ?? []) }
    }

    private func shortcut(_ emoji: String, _ title: String) -> some View {
        HStack { Text(emoji).font(.title2); Text(title).font(.subheadline.bold()); Spacer() }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func load() async {
        do {
            let p: TimelinePage = try await APIClient.shared.get("/api/groups/\(app.groupId)/timeline", query: ["limit": "40"])
            events = p.events
            nextBefore = p.nextBefore
            loaded = true
        } catch { self.error = error.localizedDescription }
    }

    private func loadMore() async {
        guard let before = nextBefore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let p: TimelinePage = try? await APIClient.shared.get("/api/groups/\(app.groupId)/timeline", query: ["limit": "40", "before": before]) {
            events.append(contentsOf: p.events)
            nextBefore = p.nextBefore
        }
    }
}

struct MonthGroup: Identifiable {
    let month: String
    let events: [TimelineEvent]
    var id: String { month }
}

/// Zaman tünelindeki tek bir kayıt. Türüne göre metin ve ilgili ekrana bağlantı.
struct EventRow: View {
    let event: TimelineEvent
    @EnvironmentObject var app: AppState

    var body: some View {
        NavigationLink { destination } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    AvatarView(user: event.actor, size: 38)
                    Text(icon).font(.system(size: 14)).padding(2).background(Circle().fill(Color(.systemBackground)))
                        .offset(x: 4, y: 4)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(text).font(.subheadline)
                    if let m = event.payload.media {
                        MediaThumb(media: m).frame(maxWidth: 220).clipShape(RoundedRectangle(cornerRadius: 12))
                    } else if let t = event.payload.text, event.payload.itemType == "note" {
                        Text("“\(t)”").font(.callout).italic().foregroundStyle(.secondary).lineLimit(4)
                    } else if let q = event.payload.quote {
                        Text("“\(q)”").font(.callout).italic().foregroundStyle(.secondary)
                    }
                    Text(DateFmt.relative(event.occurredAt)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var name: String { event.actor?.displayName ?? "Biri" }
    private var p: EventPayload { event.payload }

    private var icon: String {
        switch event.type {
        case "capsule_item": return p.itemType == "video" ? "🎬" : p.itemType == "note" ? "📝" : "📸"
        case "capsule_created": return p.emoji ?? "📸"
        case "time_capsule_created", "time_capsule_item": return "🔒"
        case "game_session": return p.emoji ?? "🎲"
        case "activity": return p.emoji ?? "💪"
        case "challenge": return "🔥"
        case "plan": return p.emoji ?? "📅"
        case "special_day": return p.emoji ?? "🎉"
        case "special_video": return "🎥"
        case "voice_entry": return "🎙️"
        case "joke": return "😂"
        case "weekly_answer": return "💬"
        case "interview": return "🎤"
        case "task_done": return "✅"
        case "tasks_assigned": return "📋"
        case "member_joined": return "👋"
        case "group_created": return "🫶"
        default: return "✨"
        }
    }

    private var text: String {
        switch event.type {
        case "capsule_item":
            let what = p.itemType == "video" ? "bir video" : p.itemType == "note" ? "bir not" : "bir fotoğraf"
            return "\(name), \(p.title ?? "kapsül") kapsülüne \(what) ekledi."
        case "capsule_created": return "\(name), \(p.emoji ?? "") \(p.title ?? "") kapsülünü oluşturdu."
        case "time_capsule_created": return "\(name), \(DateFmt.long(p.unlockAt)) tarihinde açılacak bir zaman kapsülü oluşturdu: \(p.title ?? "")"
        case "time_capsule_item": return "\(name), \(p.title ?? "") zaman kapsülüne gizli bir anı bıraktı. 🤫"
        case "game_session":
            let winners = (p.winnerIds ?? []).compactMap { id in app.members.first { $0.id == id }?.displayName }
            return "\(p.game ?? "Oyun") oynandı (\(p.players ?? 0) kişi). Kazanan: \(winners.isEmpty ? "?" : winners.joined(separator: ", ")) 🏆"
        case "activity": return "\(name) \(NumFmt.short(p.amount ?? 0)) \(p.unit ?? "") \(p.name?.lowercased() ?? "spor") yaptı."
        case "challenge": return "\(name) yeni bir meydan okuma başlattı: \(p.title ?? "")"
        case "plan": return "\(name) yeni bir plan ekledi: \(p.title ?? "")"
        case "special_day": return "\(name) özel bir gün ekledi: \(p.title ?? "") (\(DateFmt.long(p.date)))"
        case "special_video": return "\(name), \(p.title ?? "özel gün") için video çekti."
        case "voice_entry": return "\(name) bu haftanın ses günlüğünü kaydetti \(p.mood ?? "")"
        case "joke": return "Şaka arşivine yeni bir efsane: \(p.title ?? "")"
        case "weekly_answer": return "\(name) haftanın sorusunu cevapladı: \(p.question ?? "")"
        case "interview": return "\(name) \(p.year.map { String($0) } ?? "") doğum günü röportajını cevapladı."
        case "task_done": return "\(name) görevini tamamladı: \(p.title ?? "")"
        case "tasks_assigned": return "\(name) \(DateFmt.month(p.month)) için \(p.count ?? 0) görev dağıttı."
        case "member_joined": return "\(name) gruba katıldı! 👋"
        case "group_created": return "\(name) grubu kurdu. Her şey burada başladı."
        default: return "\(name) bir şey ekledi."
        }
    }

    @ViewBuilder private var destination: some View {
        switch event.type {
        case "capsule_item", "capsule_created", "time_capsule_created", "time_capsule_item":
            if let cid = p.capsuleId ?? (event.refType == "capsule" ? event.refId : nil) { CapsuleDetailView(capsuleId: cid) } else { CapsulesView() }
        case "game_session":
            if let gid = p.gameId { GameDetailView(gameId: gid) } else { GamesView() }
        case "activity", "challenge": SportsView()
        case "plan": PlansView()
        case "special_day": if let id = event.refId { SpecialDayDetailView(dayId: id) } else { SpecialDaysView() }
        case "special_video": if let id = p.specialDayId { SpecialDayDetailView(dayId: id) } else { SpecialDaysView() }
        case "voice_entry": VoiceDiaryView(week: p.week)
        case "joke": JokesView()
        case "weekly_answer": WeeklyQuestionView(week: p.week)
        case "interview": if let u = event.actor { UserProfileView(userId: u.id) } else { EmptyView() }
        case "task_done", "tasks_assigned": TasksView()
        default: if let u = event.actor { UserProfileView(userId: u.id) } else { EmptyView() }
        }
    }
}

struct WrappedView: View {
    @EnvironmentObject var app: AppState
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var data: Wrapped?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("Yıl", selection: $year) {
                    ForEach((2024...Calendar.current.component(.year, from: Date())).reversed(), id: \.self) { y in Text(String(y)).tag(y) }
                }
                .pickerStyle(.segmented)
                if let w = data {
                    VStack(spacing: 6) {
                        Text("\(app.currentGroup?.displayEmoji ?? "") \(app.currentGroup?.name ?? "")").font(.headline).foregroundStyle(.white.opacity(0.9))
                        Text("\(String(w.year)) özeti").font(.largeTitle.bold()).foregroundStyle(.white)
                        if let m = w.busiestMonth { Text("En hareketli ay: \(DateFmt.month(m))").foregroundStyle(.white.opacity(0.9)) }
                    }
                    .frame(maxWidth: .infinity).padding(24)
                    .background(Theme.warm, in: RoundedRectangle(cornerRadius: 22))

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        stat("📸", "\(w.photos)", "fotoğraf")
                        stat("🎬", "\(w.videos)", "video")
                        stat("📦", "\(w.capsules)", "yeni kapsül")
                        stat("🎲", "\(w.gamesPlayed)", "oyun")
                        stat("🏃", NumFmt.short(w.sportKm), "km spor")
                        stat("⏱️", "\(Int(w.sportMinutes))", "dk spor")
                        stat("🎙️", "\(w.voiceEntries)", "ses günlüğü")
                        stat("😂", "\(w.jokes)", "yeni şaka")
                        stat("🍽️", "\(w.planAttendances)", "buluşma katılımı")
                        stat("✅", "\(w.tasksDone)", "tamamlanan görev")
                        stat("🎥", "\(w.specialVideos)", "özel gün videosu")
                        stat("📝", "\(w.notes)", "not")
                    }
                    VStack(spacing: 10) {
                        if let u = w.topContributor { award("📸 Anı makinesi", u.user, "\(u.count) anı ekledi") }
                        if let u = w.topWinner { award("🏆 Oyunların hakimi", u.user, "\(u.count) kez kazandı") }
                        if let u = w.topAthlete { award("🔥 Spor canavarı", u.user, "\(u.count) antrenman") }
                        if let u = w.mostActive { award("⭐ Grubun motoru", u.user, "\(u.count) hareket") }
                        if let c = w.topCapsule { awardText("📦 Yılın kapsülü", "\(c.emoji ?? "") \(c.title ?? "")", "\(c.count) anı") }
                        if let g = w.topGame { awardText("🎲 Yılın oyunu", "\(g.emoji ?? "") \(g.name ?? "")", "\(g.count) kez oynandı") }
                    }
                } else {
                    ProgressView().padding(40)
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Yılın özeti")
        .task(id: year) { await load() }
        .errorAlert($error)
    }

    private func stat(_ emoji: String, _ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(emoji).font(.title)
            Text(value).font(.title2.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func award(_ title: String, _ user: UserLite, _ detail: String) -> some View {
        HStack(spacing: 12) {
            AvatarView(user: user, size: 44)
            VStack(alignment: .leading) {
                Text(title).font(.caption.bold()).foregroundStyle(.secondary)
                Text(user.displayName).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .cardStyle()
    }

    private func awardText(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            Text(value).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private func load() async {
        data = nil
        do { data = try await APIClient.shared.get("/api/groups/\(app.groupId)/wrapped", query: ["year": String(year)]) }
        catch { self.error = error.localizedDescription }
    }
}
