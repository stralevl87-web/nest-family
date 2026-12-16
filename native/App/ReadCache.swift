import Foundation
import NestCore

/// Private, disposable and excluded from device backups by the Caches location.
/// File protection is applied to the atomic replacement, not just the directory.
struct ReadCache {
    enum CacheError: Error { case invalidSnapshot, oversized }
    private let limit = 20 * 1024 * 1024
    private func file() throws -> URL {
        try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("nest-read-v1.json", isDirectory: false)
    }
    func load(scope: UUID, now: Date = Date()) throws -> NestReadSnapshot? {
        let url = try file()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= limit else { throw CacheError.oversized }
        let data = try Data(contentsOf: url)
        guard data.count <= limit else { throw CacheError.oversized }
        let snapshot = try JSONDecoder().decode(NestReadSnapshot.self, from: data)
        guard snapshot.usable(scope: scope, now: now) else { return nil }
        return snapshot
    }
    func save(_ snapshot: NestReadSnapshot) throws {
        guard snapshot.usable(scope: snapshot.scope) else { throw CacheError.invalidSnapshot }
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= limit else { throw CacheError.oversized }
        try data.write(to: file(), options: [.atomic, .completeFileProtection])
    }
    func clear() throws {
        let url = try file()
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
