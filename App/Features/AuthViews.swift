import SwiftUI
import UIKit

struct AuthView: View {
    @EnvironmentObject var app: AppState
    @State private var isRegister = false
    @State private var username = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var hasBirthday = true
    @State private var birthday = Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    @State private var busy = false
    @State private var error: String?
    @State private var showServer = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 8) {
                        ZStack {
                            Circle().fill(Theme.warm).frame(width: 96, height: 96)
                            Text("🫶").font(.system(size: 48))
                        }
                        Text("Dost Bağı").font(.largeTitle.bold())
                        Text("Arkadaşlığınızın ortak hafızası").foregroundStyle(.secondary)
                    }
                    .padding(.top, 30)

                    Picker("", selection: $isRegister) {
                        Text("Giriş yap").tag(false)
                        Text("Hesap aç").tag(true)
                    }
                    .pickerStyle(.segmented)

                    VStack(spacing: 12) {
                        if isRegister {
                            TextField("Adın (arkadaşların böyle görecek)", text: $displayName)
                                .textContentType(.name)
                        }
                        TextField("Kullanıcı adı", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                        SecureField("Şifre (en az 8 karakter)", text: $password)
                            .textContentType(isRegister ? .newPassword : .password)
                    }
                    .textFieldStyle(.roundedBorder)

                    if isRegister {
                        VStack(alignment: .leading) {
                            Toggle("Doğum günümü ekle", isOn: $hasBirthday)
                            if hasBirthday {
                                DatePicker("Doğum günü", selection: $birthday, in: ...Date(), displayedComponents: .date)
                                    .environment(\.locale, DateFmt.locale)
                            }
                            Text("Doğum gününde arkadaşların sana video hazırlar, sen de yıllık röportajını cevaplarsın.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        submit()
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(.white) }
                            Text(isRegister ? "Hesap aç" : "Giriş yap").bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || username.count < 3 || password.count < (isRegister ? 8 : 1) || (isRegister && displayName.isEmpty))

                    Button("Sunucu ayarları") { showServer = true }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .errorAlert($error)
            .sheet(isPresented: $showServer) { NavigationStack { ServerSettingsView() } }
        }
    }

    private func submit() {
        busy = true
        Task {
            defer { busy = false }
            do {
                if isRegister {
                    try await app.register(username: username, password: password, displayName: displayName, birthday: hasBirthday ? birthday : nil)
                } else {
                    try await app.login(username: username, password: password)
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct GroupOnboardingView: View {
    @EnvironmentObject var app: AppState
    @State private var code = ""
    @State private var name = ""
    @State private var emoji = "🫶"
    @State private var busy = false
    @State private var error: String?
    var onDone: (() -> Void)? = nil

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Merhaba \(app.me?.displayName ?? "")! 👋").font(.title2.bold())
                    Text("Bir arkadaşın seni davet ettiyse kodu gir. Ya da yeni bir grup kur, kodu arkadaşlarına gönder.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            Section("Davet koduyla katıl") {
                TextField("Ör. K7M2PQ9X", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button("Gruba katıl") { join() }
                    .disabled(code.count < 6 || busy)
            }
            Section("Yeni grup kur") {
                HStack {
                    TextField("🫶", text: $emoji).frame(width: 44).multilineTextAlignment(.center)
                    TextField("Grup adı (ör. Lise Tayfası)", text: $name)
                }
                Button("Grubu kur") { create() }
                    .disabled(name.isEmpty || busy)
            }
            if app.groups.isEmpty {
                Section {
                    Button("Çıkış yap", role: .destructive) { Task { await app.logout() } }
                }
            }
        }
        .navigationTitle("Grubun")
        .errorAlert($error)
        .overlay { if busy { LoadingOverlay(text: "Bekle...") } }
    }

    private func join() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let g: FriendGroup = try await APIClient.shared.post("/api/groups/join", ["code": code])
                try await app.loadGroups()
                app.selectGroup(g.id)
                onDone?()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func create() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let g: FriendGroup = try await APIClient.shared.post("/api/groups", ["name": name, "emoji": emoji.isEmpty ? "🫶" : emoji])
                try await app.loadGroups()
                app.selectGroup(g.id)
                onDone?()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ServerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var override = ServerLocator.shared.manualOverride ?? ""
    @State private var status = ""
    @State private var checking = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Şu anki adres", value: ServerLocator.shared.cachedURL?.absoluteString ?? "bulunamadı")
                    .font(.footnote)
                Button {
                    check()
                } label: {
                    HStack { Text("Adresi yeniden bul ve dene"); if checking { Spacer(); ProgressView() } }
                }
                if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Uygulama sunucunun adresini kendiliğinden bulur. Elle bir şey yapman gerekmez.")
            }
            Section {
                TextField("https://...", text: $override)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } header: {
                Text("Elle adres (isteğe bağlı)")
            } footer: {
                Text("Sadece kalıcı bir alan adı kurduysanız doldurun. Boş bırakınca otomatik bulmaya döner.")
            }
        }
        .navigationTitle("Sunucu")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Kaydet") {
                    ServerLocator.shared.manualOverride = override
                    dismiss()
                }
            }
        }
    }

    private func check() {
        checking = true
        Task {
            defer { checking = false }
            let saved = ServerLocator.shared.manualOverride
            ServerLocator.shared.manualOverride = override
            if let url = await ServerLocator.shared.refresh() {
                do {
                    let (data, _) = try await URLSession.shared.data(from: url.appendingPathComponent("api/health"))
                    status = String(data: data, encoding: .utf8)?.contains("\"ok\":true") == true ? "Bağlantı tamam ✅ \(url.absoluteString)" : "Sunucu beklenmedik yanıt verdi."
                } catch {
                    status = "Ulaşılamadı: \(error.localizedDescription)"
                }
            } else {
                status = "Adres bulunamadı. İnternetini kontrol et."
            }
            ServerLocator.shared.manualOverride = saved
        }
    }
}
