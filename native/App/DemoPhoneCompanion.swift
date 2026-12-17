#if DEBUG
import Foundation
import Combine
import WatchConnectivity
import NestCore

/// Only started by the explicit modern demo view. No real cloud access.
final class DemoPhoneCompanion: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = DemoPhoneCompanion()
    static let changed = Notification.Name("NestSyntheticCompanionChanged")
    @Published private(set) var diagnostic = "Сеанс ещё не активирован"

    @MainActor private func inspect(error: Error? = nil) {
        let session = WCSession.default
        diagnostic = "WC: \(session.activationState.rawValue) · пара: \(session.isPaired ? "да" : "нет") · часы установлены: \(session.isWatchAppInstalled ? "да" : "нет") · связь: \(session.isReachable ? "да" : "нет")"
        if let error { diagnostic += " · " + error.localizedDescription }
    }

    @MainActor func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        inspect()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) { Task { @MainActor in self.inspect(error: error) } }
    func sessionDidBecomeInactive(_ session: WCSession) { Task { @MainActor in self.inspect() } }
    func sessionReachabilityDidChange(_ session: WCSession) { Task { @MainActor in self.inspect() } }
    func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in self.inspect() } }
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                 replyHandler: @escaping (Data) -> Void) {
        Task { @MainActor in
            let reply: NestDemoCompanionReply
            do {
                let request = try NestDemoCompanionRequest.decode(messageData)
                if let task = request.task {
                    try await SharedDemoWorkspace.complete(id: task.id, day: task.day,
                        token: task.token, desired: !task.completed)
                    NotificationCenter.default.post(name: Self.changed, object: nil)
                }
                let tasks = try await SharedDemoWorkspace.tasks().prefix(100).map {
                    NestDemoCompanionTask(id: $0.id, title: $0.title, owner: $0.owner,
                        day: $0.day, token: $0.token, completed: $0.completed)
                }
                reply = NestDemoCompanionReply(tasks: tasks)
            } catch {
                reply = NestDemoCompanionReply(tasks: [], error: String(error.localizedDescription.prefix(300)))
            }
            replyHandler((try? reply.encode()) ?? Data())
        }
    }
}
#endif
