import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppState: ObservableObject {
    @Published var me: UserLite?
    @Published var groups: [FriendGroup] = []
    @Published var currentGroupId: String? {
        didSet { UserDefaults.standard.set(currentGroupId, forKey: "currentGroupId") }
    }
    @Published var isLoggedIn: Bool = APIClient.shared.token != nil
    @Published var isBootstrapping = true
    @Published var members: [Member] = []

    /// Grup değişince ya da bir şey eklenince ekranların yenilenmesi için artan sayaç.
    @Published var refreshTick = 0

    init() {
        currentGroupId = UserDefaults.standard.string(forKey: "currentGroupId")
        APIClient.shared.onUnauthorized = { [weak self] in
            Task { @MainActor in self?.signOutLocally() }
        }
    }

    var currentGroup: FriendGroup? {
        groups.first { $0.id == currentGroupId } ?? groups.first
    }

    var groupId: String { currentGroup?.id ?? "" }

    func bootstrap() async {
        defer { isBootstrapping = false }
        guard APIClient.shared.token != nil else { isLoggedIn = false; return }
        do {
            me = try await APIClient.shared.get("/api/me")
            isLoggedIn = true
            try await loadGroups()
        } catch let e as APIError where e.status == 401 {
            signOutLocally()
        } catch {
            // Çevrimdışı: oturum açık kalır, ekranlar tekrar dener.
        }
    }

    func loadGroups() async throws {
        groups = try await APIClient.shared.get("/api/groups")
        if currentGroupId == nil || !groups.contains(where: { $0.id == currentGroupId }) {
            currentGroupId = groups.first?.id
        }
        await loadMembers()
    }

    func loadMembers() async {
        guard let gid = currentGroup?.id else { members = []; return }
        if let detail: GroupDetail = try? await APIClient.shared.get("/api/groups/\(gid)") {
            members = detail.members
        }
    }

    func selectGroup(_ id: String) {
        currentGroupId = id
        refreshTick += 1
        Task { await loadMembers() }
    }

    func login(username: String, password: String) async throws {
        let r: AuthResponse = try await APIClient.shared.post("/api/auth/login", ["username": username, "password": password, "device": UIDevice.current.name])
        await finishAuth(r)
    }

    func register(username: String, password: String, displayName: String, birthday: Date?) async throws {
        var body: [String: Any] = ["username": username, "password": password, "displayName": displayName, "device": UIDevice.current.name]
        if let b = birthday { body["birthday"] = DateFmt.dayString(b) }
        let r: AuthResponse = try await APIClient.shared.post("/api/auth/register", body)
        await finishAuth(r)
    }

    private func finishAuth(_ r: AuthResponse) async {
        APIClient.shared.setToken(r.token)
        me = r.user
        isLoggedIn = true
        try? await loadGroups()
        Notifications.scheduleWeeklyReminders()
    }

    func logout() async {
        let _: OKResponse? = try? await APIClient.shared.post("/api/auth/logout")
        signOutLocally()
    }

    func signOutLocally() {
        APIClient.shared.setToken(nil)
        me = nil
        groups = []
        members = []
        isLoggedIn = false
    }

    func refreshMe() async {
        if let u: UserLite = try? await APIClient.shared.get("/api/me") { me = u }
    }

    func bump() { refreshTick += 1 }
}
