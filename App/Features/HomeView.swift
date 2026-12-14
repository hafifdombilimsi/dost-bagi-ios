import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var home: HomeSummary?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                greeting
                if let h = home {
                    if h.birthdayToday == true {
                        banner("🎂", "İyi ki doğdun \(app.me?.displayName ?? "")!", "Arkadaşlarının sana hazırladığı videolar seni bekliyor.", tint: .pink)
                    }
                    if h.interviewPending {
                        NavigationLink { InterviewEditView(year: h.interviewYear) } label: {
                            taskCard("🎤", "\(h.interviewYear) doğum günü röportajın", "Her yıl aynı 5 soru. Yıllar sonra cevaplarını yan yana göreceksin.", done: false)
                        }.buttonStyle(.plain)
                    }
                    if h.onThisDayCount > 0 {
                        NavigationLink { OnThisDayView() } label: {
                            banner("⏳", "Geçen yıllarda bugün", "\(h.onThisDayCount) anı seni bekliyor.", tint: .orange)
                        }.buttonStyle(.plain)
                    }
                    SectionHeader(title: "Bu hafta", systemImage: "calendar")
                    NavigationLink { VoiceDiaryView() } label: {
                        taskCard("🎙️", "Haftalık ses günlüğü", h.voice.done ? "Kaydını attın. \(h.voice.count)/\(h.voice.memberCount) kişi kaydetti." :
                                    "90 saniyede haftanı anlat. Herkesin kaydı, sen de kaydedince açılır. (\(h.voice.count)/\(h.voice.memberCount))",
                                 done: h.voice.done)
                    }.buttonStyle(.plain)
                    NavigationLink { WeeklyQuestionView() } label: {
                        taskCard("💬", "Haftanın sorusu", h.weeklyQuestion.done ? "Cevapladın. Diğerlerinin cevaplarına bak." : "Cevapla, herkesin cevabını gör.",
                                 done: h.weeklyQuestion.done)
                    }.buttonStyle(.plain)

                    if !h.upcomingSpecialDays.isEmpty {
                        SectionHeader(title: "Yaklaşan özel günler", systemImage: "gift")
                        ForEach(h.upcomingSpecialDays) { d in
                            NavigationLink { SpecialDayDetailView(dayId: d.id) } label: {
                                HStack {
                                    Text(d.emoji ?? "🎉").font(.title2)
                                    VStack(alignment: .leading) {
                                        Text(d.title).font(.subheadline.bold())
                                        Text("\(DateFmt.long(d.date)) · \(DateFmt.untilText(d.date))").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if d.needsMyVideo {
                                        Text("Video çek").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                                    }
                                }
                                .cardStyle()
                            }.buttonStyle(.plain)
                        }
                    }

                    if !h.nextPlans.isEmpty {
                        SectionHeader(title: "Sıradaki planlar", systemImage: "calendar.badge.clock")
                        ForEach(h.nextPlans) { p in
                            NavigationLink { PlansView() } label: { PlanRow(plan: p) }.buttonStyle(.plain)
                        }
                    }

                    if !h.openPolls.isEmpty {
                        SectionHeader(title: "Oyunu bekleyen oylamalar", systemImage: "chart.bar")
                        ForEach(h.openPolls) { p in
                            NavigationLink { PlansView() } label: {
                                HStack { Text("🗳️"); Text(p.question).font(.subheadline.bold()); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                                    .cardStyle()
                            }.buttonStyle(.plain)
                        }
                    }

                    if !h.myOpenTasks.isEmpty {
                        SectionHeader(title: "Bu ayki görevlerin", systemImage: "checklist")
                        ForEach(h.myOpenTasks) { t in
                            NavigationLink { TasksView() } label: {
                                HStack { Image(systemName: "circle"); Text(t.title).font(.subheadline); Spacer() }.cardStyle()
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Bugün")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { GroupSwitcher(app: app) }
        .refreshable { await load() }
        .task(id: app.refreshTick) { await load() }
        .errorAlert($error)
    }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DateFmt.dayWithWeekday(DateFmt.dayString(Date()))).font(.subheadline).foregroundStyle(.secondary)
            Text("Selam \(app.me?.displayName ?? "") 👋").font(.largeTitle.bold())
            if !app.members.isEmpty {
                HStack {
                    AvatarStack(users: app.members.map(\.asUser), size: 28, max: 8)
                    Text("\(app.members.count) kişi").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func banner(_ emoji: String, _ title: String, _ subtitle: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Text(emoji).font(.system(size: 36))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).opacity(0.9)
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding()
        .background(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func taskCard(_ emoji: String, _ title: String, _ subtitle: String, done: Bool) -> some View {
        HStack(spacing: 12) {
            Text(emoji).font(.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer()
            Image(systemName: done ? "checkmark.circle.fill" : "chevron.right")
                .foregroundStyle(done ? Color.green : Color.secondary)
        }
        .cardStyle()
    }

    private func load() async {
        guard !app.groupId.isEmpty else { return }
        do {
            home = try await APIClient.shared.get("/api/groups/\(app.groupId)/home")
            if let days: SpecialDaysResponse = try? await APIClient.shared.get("/api/groups/\(app.groupId)/special-days") {
                Notifications.scheduleSpecialDays(days.upcoming, myId: app.me?.id)
            }
        } catch { self.error = error.localizedDescription }
    }
}

struct OnThisDayView: View {
    @EnvironmentObject var app: AppState
    @State private var data: OnThisDay?
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                if d.years.isEmpty && d.unlockedCapsules.isEmpty {
                    EmptyStateView(emoji: "⏳", title: "Bugün için eski anı yok", message: "Anı biriktirdikçe her gün geçmişten bir parça göreceksin.")
                }
                if !d.unlockedCapsules.isEmpty {
                    Section("Bugün açılan zaman kapsülleri 🔓") {
                        ForEach(d.unlockedCapsules) { c in
                            NavigationLink { CapsuleDetailView(capsuleId: c.id) } label: { Text("\(c.emoji ?? "📦") \(c.title)") }
                        }
                    }
                }
                ForEach(d.years) { y in
                    Section("\(y.yearsAgo) yıl önce · \(String(y.year))") {
                        ForEach(y.events) { e in EventRow(event: e) }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Geçen yıllarda bugün")
        .task { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do { data = try await APIClient.shared.get("/api/groups/\(app.groupId)/on-this-day") } catch { self.error = error.localizedDescription }
    }
}
