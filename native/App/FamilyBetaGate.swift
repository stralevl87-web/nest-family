#if DEBUG
import SwiftUI
import NestCore

/// Real family beta, distinct from demo App Group and old read-only cache.
/// Credentials stay in memory; local edits survive relaunch in scoped storage.
/// Only an explicit confirmed Sync action can write to Supabase.
@MainActor
final class FamilyBetaSession: ObservableObject {
    let identity: NestAccountIdentity
    let workspace: NestLocalWorkspace
    private let cloud: NestCloud
    private let transport: NestPreparedCloudTransport
    private var session: NestStoredSession
    @Published private(set) var pending = 0
    @Published private(set) var conflict: NestStoredConflict?
    @Published private(set) var status = "Семейная копия загружена"
    private(set) var closed = false

    private init(identity: NestAccountIdentity, workspace: NestLocalWorkspace, cloud: NestCloud,
                 transport: NestPreparedCloudTransport, session: NestStoredSession) {
        self.identity = identity; self.workspace = workspace; self.cloud = cloud
        self.transport = transport; self.session = session
    }

    static func connect(email: String, password: String) async throws -> FamilyBetaSession {
        let project = "https://hpwdogwajcpoirekmnep.supabase.co"
        let cloud = try NestCloud(project: project, publicKey: "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF")
        let auth = try await cloud.signIn(email: email, password: password)
        let family = try await cloud.familyScope(token: auth.accessToken)
        let identity = try NestAccountIdentity(project: project, authenticatedSession: auth, familyID: family)
        let raw = try await cloud.readScoped(family: family, token: auth.accessToken)
        let stored = NestStoredSession(session: auth)
        let transport = try NestPreparedCloudTransport.scoped(cloud: cloud, identity: identity, stored: stored)
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("NestFamilyBetaV1", isDirectory: true)
        let workspace = NestLocalWorkspace(root: root, identity: identity, transport: transport)
        _ = try await workspace.acceptRead(raw)
        let result = FamilyBetaSession(identity: identity, workspace: workspace, cloud: cloud, transport: transport, session: stored)
        try await result.inspect()
        return result
    }

    func access(_ operation: (NestLocalWorkspace) async throws -> [NestVisibleRecord]) async throws -> [NestVisibleRecord] {
        guard !closed else { throw NestCloudError.sessionRejected }
        let rows = try await operation(workspace)
        try await inspect()
        return rows
    }
    func inspect() async throws {
        let backup = try await workspace.backup()
        pending = backup.outbox.pending.count
        conflict = backup.outbox.conflict
    }
    private func checkScope() async throws -> UUID {
        guard !closed, let family = identity.familyID else { throw NestCloudError.unauthorized }
        if session.needsRefresh() {
            do {
                let next = try await cloud.refresh(refreshToken: session.session.refreshToken)
                guard identity.matchesRenewal(next) else { await close(); throw NestCloudError.sessionRejected }
                session = .init(session: next)
                try await transport.installRenewedSession(session)
            } catch NestCloudError.sessionRejected {
                await close()
                throw NestCloudError.sessionRejected
            }
        }
        do {
            guard try await cloud.familyScope(token: session.session.accessToken) == family else {
                await close(); throw NestCloudError.unauthorized
            }
        } catch NestCloudError.unauthorized {
            await close()
            throw NestCloudError.unauthorized
        }
        return family
    }
    func refresh() async throws -> [NestVisibleRecord] {
        let family = try await checkScope()
        let raw = try await cloud.readScoped(family: family, token: session.session.accessToken)
        let rows = try await workspace.acceptRead(raw)
        try await inspect()
        status = "Облачная копия обновлена. Локальные изменения сохранены."
        return rows
    }
    func sync() async throws -> [NestVisibleRecord] {
        _ = try await checkScope()
        let result = try await workspace.syncCycle()
        try await inspect()
        status = result.conflict == nil ? "Подтверждено: \(result.accepted). В очереди: \(pending)." : "Обнаружен конфликт. Требуется выбор версии."
        return result.rows
    }
    func resolve(_ reviewed: NestStoredConflict, remote: Bool) async throws -> [NestVisibleRecord] {
        let rows = try await refresh()
        guard let row = rows.first(where: { $0.id == reviewed.operation.id }),
              let remoteRecord = row.remote, remoteRecord.baseRevision == (try reviewed.revision)
        else { throw NestCloudError.invalidResponse }
        let choice: NestConflictChoice = remote ? .useRemote : .submitReviewedPayload((reviewed.stagedDraft ?? reviewed.operation).payload)
        let next = try await workspace.resolveConflict(nonce: reviewed.operation.nonce, reviewedResponse: reviewed.rawResponse, choice: choice)
        try await inspect()
        status = remote ? "Сохранена серверная версия." : "Локальная версия ожидает явной отправки."
        return next
    }
    func close() async {
        closed = true
        await transport.invalidate()
    }
}

@MainActor
struct FamilyBetaGate: View {
    let exit: () -> Void
    @State private var account: FamilyBetaSession?
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        if let account {
            ModernDashboardFixture(family: account, exit: {
                Task { await account.close(); self.account = nil; exit() }
            })
        } else {
            NavigationStack {
                Form {
                    Section("Семейная бета") {
                        Label("Реальные данные", systemImage: "exclamationmark.shield")
                        Text("Вход и обновление только читают облако. Редактирование сохраняется в отдельную локальную очередь. Отправка в семейную базу — исключительно после подтверждения в настройках. Для проверки создавайте отдельные тестовые задачи.").font(.footnote)
                    }
                    Section("Вход") {
                        TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Пароль", text: $password)
                        Button("Загрузить семейную копию") {
                            let pass = password; password = ""; busy = true; error = nil
                            Task {
                                defer { busy = false }
                                do { account = try await FamilyBetaSession.connect(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: pass) }
                                catch { self.error = error.localizedDescription }
                            }
                        }.disabled(busy || email.isEmpty || password.isEmpty)
                        if busy { ProgressView() }
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                    Button("К тестам") { exit() }.disabled(busy)
                }.navigationTitle("NEST · Бета")
            }
        }
    }
}
#endif
