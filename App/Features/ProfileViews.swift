import SwiftUI
import UIKit
import PhotosUI

struct ProfileTabView: View {
    @EnvironmentObject var app: AppState
    @State private var showJoin = false
    @State private var confirmLogout = false

    var body: some View {
        List {
            if let me = app.me {
                Section {
                    NavigationLink { UserProfileView(userId: me.id) } label: {
                        HStack(spacing: 14) {
                            AvatarView(user: me, size: 60)
                            VStack(alignment: .leading) {
                                Text(me.displayName).font(.title3.bold())
                                Text("@\(me.username ?? "")").foregroundStyle(.secondary)
                            }
                        }
                    }
                    NavigationLink { ProfileEditView() } label: { Label("Profili düzenle", systemImage: "pencil") }
                    NavigationLink { ProfileAnswersEditView() } label: { Label("Hakkımda soruları", systemImage: "list.bullet.rectangle") }
                    NavigationLink { InterviewEditView(year: Calendar.current.component(.year, from: Date())) } label: {
                        Label("Doğum günü röportajım", systemImage: "mic")
                    }
                }
            }
            if let g = app.currentGroup {
                Section("\(g.displayEmoji) \(g.name) · \(app.members.count) kişi") {
                    ForEach(app.members) { m in
                        NavigationLink { UserProfileView(userId: m.id) } label: {
                            HStack {
                                AvatarView(user: m.asUser, size: 34)
                                VStack(alignment: .leading) {
                                    Text(m.displayName)
                                    if let b = m.birthday { Text("🎂 \(DateFmt.format(b, "d MMMM"))").font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if m.role == "admin" { Text("yönetici").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    ShareLink(item: inviteText(g)) { Label("Arkadaşını davet et (kod: \(g.inviteCode))", systemImage: "person.badge.plus") }
                    NavigationLink { GroupSettingsView() } label: { Label("Grup ayarları", systemImage: "gearshape") }
                }
            }
            Section("Grupların") {
                ForEach(app.groups) { g in
                    Button {
                        app.selectGroup(g.id)
                    } label: {
                        HStack {
                            Text("\(g.displayEmoji) \(g.name)").foregroundStyle(.primary)
                            Spacer()
                            if g.id == app.currentGroup?.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                    }
                }
                Button { showJoin = true } label: { Label("Yeni grup kur ya da katıl", systemImage: "plus") }
            }
            Section("Uygulama") {
                Button { Notifications.scheduleWeeklyReminders() } label: { Label("Hatırlatıcıları aç", systemImage: "bell") }
                NavigationLink { ServerSettingsView() } label: { Label("Sunucu", systemImage: "server.rack") }
                NavigationLink { ChangePasswordView() } label: { Label("Şifre değiştir", systemImage: "key") }
                Button("Çıkış yap", role: .destructive) { confirmLogout = true }
            }
            Section {
                Text("Dost Bağı \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Profil")
        .refreshable { await app.refreshMe(); try? await app.loadGroups() }
        .sheet(isPresented: $showJoin) {
            NavigationStack { GroupOnboardingView(onDone: { showJoin = false }) }
        }
        .confirmationDialog("Çıkış yapılsın mı?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Çıkış yap", role: .destructive) { Task { await app.logout() } }
        }
    }

    private func inviteText(_ g: FriendGroup) -> String {
        "Dost Bağı'nda \(g.name) grubumuza katıl! 🫶\nUygulamayı aç, \"Davet koduyla katıl\" kısmına bu kodu yaz: \(g.inviteCode)"
    }
}

struct ProfileEditView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var displayName = ""
    @State private var bio = ""
    @State private var hasBirthday = false
    @State private var birthday = Date()
    @State private var photoItem: PhotosPickerItem?
    @State private var newAvatar: UIImage?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    VStack {
                        if let img = newAvatar {
                            Image(uiImage: img).resizable().scaledToFill().frame(width: 96, height: 96).clipShape(Circle())
                        } else {
                            AvatarView(user: app.me, size: 96)
                        }
                        PhotosPicker(selection: $photoItem, matching: .images) { Text("Fotoğrafı değiştir") }
                    }
                    Spacer()
                }
            }
            TextField("Adın", text: $displayName)
            TextField("Kısaca sen", text: $bio, axis: .vertical).lineLimit(2...5)
            Toggle("Doğum günü", isOn: $hasBirthday)
            if hasBirthday { DatePicker("Tarih", selection: $birthday, in: ...Date(), displayedComponents: .date) }
        }
        .environment(\.locale, DateFmt.locale)
        .navigationTitle("Profili düzenle")
        .onAppear {
            displayName = app.me?.displayName ?? ""
            bio = app.me?.bio ?? ""
            if let b = DateFmt.parse(app.me?.birthday) { hasBirthday = true; birthday = b }
        }
        .onChange(of: photoItem) { _, item in
            guard let item = item else { return }
            Task { newAvatar = await MediaService.loadImage(from: item) }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") { save() }.disabled(displayName.isEmpty || busy)
            }
        }
        .overlay { if busy { LoadingOverlay(text: "Kaydediliyor") } }
        .errorAlert($error)
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                var body: [String: Any] = ["displayName": displayName, "bio": bio,
                                           "birthday": hasBirthday ? DateFmt.dayString(birthday) as Any : NSNull() as Any]
                if let img = newAvatar {
                    let square = MediaService.resized(img, maxSide: 800)
                    body["avatarMediaId"] = try await MediaService.uploadPhoto(square, groupId: nil).id
                }
                let me: UserLite = try await APIClient.shared.patch("/api/me", body)
                app.me = me
                await app.loadMembers()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ProfileAnswersEditView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var categories: [ProfileQuestionCategory] = []
    @State private var answers: [String: String] = [:]
    @State private var error: String?

    var body: some View {
        Form {
            ForEach(categories) { c in
                Section(c.category) {
                    ForEach(c.items) { q in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(q.text).font(.subheadline.bold())
                            TextField("Cevabın", text: Binding(get: { answers[q.key] ?? "" }, set: { answers[q.key] = $0 }), axis: .vertical)
                        }
                    }
                }
            }
        }
        .navigationTitle("Hakkımda")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") {
                    Task {
                        do {
                            let _: OKResponse = try await APIClient.shared.put("/api/me/profile-answers", ["answers": answers])
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
        .task {
            do {
                categories = try await APIClient.shared.get("/api/content/profile-questions")
                if let me = app.me {
                    let p: UserProfile = try await APIClient.shared.get("/api/users/\(me.id)")
                    answers = p.answers
                }
            } catch { self.error = error.localizedDescription }
        }
        .errorAlert($error)
    }
}

struct InterviewEditView: View {
    let year: Int
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var questions: [String] = []
    @State private var answers: [String] = Array(repeating: "", count: 5)
    @State private var past: [Interview] = []
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Text("Her yıl doğum gününde aynı 5 soruyu cevaplıyorsun. Yıllar geçtikçe kendi değişimini ve arkadaşlarınınkini yan yana göreceksin.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(questions.indices, id: \.self) { i in
                Section("\(i + 1). \(questions[i])") {
                    TextField("Cevabın", text: $answers[i], axis: .vertical).lineLimit(2...8)
                    ForEach(past.filter { $0.year != year }) { p in
                        if i < p.answers.count {
                            VStack(alignment: .leading) {
                                Text(String(p.year)).font(.caption.bold()).foregroundStyle(.secondary)
                                Text(p.answers[i]).font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("\(String(year)) röportajı 🎤")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") {
                    Task {
                        do {
                            let _: InterviewResult = try await APIClient.shared.put("/api/me/interviews/\(year)", ["answers": answers])
                            app.bump()
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(answers.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            }
        }
        .task {
            do {
                questions = try await APIClient.shared.get("/api/content/interview-questions")
                if answers.count != questions.count { answers = Array(repeating: "", count: questions.count) }
                if let me = app.me {
                    let p: UserProfile = try await APIClient.shared.get("/api/users/\(me.id)")
                    past = p.interviews
                    if let mine = p.interviews.first(where: { $0.year == year }), mine.answers.count == questions.count { answers = mine.answers }
                }
            } catch { self.error = error.localizedDescription }
        }
        .errorAlert($error)
    }
}

struct UserProfileView: View {
    let userId: String
    @EnvironmentObject var app: AppState
    @State private var profile: UserProfile?
    @State private var categories: [ProfileQuestionCategory] = []
    @State private var interviewQuestions: [String] = []
    @State private var error: String?

    var body: some View {
        List {
            if let p = profile {
                Section {
                    VStack(spacing: 8) {
                        AvatarView(user: p.user, size: 100)
                        Text(p.user.displayName).font(.title2.bold())
                        Text("@\(p.user.username ?? "")").foregroundStyle(.secondary)
                        if let b = p.user.birthday { Text("🎂 \(DateFmt.format(b, "d MMMM"))").font(.subheadline) }
                        if let bio = p.user.bio, !bio.isEmpty { Text(bio).multilineTextAlignment(.center) }
                        if !p.sharedGroups.isEmpty {
                            Text(p.sharedGroups.map { "\($0.emoji ?? "") \($0.name)" }.joined(separator: "  ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                if !p.interviews.isEmpty {
                    Section("Doğum günü röportajları 🎤") {
                        ForEach(interviewQuestions.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(interviewQuestions[i]).font(.subheadline.bold())
                                ForEach(p.interviews) { iv in
                                    if i < iv.answers.count {
                                        HStack(alignment: .top) {
                                            Text(String(iv.year)).font(.caption.bold()).foregroundStyle(Color.accentColor).frame(width: 40, alignment: .leading)
                                            Text(iv.answers[i]).font(.subheadline)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                ForEach(categories) { c in
                    let answered = c.items.filter { !(p.answers[$0.key] ?? "").isEmpty }
                    if !answered.isEmpty {
                        Section(c.category) {
                            ForEach(answered) { q in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(q.text).font(.caption).foregroundStyle(.secondary)
                                    Text(p.answers[q.key] ?? "")
                                }
                            }
                        }
                    }
                }
                if p.answers.isEmpty && p.user.id != app.me?.id {
                    Text("\(p.user.displayName) henüz profil sorularını cevaplamamış.").foregroundStyle(.secondary)
                }
            } else { ProgressView() }
        }
        .navigationTitle(profile?.user.displayName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                profile = try await APIClient.shared.get("/api/users/\(userId)")
                categories = try await APIClient.shared.get("/api/content/profile-questions")
                interviewQuestions = try await APIClient.shared.get("/api/content/interview-questions")
            } catch { self.error = error.localizedDescription }
        }
        .errorAlert($error)
    }
}

struct GroupSettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var confirmLeave = false
    @State private var error: String?

    var body: some View {
        Form {
            if let g = app.currentGroup {
                if g.isAdmin {
                    Section("Grup") {
                        HStack {
                            TextField("🫶", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                            TextField("Ad", text: $name)
                        }
                        Button("Kaydet") { update(["name": name, "emoji": emoji]) }
                    }
                }
                Section {
                    LabeledContent("Davet kodu", value: g.inviteCode)
                    Button("Kodu kopyala") { UIPasteboard.general.string = g.inviteCode }
                    if g.isAdmin {
                        Button("Yeni kod üret") { regenerate() }
                    }
                } footer: {
                    Text("Yeni kod üretirsen eski kod çalışmaz.")
                }
                if g.isAdmin {
                    Section("Üyeler") {
                        ForEach(app.members.filter { $0.id != app.me?.id }) { m in
                            HStack {
                                Text(m.displayName)
                                Spacer()
                                Menu(m.role == "admin" ? "Yönetici" : "Üye") {
                                    Button(m.role == "admin" ? "Üye yap" : "Yönetici yap") { setRole(m, m.role == "admin" ? "member" : "admin") }
                                    Button("Gruptan çıkar", role: .destructive) { remove(m) }
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Gruptan ayrıl", role: .destructive) { confirmLeave = true }
                }
            }
        }
        .navigationTitle("Grup ayarları")
        .onAppear { name = app.currentGroup?.name ?? ""; emoji = app.currentGroup?.emoji ?? "" }
        .confirmationDialog("Gruptan ayrılmak istediğine emin misin?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Ayrıl", role: .destructive) { leave() }
        }
        .errorAlert($error)
    }

    private func update(_ body: [String: Any]) {
        Task {
            do {
                let _: FriendGroup = try await APIClient.shared.patch("/api/groups/\(app.groupId)", body)
                try await app.loadGroups()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func regenerate() {
        Task {
            do {
                let _: FriendGroup = try await APIClient.shared.post("/api/groups/\(app.groupId)/invite/regenerate")
                try await app.loadGroups()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func setRole(_ m: Member, _ role: String) {
        Task {
            do {
                let _: OKResponse = try await APIClient.shared.post("/api/groups/\(app.groupId)/members/\(m.id)/role", ["role": role])
                await app.loadMembers()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func remove(_ m: Member) {
        Task {
            do {
                try await APIClient.shared.delete("/api/groups/\(app.groupId)/members/\(m.id)")
                await app.loadMembers()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func leave() {
        Task {
            do {
                try await APIClient.shared.delete("/api/groups/\(app.groupId)/members/me")
                app.currentGroupId = nil
                try await app.loadGroups()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ChangePasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var next = ""
    @State private var error: String?

    var body: some View {
        Form {
            SecureField("Mevcut şifre", text: $current).textContentType(.password)
            SecureField("Yeni şifre (en az 8 karakter)", text: $next).textContentType(.newPassword)
        }
        .navigationTitle("Şifre değiştir")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") {
                    Task {
                        do {
                            let _: OKResponse = try await APIClient.shared.post("/api/auth/change-password", ["currentPassword": current, "newPassword": next])
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(current.isEmpty || next.count < 8)
            }
        }
        .errorAlert($error)
    }
}
