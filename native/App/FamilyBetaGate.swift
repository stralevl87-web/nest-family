#if DEBUG || NEST_FAMILY
import SwiftUI
import NestCore
import Network
#if os(iOS)
import WidgetKit
#endif

/// Real family beta, distinct from demo App Group and old read-only cache.
/// Credentials stay in memory; local edits survive relaunch in scoped storage.
/// Ordinary edits are staged locally and synchronized automatically in the foreground.
@MainActor
final class FamilyBetaSession: ObservableObject, NestExpenseCloudTransport {
    let identity: NestAccountIdentity
    let workspace: NestLocalWorkspace
    let restTimer: RestTimerController
    let drafts: NestDraftStore
    private var lastCloudMarker: String?
    private var lastFullFetch = Date.distantPast
    lazy var viewedFiles = NestFamilyFileCache(root: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory, identity: identity)
    var storageKey: String { "nest.files." + identity.userID.uuidString + "." + identity.storageScope.uuidString }
    let attachmentDrafts: NestAttachmentDraftStore
    @Published private(set) var dayProfile: String = ""
    private var profileKey: String { "nest.day.profile." + identity.projectHost + "." + identity.userID.uuidString.lowercased() }
    var personalFilter: String { ["a","d"].contains(dayProfile) ? dayProfile + "+g" : "all" }
    func selectDayProfile(_ profile: String) {
        guard ["a","d"].contains(profile) else { return }
        dayProfile = profile
        UserDefaults.standard.set(profile, forKey: profileKey)
        #if os(iOS)
        Task { if let rows = try? await workspace.restore(), !closed { publish(rows) } }
        #endif
    }
    private let cloud: NestCloud
    private let transport: NestPreparedCloudTransport
    private var session: NestStoredSession
    private var checkingScope = false
    @Published private(set) var networkAvailable = true
    private let networkMonitor = NWPathMonitor()
    @Published private(set) var expenseModel: ExpenseDemoModel?
    @Published private(set) var pending = 0
    @Published private(set) var conflict: NestStoredConflict?
    @Published private(set) var status = "Семейная копия загружена"
    @Published private(set) var closed = false
    private static let vault = SessionVault(service: "com.stralevl87.nest.family.auth.v2")
    private static let restoreKey = "nest.family.auth.restoreAllowed.v2"
    @Published private(set) var persistenceWarning = false
    #if os(iOS)
    private var widgetPublicationGeneration = UUID()
    private var forceWidgetReload = false
    #endif

