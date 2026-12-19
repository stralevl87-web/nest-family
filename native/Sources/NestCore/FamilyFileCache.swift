import Foundation

public actor NestFamilyFileCache {
    private let dir: URL
    private let limit: Int
    public init(root: URL, identity: NestAccountIdentity, limit: Int = 100_000_000) {
        dir = identity.directory(in: root).appendingPathComponent("ViewedFilesV1", isDirectory: true)
        self.limit = max(0,limit)
    }
    private func path(_ file: NestAttachment) -> URL {
        dir.appendingPathComponent(file.entryID.uuidString + "-" + file.id.uuidString)
    }
    private func contents() -> [(URL,Int,Date)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey,.contentModificationDateKey])) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey]),
                  let size = values.fileSize else { return nil }
            return (url,size,values.contentModificationDate ?? .distantPast)
        }
    }
    public func size() -> Int { contents().reduce(0) { $0 + $1.1 } }
    public func clear() throws {
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }
    public func remove(_ file: NestAttachment) { try? FileManager.default.removeItem(at: path(file)) }
    public func get(_ file: NestAttachment) -> Data? {
        guard !file.hidden, let data = try? Data(contentsOf: path(file)), data.count == file.bytes,
              NestAttachmentKind.detect(data) == file.mime else { return nil }
        try? FileManager.default.setAttributes([.modificationDate:Date()], ofItemAtPath: path(file).path)
        return data
    }
    public func put(_ data: Data, file: NestAttachment) throws {
        guard !file.hidden, file.bytes == data.count, data.count <= limit,
              NestAttachmentKind.detect(data) == file.mime else { throw NestCloudError.invalidResponse }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = path(file)
        var used = 0
        for (prior,size,_) in contents().sorted(by: { $0.2 > $1.2 }) where prior != url {
            if used + size + data.count > limit { try FileManager.default.removeItem(at: prior) }
            else { used += size }
        }
        #if os(iOS)
        try data.write(to: url, options: [.atomic,.completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
