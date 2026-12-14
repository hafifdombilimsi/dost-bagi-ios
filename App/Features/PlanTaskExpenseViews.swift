import SwiftUI
import UIKit
import PhotosUI

// MARK: - Planlar

struct PlansView: View {
    @EnvironmentObject var app: AppState
    @State private var plans: [Plan] = []
    @State private var polls: [Poll] = []
    @State private var showPlan = false
    @State private var showPoll = false
    @State private var error: String?

    var body: some View {
        List {
            Section("Planlar") {
                if plans.isEmpty { Text("\"Her ayın ilk cuması yemek\" ya da \"her çarşamba oyun akşamı\" gibi tekrar eden planlar kur.").foregroundStyle(.secondary) }
                ForEach(plans) { p in
                    PlanCard(plan: p, myId: app.me?.id) { status, date in rsvp(p, date: date, status: status) }
                        .swipeActions {
                            if p.createdBy?.id == app.me?.id { Button("Sil", role: .destructive) { deletePlan(p) } }
                        }
                }
            }
            Section("Oylamalar") {
                if polls.isEmpty { Text("Tarih ya da mekân seçmek için oylama başlat.").foregroundStyle(.secondary) }
                ForEach(polls) { p in
                    PollCard(poll: p) { indexes in vote(p, indexes) }
                        .swipeActions {
                            if p.createdBy?.id == app.me?.id { Button("Sil", role: .destructive) { deletePoll(p) } }
                        }
                }
            }
        }
        .navigationTitle("Planlar 📅")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showPlan = true } label: { Label("Plan ekle", systemImage: "calendar.badge.plus") }
                    Button { showPoll = true } label: { Label("Oylama başlat", systemImage: "chart.bar") }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showPlan) { NavigationStack { PlanEditor { Task { await load() } } } }
        .sheet(isPresented: $showPoll) { NavigationStack { PollEditor { Task { await load() } } } }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do {
            plans = try await APIClient.shared.get("/api/groups/\(app.groupId)/plans")
            polls = try await APIClient.shared.get("/api/groups/\(app.groupId)/polls")
        } catch { self.error = error.localizedDescription }
    }

    private func rsvp(_ p: Plan, date: String, status: String) {
        Task {
            do {
                let updated: Plan = try await APIClient.shared.post("/api/plans/\(p.id)/rsvp", ["date": date, "status": status])
                if let i = plans.firstIndex(where: { $0.id == p.id }) { plans[i] = updated }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func vote(_ p: Poll, _ indexes: [Int]) {
        Task {
            do {
                let updated: Poll = try await APIClient.shared.post("/api/polls/\(p.id)/vote", ["optionIndexes": indexes])
                if let i = polls.firstIndex(where: { $0.id == p.id }) { polls[i] = updated }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func deletePlan(_ p: Plan) {
        Task { do { try await APIClient.shared.delete("/api/plans/\(p.id)"); await load() } catch { self.error = error.localizedDescription } }
    }

    private func deletePoll(_ p: Poll) {
        Task { do { try await APIClient.shared.delete("/api/polls/\(p.id)"); await load() } catch { self.error = error.localizedDescription } }
    }
}

func recurrenceText(_ p: Plan) -> String {
    let day = (p.weekday.map { DateFmt.weekdays[max(0, min(6, $0 - 1))] }) ?? ""
    var s: String
    switch p.recurrence {
    case "weekly": s = "Her \(day.lowercased())"
    case "monthly":
        let nth = p.nth == -1 ? "son" : ["", "ilk", "ikinci", "üçüncü", "dördüncü"][max(0, min(4, p.nth ?? 1))]
        s = "Her ayın \(nth) \(day.lowercased()) günü"
    default: s = DateFmt.long(p.date)
    }
    if let t = p.time { s += " · \(t)" }
    return s
}

struct PlanRow: View {
    let plan: Plan
    var body: some View {
        HStack(spacing: 12) {
            Text(plan.emoji ?? "📅").font(.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title).font(.subheadline.bold())
                if let n = plan.next.first {
                    Text([DateFmt.dayWithWeekday(n.date), plan.time ?? "", DateFmt.untilText(n.date)].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    if let h = n.host { Text("Ev sahibi: \(h.displayName)").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer()
            if let n = plan.next.first { Text("\(n.yes.count) geliyor").font(.caption.bold()).foregroundStyle(.green) }
        }
        .cardStyle()
    }
}

struct PlanCard: View {
    let plan: Plan
    let myId: String?
    var onRSVP: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(plan.emoji ?? "📅") \(plan.title)").font(.headline)
                Spacer()
            }
            Text(recurrenceText(plan)).font(.subheadline).foregroundStyle(.secondary)
            if let l = plan.location, !l.isEmpty { Label(l, systemImage: "mappin").font(.caption).foregroundStyle(.secondary) }
            if let d = plan.description, !d.isEmpty { Text(d).font(.subheadline) }
            ForEach(plan.next.prefix(plan.recurrence == "once" ? 1 : 2)) { o in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(DateFmt.dayWithWeekday(o.date)).font(.subheadline.bold())
                        Text(DateFmt.untilText(o.date)).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if let h = o.host { Text("🏠 \(h.displayName)").font(.caption) }
                    }
                    HStack(spacing: 6) {
                        rsvpButton("Geliyorum", "yes", o)
                        rsvpButton("Belki", "maybe", o)
                        rsvpButton("Gelemem", "no", o)
                    }
                    if !o.yes.isEmpty {
                        HStack { AvatarStack(users: o.yes, size: 22); Text("\(o.yes.count) kişi geliyor").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .padding(10)
                .background(Color.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.vertical, 6)
    }

    private func rsvpButton(_ title: String, _ status: String, _ o: PlanOccurrence) -> some View {
        let selected = o.mine == status
        return Button {
            onRSVP(selected ? "none" : status, o.date)
        } label: {
            Text(title).font(.caption.bold())
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(selected ? Color.accentColor : Color.gray.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct PlanEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var emoji = "🍽️"
    @State private var recurrence = "monthly"
    @State private var date = Date()
    @State private var weekday = 5
    @State private var nth = 1
    @State private var hasTime = true
    @State private var time = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var location = ""
    @State private var description = ""
    @State private var rotateHost = false
    @State private var error: String?

    var body: some View {
        Form {
            HStack {
                TextField("🍽️", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                TextField("Ne? (ör. Aylık yemek)", text: $title)
            }
            Picker("Tekrar", selection: $recurrence) {
                Text("Bir kez").tag("once")
                Text("Her hafta").tag("weekly")
                Text("Her ay").tag("monthly")
            }
            .pickerStyle(.segmented)
            if recurrence == "once" {
                DatePicker("Tarih", selection: $date, displayedComponents: .date)
            } else {
                if recurrence == "monthly" {
                    Picker("Ayın", selection: $nth) {
                        Text("İlk").tag(1); Text("İkinci").tag(2); Text("Üçüncü").tag(3); Text("Dördüncü").tag(4); Text("Son").tag(-1)
                    }
                }
                Picker("Gün", selection: $weekday) {
                    ForEach(1...7, id: \.self) { d in Text(DateFmt.weekdays[d - 1]).tag(d) }
                }
            }
            Toggle("Saat", isOn: $hasTime)
            if hasTime { DatePicker("Saat", selection: $time, displayedComponents: .hourAndMinute) }
            TextField("Yer (isteğe bağlı)", text: $location)
            TextField("Açıklama", text: $description, axis: .vertical)
            if recurrence != "once" {
                Toggle("Ev sahipliği sırayla dönsün", isOn: $rotateHost)
            }
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Yeni plan")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { save() }.disabled(title.isEmpty) }
        }
        .errorAlert($error)
    }

    private func save() {
        var body: [String: Any] = ["title": title, "emoji": emoji, "recurrence": recurrence, "location": location,
                                   "description": description, "rotateHost": rotateHost]
        if recurrence == "once" { body["date"] = DateFmt.dayString(date) } else { body["weekday"] = weekday }
        if recurrence == "monthly" { body["nth"] = nth }
        if hasTime {
            let c = Calendar.current.dateComponents([.hour, .minute], from: time)
            body["time"] = String(format: "%02d:%02d", c.hour ?? 20, c.minute ?? 0)
        }
        Task {
            do {
                let _: Plan = try await APIClient.shared.post("/api/groups/\(app.groupId)/plans", body)
                onSave(); dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct PollCard: View {
    let poll: Poll
    var onVote: ([Int]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("🗳️ \(poll.question)").font(.headline)
            Text("\(poll.voterCount) kişi oy verdi\(poll.multi ? " · birden çok seçilebilir" : "")\(poll.closed ? " · kapandı" : "")")
                .font(.caption).foregroundStyle(.secondary)
            let maxVotes = max(1, poll.options.map { $0.voters.count }.max() ?? 1)
            ForEach(poll.options) { o in
                Button {
                    guard !poll.closed else { return }
                    var picks = Set(poll.myVotes)
                    if poll.multi {
                        if picks.contains(o.index) { picks.remove(o.index) } else { picks.insert(o.index) }
                    } else {
                        picks = picks.contains(o.index) ? [] : [o.index]
                    }
                    onVote(Array(picks))
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: poll.myVotes.contains(o.index) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(poll.myVotes.contains(o.index) ? Color.accentColor : Color.secondary)
                            Text(o.text).foregroundStyle(.primary)
                            Spacer()
                            AvatarStack(users: o.voters, size: 18, max: 4)
                            Text("\(o.voters.count)").font(.caption.bold())
                        }
                        GeometryReader { geo in
                            Capsule().fill(Color.accentColor.opacity(0.25))
                                .frame(width: geo.size.width * CGFloat(o.voters.count) / CGFloat(maxVotes))
                        }
                        .frame(height: 5)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

struct PollEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var options = ["", ""]
    @State private var multi = false
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Soru (ör. Bu ayki yemek nerede?)", text: $question)
            Section("Seçenekler") {
                ForEach(options.indices, id: \.self) { i in
                    TextField("Seçenek \(i + 1)", text: $options[i])
                }
                if options.count < 12 { Button("Seçenek ekle") { options.append("") } }
            }
            Toggle("Birden çok seçilebilsin", isOn: $multi)
            Toggle("Bitiş tarihi", isOn: $hasDeadline)
            if hasDeadline { DatePicker("Bitiş", selection: $deadline, in: Date()...) }
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Oylama")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Başlat") {
                    let opts = options.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    guard opts.count >= 2 else { error = "En az iki seçenek gir."; return }
                    var body: [String: Any] = ["question": question, "options": opts, "multi": multi]
                    if hasDeadline { body["closesAt"] = DateFmt.isoString(deadline) }
                    Task {
                        do {
                            let _: Poll = try await APIClient.shared.post("/api/groups/\(app.groupId)/polls", body)
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(question.isEmpty)
            }
        }
        .errorAlert($error)
    }
}

// MARK: - Aylık görevler

struct TasksView: View {
    @EnvironmentObject var app: AppState
    @State private var data: TasksResponse?
    @State private var month: String = String(DateFmt.dayString(Date()).prefix(7))
    @State private var showDistribute = false
    @State private var showAdd = false
    @State private var completing: GroupTask?
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                Section {
                    Picker("Ay", selection: $month) {
                        ForEach(Array(Set(d.months + [currentMonth, month])).sorted().reversed(), id: \.self) { m in
                            Text(DateFmt.month(m)).tag(m)
                        }
                    }
                }
                if d.tasks.isEmpty {
                    EmptyStateView(emoji: "✅", title: "Bu ay görev yok", message: "Görev listesini yaz, uygulama herkese rastgele dağıtsın. Ör. \"Bir kitap öner\", \"Grubu kahvaltıya davet et\".")
                }
                let mine = d.tasks.filter { $0.assignee?.id == app.me?.id }
                let others = d.tasks.filter { $0.assignee?.id != app.me?.id }
                if !mine.isEmpty { Section("Senin görevlerin") { ForEach(mine) { t in taskRow(t, mine: true) } } }
                if !others.isEmpty { Section("Diğerleri") { ForEach(others) { t in taskRow(t, mine: false) } } }
            } else { ProgressView() }
        }
        .navigationTitle("Aylık görevler ✅")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showDistribute = true } label: { Label("Görevleri rastgele dağıt", systemImage: "shuffle") }
                    Button { showAdd = true } label: { Label("Birine görev ver", systemImage: "person.badge.plus") }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showDistribute) { NavigationStack { DistributeTasksView(month: month) { Task { await load() } } } }
        .sheet(isPresented: $showAdd) { NavigationStack { AddTaskView(month: month) { Task { await load() } } } }
        .sheet(item: $completing) { t in NavigationStack { CompleteTaskView(task: t) { Task { await load() } } } }
        .task(id: month) { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private var currentMonth: String { String(DateFmt.dayString(Date()).prefix(7)) }

    private func taskRow(_ t: GroupTask, mine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Button {
                    if mine { if t.done { reopen(t) } else { completing = t } }
                } label: {
                    Image(systemName: t.done ? "checkmark.circle.fill" : "circle").font(.title3)
                        .foregroundStyle(t.done ? Color.green : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!mine)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).strikethrough(t.done).font(.subheadline.bold())
                    if let d = t.description, !d.isEmpty { Text(d).font(.caption).foregroundStyle(.secondary) }
                    if !mine, let a = t.assignee { Text(a.displayName).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            if t.done {
                if let n = t.doneNote, !n.isEmpty { Text(n).font(.subheadline) }
                if let m = t.doneMedia { MediaThumb(media: m).frame(width: 140).clipShape(RoundedRectangle(cornerRadius: 10)) }
                ReactionBar(targetType: "task", targetId: t.id, reactions: t.reactions, commentCount: t.commentCount)
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            if t.createdBy?.id == app.me?.id { Button("Sil", role: .destructive) { delete(t) } }
        }
    }

    private func load() async {
        do { data = try await APIClient.shared.get("/api/groups/\(app.groupId)/tasks", query: ["month": month]) } catch { self.error = error.localizedDescription }
    }

    private func reopen(_ t: GroupTask) {
        Task { do { let _: GroupTask = try await APIClient.shared.post("/api/tasks/\(t.id)/reopen"); await load() } catch { self.error = error.localizedDescription } }
    }

    private func delete(_ t: GroupTask) {
        Task { do { try await APIClient.shared.delete("/api/tasks/\(t.id)"); await load() } catch { self.error = error.localizedDescription } }
    }
}

struct DistributeTasksView: View {
    let month: String
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var selected: Set<String> = []
    @State private var error: String?

    static let ideas = ["Gruba bir kitap öner", "Herkesi kahvaltıya davet et", "Ortak bir anı fotoğrafı çek", "Yeni bir tarif dene ve getir",
                        "Bir arkadaşa el yazısıyla not yaz", "Bir sonraki oyun akşamını organize et", "Grup için bir çalma listesi hazırla",
                        "Eski bir fotoğrafı kapsüle ekle", "Birine sürpriz yap", "Yeni bir mekân keşfet ve öner"]

    var body: some View {
        Form {
            Section {
                TextField("Her satıra bir görev", text: $text, axis: .vertical).lineLimit(6...14)
                Button("Fikir ekle 💡") {
                    let existing = Set(text.split(separator: "\n").map(String.init))
                    let pick = Self.ideas.filter { !existing.contains($0) }.shuffled().prefix(3)
                    text += (text.isEmpty ? "" : "\n") + pick.joined(separator: "\n")
                }
            } header: {
                Text("\(DateFmt.month(month)) görevleri")
            } footer: {
                Text("Görevler seçilen kişilere rastgele dağıtılır, herkese sırayla düşer.")
            }
            MemberPicker(title: "Kimlere?", members: app.members, selection: $selected)
        }
        .navigationTitle("Görev dağıt")
        .onAppear { if selected.isEmpty { selected = Set(app.members.map(\.id)) } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Dağıt 🎲") {
                    let titles = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    Task {
                        do {
                            let _: TasksResponse = try await APIClient.shared.post("/api/groups/\(app.groupId)/tasks/distribute",
                                ["month": month, "titles": titles, "memberIds": Array(selected)])
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selected.isEmpty)
            }
        }
        .errorAlert($error)
    }
}

struct AddTaskView: View {
    let month: String
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var assignee = ""
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Görev", text: $title)
            TextField("Açıklama", text: $description, axis: .vertical)
            Picker("Kime?", selection: $assignee) {
                Text("Seç").tag("")
                ForEach(app.members) { m in Text(m.displayName).tag(m.id) }
            }
        }
        .navigationTitle("Görev ver")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle") {
                    Task {
                        do {
                            let _: GroupTask = try await APIClient.shared.post("/api/groups/\(app.groupId)/tasks",
                                ["title": title, "description": description, "assigneeId": assignee, "month": month])
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(title.isEmpty || assignee.isEmpty)
            }
        }
        .errorAlert($error)
    }
}

struct CompleteTaskView: View {
    let task: GroupTask
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section { Text(task.title).font(.headline) }
            TextField("Nasıl geçti? (isteğe bağlı)", text: $note, axis: .vertical)
            Section("Kanıt fotoğrafı (isteğe bağlı)") {
                PhotosPicker(selection: $item, matching: .images) { Label(image == nil ? "Fotoğraf seç" : "Değiştir", systemImage: "photo") }
                if let img = image { Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 200) }
            }
        }
        .navigationTitle("Görevi tamamla")
        .onChange(of: item) { _, newItem in
            guard let newItem = newItem else { return }
            Task { image = await MediaService.loadImage(from: newItem) }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Tamamla ✅") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            var body: [String: Any] = ["note": note]
                            if let img = image { body["mediaId"] = try await MediaService.uploadPhoto(img, groupId: app.groupId).id }
                            let _: GroupTask = try await APIClient.shared.post("/api/tasks/\(task.id)/complete", body)
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(busy)
            }
        }
        .overlay { if busy { LoadingOverlay(text: "Kaydediliyor") } }
        .errorAlert($error)
    }
}

// MARK: - Ortak harcamalar

struct ExpensesView: View {
    @EnvironmentObject var app: AppState
    @State private var data: ExpensesResponse?
    @State private var showAdd = false
    @State private var settleTarget: Settlement?
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                ForEach(d.summaries) { s in
                    Section("Durum (\(s.currency))") {
                        ForEach(s.balances) { b in
                            HStack {
                                AvatarView(user: b.user, size: 26)
                                Text(b.user.displayName)
                                Spacer()
                                Text(NumFmt.amount(b.amount, currency: s.currency))
                                    .foregroundStyle(b.amount > 0.009 ? Color.green : b.amount < -0.009 ? Color.red : Color.secondary)
                                    .monospacedDigit()
                            }
                        }
                        if s.settlements.isEmpty {
                            Text("Herkes ödeşmiş 🎉").foregroundStyle(.secondary)
                        }
                        ForEach(s.settlements) { st in
                            HStack {
                                Text("\(st.from.displayName) → \(st.to.displayName)")
                                Spacer()
                                Text(NumFmt.amount(st.amount, currency: s.currency)).bold()
                                if st.from.id == app.me?.id {
                                    Button("Ödedim") { settle(st, currency: s.currency) }.buttonStyle(.bordered).font(.caption)
                                }
                            }
                        }
                    }
                }
                Section("Harcamalar") {
                    if d.expenses.isEmpty { Text("Tatil, yemek, benzin... Ortak harcamaları ekle, kim kime ne borçlu hesaplansın.").foregroundStyle(.secondary) }
                    ForEach(d.expenses) { e in
                        HStack {
                            Text(e.kind == "settlement" ? "🤝" : "🧾")
                            VStack(alignment: .leading) {
                                Text(e.title).font(.subheadline.bold())
                                Text("\(e.paidBy?.displayName ?? "") ödedi · \(e.shares.count) kişi · \(DateFmt.short(e.date))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(NumFmt.amount(e.amount, currency: e.currency)).monospacedDigit()
                        }
                        .swipeActions {
                            if e.createdBy?.id == app.me?.id { Button("Sil", role: .destructive) { delete(e) } }
                        }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Ortak harcamalar 💸")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button { showAdd = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showAdd) { NavigationStack { ExpenseEditor { Task { await load() } } } }
        .task { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do { data = try await APIClient.shared.get("/api/groups/\(app.groupId)/expenses") } catch { self.error = error.localizedDescription }
    }

    private func settle(_ s: Settlement, currency: String) {
        Task {
            do {
                let _: Expense = try await APIClient.shared.post("/api/groups/\(app.groupId)/expenses",
                    ["kind": "settlement", "amount": s.amount, "currency": currency, "participantIds": [s.to.id], "title": "Hesaplaşma"])
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func delete(_ e: Expense) {
        Task { do { try await APIClient.shared.delete("/api/expenses/\(e.id)"); await load() } catch { self.error = error.localizedDescription } }
    }
}

struct ExpenseEditor: View {
    var onSave: () -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var amount = ""
    @State private var currency = "TRY"
    @State private var paidBy = ""
    @State private var participants: Set<String> = []
    @State private var date = Date()
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Ne için? (ör. Market)", text: $title)
            HStack {
                TextField("Tutar", text: $amount).keyboardType(.decimalPad)
                Picker("", selection: $currency) {
                    Text("₺").tag("TRY"); Text("€").tag("EUR"); Text("$").tag("USD"); Text("£").tag("GBP")
                }
                .pickerStyle(.segmented).frame(width: 160)
            }
            Picker("Kim ödedi?", selection: $paidBy) {
                ForEach(app.members) { m in Text(m.displayName).tag(m.id) }
            }
            DatePicker("Tarih", selection: $date, displayedComponents: .date)
            MemberPicker(title: "Kimler arasında eşit bölünsün?", members: app.members, selection: $participants)
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Harcama ekle")
        .onAppear {
            if paidBy.isEmpty { paidBy = app.me?.id ?? "" }
            if participants.isEmpty { participants = Set(app.members.map(\.id)) }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle") {
                    guard let v = Double(amount.replacingOccurrences(of: ",", with: ".")) else { error = "Geçerli bir tutar gir."; return }
                    Task {
                        do {
                            let _: Expense = try await APIClient.shared.post("/api/groups/\(app.groupId)/expenses",
                                ["title": title, "amount": v, "currency": currency, "paidById": paidBy,
                                 "participantIds": Array(participants), "date": DateFmt.dayString(date)])
                            onSave(); dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(title.isEmpty || amount.isEmpty || participants.isEmpty)
            }
        }
        .errorAlert($error)
    }
}