    private init(identity: NestAccountIdentity, workspace: NestLocalWorkspace, cloud: NestCloud,
                 transport: NestPreparedCloudTransport, session: NestStoredSession, drafts: NestDraftStore, attachmentDrafts: NestAttachmentDraftStore) {
        self.identity = identity; self.workspace = workspace; self.cloud = cloud
        self.restTimer = RestTimerController(identity: identity)
        self.drafts = drafts
        self.attachmentDrafts = attachmentDrafts
        self.transport = transport; self.session = session
        let saved = UserDefaults.standard.string(forKey: profileKey) ?? ""
        dayProfile = ["a","d"].contains(saved) ? saved : ""
        networkMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkAvailable = online }
        }
        networkMonitor.start(queue: DispatchQueue(label: "nest.network.monitor"))
    }

    private static let project = "https://hpwdogwajcpoirekmnep.supabase.co"
    private static let publicKey = "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF"
    private static func api() throws -> NestCloud {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        return try NestCloud(project: project, publicKey: publicKey,
            session: URLSession(configuration: config))
    }
    private static func save(_ stored: NestStoredSession) -> Bool {
        do {
            try vault.save(stored)
            UserDefaults.standard.set(true, forKey: restoreKey)
            return true
        } catch {
            UserDefaults.standard.set(false, forKey: restoreKey)
            return false
        }
    }
    static func forgetSession() {
        UserDefaults.standard.set(false, forKey: restoreKey)
        try? vault.clear()
        #if os(iOS)
        let shared = UserDefaults(suiteName: WidgetSnapshot.group)
        shared?.removeObject(forKey: WidgetSnapshot.storageKey)
        shared?.removeObject(forKey: NestFamilyWidgetSnapshot.key)
        shared?.removeObject(forKey: NestExpenseWidgetSnapshot.key)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
    static func connect(email: String, password: String) async throws -> FamilyBetaSession {
        forgetSession()
        let cloud = try api()
        let auth = try await cloud.signIn(email: email, password: password)
        let stored = NestStoredSession(session: auth)
        return try await open(cloud: cloud, stored: stored)
    }
    static func restoreSession() async throws -> FamilyBetaSession? {
        guard UserDefaults.standard.bool(forKey: restoreKey) else { return nil }
        guard var stored = try vault.load() else { forgetSession(); return nil }
        let cloud = try api()
        do {
            if stored.needsRefresh() {
                let auth = try await cloud.refresh(refreshToken: stored.session.refreshToken)
                guard let old = stored.session.user?.id, let new = auth.user?.id,
                    UUID(uuidString: old) != nil, UUID(uuidString: old) == UUID(uuidString: new)
                else { throw NestCloudError.sessionRejected }
                stored = try stored.renewed(with: auth)
                _ = save(stored)
            }
            return try await open(cloud: cloud, stored: stored)
        } catch NestCloudError.sessionRejected {
            forgetSession(); throw NestCloudError.sessionRejected
        } catch NestCloudError.unauthorized {
            forgetSession(); throw NestCloudError.unauthorized
        } catch let error as URLError where offlineError(error) {
            guard let family = stored.offlineFamily() else { throw error }
            return try await open(cloud: cloud, stored: stored, cachedFamily: family)
        }
    }
    private static func offlineError(_ error: URLError) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .timedOut,
         .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
         .internationalRoamingOff, .dataNotAllowed].contains(error.code)
    }
    private static func open(cloud: NestCloud, stored: NestStoredSession, cachedFamily: UUID? = nil) async throws -> FamilyBetaSession {
        let auth = stored.session
        let family: UUID
        let raw: Data?
        let verified: NestStoredSession
        if let cachedFamily {
            guard stored.offlineFamily() == cachedFamily else { throw NestCloudError.unauthorized }
            family = cachedFamily; raw = nil; verified = stored
        } else {
            family = try await cloud.familyScope(token: auth.accessToken)
            guard stored.verifiedFamilyID == nil || stored.verifiedFamilyID == family
            else { throw NestCloudError.unauthorized }
            raw = try await cloud.readScoped(family: family, token: auth.accessToken)
            verified = stored.markingVerifiedFamily(family)
        }
        let identity = try NestAccountIdentity(project: project, authenticatedSession: auth, familyID: family)
        let transport = try NestPreparedCloudTransport.scoped(cloud: cloud, identity: identity, stored: verified)
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("NestFamilyWorkspaceV2", isDirectory: true)
        let workspace = NestLocalWorkspace(root: root, identity: identity, transport: transport)
        let rows: [NestVisibleRecord]
        if let raw {
            rows = try await workspace.acceptRead(raw)
        } else {
            let backup = try await workspace.backup()
            guard backup.snapshot != nil else { throw NestCloudError.invalidResponse }
            rows = try backup.preview(identity: identity)
        }
        let result = FamilyBetaSession(identity: identity, workspace: workspace, cloud: cloud, transport: transport, session: verified, drafts: NestDraftStore(root: root, identity: identity), attachmentDrafts: NestAttachmentDraftStore(root: root, identity: identity))
        try await result.inspect()
        guard let id = auth.user?.id, let account = UUID(uuidString: id) else { throw NestCloudError.unauthorized }
        result.expenseModel = ExpenseDemoModel(familySession: result, family: family, account: account)
        if cachedFamily == nil { result.persistenceWarning = !save(verified) }
        else { result.status = "Офлайн · локальная семейная копия" }
        result.publish(rows)
        return result
    }
    private func publish(_ rows: [NestVisibleRecord]) {
        #if os(iOS)
        guard !closed else { return }
        let generation = UUID()
        widgetPublicationGeneration = generation
        let profile = dayProfile
        // Do the recurrence calculation off the UI actor. The newest
        // projection wins and a closed account may never publish.
        Task { [weak self] in
            let view = await Task.detached(priority: .utility) {
                NestFamilyWidgetSnapshot.days(rows: rows, profile: profile)
            }.value
            guard let self, !self.closed, self.widgetPublicationGeneration == generation else { return }
            self.commitWidgetProjection(view)
        }
        #endif
    }

    #if os(iOS)
    func refreshWidgets(_ rows: [NestVisibleRecord]) {
        forceWidgetReload = true
        publish(rows)
    }

    private func commitWidgetProjection(_ days: [NestFamilyWidgetSnapshot]) {
        guard let shared = UserDefaults(suiteName: WidgetSnapshot.group), let view = days.first else { return }
        let previous = shared.data(forKey: NestFamilyWidgetSnapshot.key)
            .flatMap { try? JSONDecoder().decode([NestFamilyWidgetSnapshot].self, from: $0) }
        if !forceWidgetReload, let previous, days.count == previous.count,
           !zip(days, previous).contains(where: { $0.0.shouldReplace($0.1) }) { return }
        guard let projection = try? JSONEncoder().encode(days) else { return }
        shared.set(projection, forKey: NestFamilyWidgetSnapshot.key)
        if let data = try? JSONEncoder().encode(view.summary) { shared.set(data, forKey: WidgetSnapshot.storageKey) }
        forceWidgetReload = false
        for kind in ["NestTodaySummary", "NestFamilySchedule", "NestFavoriteFolders"] {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }
    #endif

    func access(_ operation: (NestLocalWorkspace) async throws -> [NestVisibleRecord]) async throws -> [NestVisibleRecord] {
        guard !closed else { throw NestCloudError.sessionRejected }
        _ = try await operation(workspace)
        guard !closed else { throw NestCloudError.sessionRejected }
        let rows = try await currentProjection()
        publish(rows)
        return rows
    }
    func inspect() async throws { _ = try await currentProjection() }

    private func currentProjection() async throws -> [NestVisibleRecord] {
        let backup = try await workspace.backup()
        guard !closed else { throw NestCloudError.sessionRejected }
        pending = backup.outbox.pending.count
        conflict = backup.outbox.conflict
        return try NestOfflineProjection.rows(scope: identity.storageScope, snapshot: backup.snapshot, queue: backup.outbox)
    }
    private func checkScope() async throws -> UUID {
        guard !closed, let family = identity.familyID else { throw NestCloudError.unauthorized }
        while checkingScope {
            try await Task.sleep(nanoseconds: 100_000_000)
            guard !closed else { throw NestCloudError.sessionRejected }
        }
        try Task.checkCancellation()
        checkingScope = true; defer { checkingScope = false }
        if session.needsRefresh() {
            do {
                let next = try await cloud.refresh(refreshToken: session.session.refreshToken)
                guard !closed, identity.matchesRenewal(next) else { await close(); throw NestCloudError.sessionRejected }
                session = try session.renewed(with: next)
                persistenceWarning = !Self.save(session)
                try await transport.installRenewedSession(session)
            } catch NestCloudError.sessionRejected {
                await close()
                throw NestCloudError.sessionRejected
            } catch NestCloudError.unauthorized {
                await close()
                throw NestCloudError.unauthorized
            }
        }
        do {
            guard try await cloud.familyScope(token: session.session.accessToken) == family, !closed else {
                await close(); throw NestCloudError.unauthorized
            }
        } catch NestCloudError.unauthorized {
            await close()
            throw NestCloudError.unauthorized
        }
        if session.verifiedFamilyID != family ||
            session.familyVerifiedAt.map({ Date().timeIntervalSince($0) >= 12 * 3600 }) != false {
            session = session.markingVerifiedFamily(family)
            persistenceWarning = !Self.save(session)
        }
        return family
    }
    func refresh() async throws -> [NestVisibleRecord] {
        let family = try await checkScope()
        let raw = try await cloud.readScoped(family: family, token: session.session.accessToken)
        lastCloudMarker = nil
        let rows = try await workspace.acceptRead(raw)
        try await inspect()
        status = "Облачная копия обновлена. Локальные изменения сохранены."
        publish(rows)
        return rows
    }
    func sync() async throws -> [NestVisibleRecord] {
        let channel = try await attachmentTransport()
        var marker: String?
        if pending == 0 && conflict == nil { marker = try? await channel.changeMarker() }
        guard !closed else { throw NestCloudError.sessionRejected }
        // Probe before the full read. Never suppress local writes, unconfirmed receipts
        // or a periodic full reconciliation. Older servers still use the full cycle.
        if let marker, marker == lastCloudMarker, Date().timeIntervalSince(lastFullFetch) < 300,
           pending == 0, conflict == nil {
            let rows = try await currentProjection()
            if rows.allSatisfy({ $0.status == .cloudCopy }) {
                publish(rows)
                return rows
            }
        }
        lastCloudMarker = nil
        let result = try await workspace.syncCycle()
        if result.accepted == 0 && result.remaining == 0 && result.conflict == nil {
            lastCloudMarker = marker
            lastFullFetch = Date()
        }
        let rows = try await currentProjection()
        status = conflict == nil ? "Подтверждено: \(result.accepted). В очереди: \(pending)." : "Обнаружен конфликт. Требуется выбор версии."
        publish(rows)
        return rows
    }
    func resolve(_ reviewed: NestStoredConflict, remote: Bool) async throws -> [NestVisibleRecord] {
        let rows = try await refresh()
        guard let row = rows.first(where: { $0.id == reviewed.operation.id }),
              let remoteRecord = row.remote, remoteRecord.baseRevision == (try reviewed.revision)
        else { throw NestCloudError.invalidResponse }
        let choice: NestConflictChoice = remote ? .useRemote : .submitReviewedPayload((reviewed.stagedDraft ?? reviewed.operation).payload)
        let next = try await workspace.resolveConflict(nonce: reviewed.operation.nonce, reviewedResponse: reviewed.rawResponse, choice: choice)
        try await inspect()
        status = remote ? "Сохранена серверная версия." : "Локальная версия сохранена в очереди."
        publish(next)
        return next
    }
    private func expenseTransport(family: UUID) async throws -> NestExpenseRPCTransport {
        let scope = try await checkScope()
        guard !closed, scope == family, let id = session.session.user?.id,
              let account = UUID(uuidString: id) else { throw NestCloudError.unauthorized }
        return try NestExpenseRPCTransport(project: URL(string: "https://hpwdogwajcpoirekmnep.supabase.co")!,
            publicKey: "sb_publishable_qtMC2CVMVtwSKCcNj1IeZA_CuLflDeF", family: scope, account: account, session: session.session)
    }
    func read(family: UUID) async throws -> NestExpenseCloudSnapshot {
        let rpc = try await expenseTransport(family: family)
        let snapshot = try await rpc.read(family: family)
        guard !closed else { throw NestCloudError.sessionRejected }
        return snapshot
    }
    func write(_ request: NestExpenseCloudWrite) async throws -> NestExpenseCloudReply {
        let rpc = try await expenseTransport(family: request.family)
        let reply = try await rpc.write(request)
        guard !closed else { throw NestCloudError.sessionRejected }
        return reply
    }
    func readAvailability() async throws -> [NestAvailabilityRecord] {
        guard let scope = identity.familyID else { throw NestCloudError.unauthorized }
        let rpc = try await expenseTransport(family: scope)
        let records = try await rpc.readAvailability()
        guard !closed else { throw NestCloudError.sessionRejected }
        return records
    }

    func writeAvailability(id: UUID, base: Int, block: NestBusyBlock?) async throws {
        guard let scope = identity.familyID else { throw NestCloudError.unauthorized }
        let rpc = try await expenseTransport(family: scope)
        _ = try await rpc.writeAvailability(id: id, base: base, block: block)
        guard !closed else { throw NestCloudError.sessionRejected }
    }

    private var categoryCacheKey: String {
        "nest.category.layouts." + identity.projectHost + "." + identity.storageScope.uuidString.lowercased() + "." + identity.userID.uuidString.lowercased()
    }
    func cachedCategoryLayouts() -> [NestCategoryLayout] {
        guard !closed, let data = UserDefaults.standard.data(forKey: categoryCacheKey),
              let layouts = try? JSONDecoder().decode([NestCategoryLayout].self, from: data),
              layouts.allSatisfy({ (try? $0.validate()) != nil }) else { return [] }
        return layouts
    }
    func readCategoryLayouts() async throws -> [NestCategoryLayout] {
        guard let scope = identity.familyID else { throw NestCloudError.unauthorized }
        let rpc = try await expenseTransport(family: scope)
        let values = try await rpc.readCategoryLayouts()
        guard !closed else { throw NestCloudError.sessionRejected }
        if let data = try? JSONEncoder().encode(values) { UserDefaults.standard.set(data, forKey: categoryCacheKey) }
        return values
    }
    func writeCategoryLayout(_ layout: NestCategoryLayout) async throws -> NestCategoryLayout {
        guard let scope = identity.familyID else { throw NestCloudError.unauthorized }
        let rpc = try await expenseTransport(family: scope)
        let saved = try await rpc.writeCategoryLayout(layout)
        guard !closed else { throw NestCloudError.sessionRejected }
        var values = cachedCategoryLayouts().filter { $0.space != saved.space }
        values.append(saved)
        if let data = try? JSONEncoder().encode(values) { UserDefaults.standard.set(data, forKey: categoryCacheKey) }
        return saved
    }

    func attachmentTransport() async throws -> NestAttachmentTransport {
        let family = try await checkScope()
        guard !closed else { throw NestCloudError.sessionRejected }
        return try NestAttachmentTransport(project: URL(string: Self.project)!, key: Self.publicKey,
            family: family, account: identity.userID, session: session.session)
    }

    func close() async {
        restTimer.close()
        networkMonitor.cancel()
        closed = true
        Self.forgetSession()
        try? await viewedFiles.clear()
        await expenseModel?.closeConnection()
        expenseModel = nil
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
    @State private var attemptedRestore = false
    @State private var quickExpenseRequest: UUID?
    @State private var widgetOwner: String?
    @State private var widgetRequest: NestFamilyWidgetRequest?
    var body: some View {
        Group { content }
            .task { await restoreOnce() }
            .onOpenURL { url in
                if NestExpenseQuickRoute.matches(url) { quickExpenseRequest = UUID() }
                else if let owner = NestWidgetRoute.owner(from: url) { widgetOwner = owner }
                else if let route = NestFamilyWidgetRoute(url: url) { widgetRequest = .init(route: route) }
            }
    }
    @ViewBuilder
    private var content: some View {
        if let account {
            #if os(iOS)
            ModernDashboardFixture(family: account, exit: {
                Task { await account.close(); self.account = nil; exit() }
            }, quickExpenseRequest: $quickExpenseRequest, widgetOwner: $widgetOwner, widgetRequest: $widgetRequest)
                .onReceive(account.$closed) { closed in if closed { self.account = nil; widgetRequest = nil; widgetOwner = nil; quickExpenseRequest = nil } }
            #elseif os(macOS)
            MacDashboard(family: account, exit: {
                Task { await account.close(); self.account = nil; exit() }
            })
            .onReceive(account.$closed) { closed in if closed { self.account = nil } }
            #endif
        } else {
            NavigationStack {
                Form {
                    Section("Семейный аккаунт") {
                        Text("Задачи и расходы синхронизируются с семейной базой. Изменения сохраняются локально, даже если связь временно пропадает.").font(.footnote)
                    }
                    Section("Вход") {
                        #if os(iOS)
                        TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        #else
                        TextField("Email", text: $email)
                        #endif
                        SecureField("Пароль", text: $password)
                        Button("Войти в NEST") {
                            let pass = password; password = ""; busy = true; error = nil
                            Task {
                                defer { busy = false }
                                do { account = try await FamilyBetaSession.connect(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: pass) }
                                catch { self.error = error.localizedDescription }
                            }
                        }.disabled(busy || email.isEmpty || password.isEmpty)
                        if busy { ProgressView() }
                        if let error {
                            Text(error).foregroundStyle(.red)
                            Button("Повторить вход из сохранённого сеанса") { Task { await restoreOnce(force: true) } }.disabled(busy)
                        }
                    }
                }.navigationTitle("NEST")
            }
        }
    }
    private func restoreOnce(force: Bool = false) async {
        guard !busy, account == nil, force || !attemptedRestore else { return }
        attemptedRestore = true; busy = true; error = nil
        #if os(iOS)
        if !UserDefaults.standard.bool(forKey: "nest.cleanStart.widgets.v2") {
            let shared = UserDefaults(suiteName: WidgetSnapshot.group)
            shared?.removeObject(forKey: WidgetSnapshot.storageKey)
            shared?.removeObject(forKey: NestFamilyWidgetSnapshot.key)
            shared?.removeObject(forKey: NestExpenseWidgetSnapshot.key)
            shared?.removeObject(forKey: "nest-demo-widget-summary-v1")
            shared?.removeObject(forKey: "nest-demo-workspace-enabled-v1")
            UserDefaults.standard.set(true, forKey: "nest.cleanStart.widgets.v2")
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
        defer { busy = false }
        do { account = try await FamilyBetaSession.restoreSession() }
        catch { self.error = error.localizedDescription }
    }
}
#endif

