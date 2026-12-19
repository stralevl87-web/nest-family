#if DEBUG || NEST_FAMILY
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
import PDFKit
import NestCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private struct AttachmentPreview: Identifiable {
    let attachment: NestAttachment
    let data: Data
    var id: UUID { attachment.id }
}

@MainActor
struct FamilyAttachmentView: View {
    @ObservedObject var family: FamilyBetaSession
    let entry: NestVisibleRecord
    @Environment(\.dismiss) private var dismiss
    @State private var records: [NestAttachment] = []
    @State private var mode = "balanced"
    @State private var review: NestPendingAttachment?
    @State private var notice: String?
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var busy = false
    @State private var error: String?
    @State private var pending: NestPendingAttachment?
    @State private var queueReady = false
    @State private var queueUnreadable = false
    @State private var preview: AttachmentPreview?
    @State private var removing: NestAttachment?
    @State private var showRemoved = false

    private var entryID: UUID? { UUID(uuidString: entry.id) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(entry.record.row.data.title).font(.headline)
                    Picker("Качество фото", selection: $mode) {
                        Text("Экономное").tag("small")
                        Text("Оптимальное").tag("balanced")
                        Text("Оригинал JPEG/PNG").tag("original")
                    }.disabled(busy || pending != nil)
                    Text("PDF сохраняются без изменений. Для HEIC выберите преобразование в JPEG.").font(.caption).foregroundStyle(.secondary)
                    PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                        Label("Добавить фото или скриншот", systemImage: "photo.on.rectangle")
                    }.disabled(busy || pending != nil || !queueReady || queueUnreadable)
                    Button { importing = true } label: { Label("Добавить файл PDF или фото", systemImage: "paperclip") }
                        .disabled(busy || pending != nil || !queueReady || queueUnreadable)
                    Text("До 10 МБ на файл. Незавершённая загрузка сохраняется на этом устройстве.").font(.caption).foregroundStyle(.secondary)
                }
                if let notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                if busy { ProgressView("Загрузка…") }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                if let pending {
                    Section("Ожидает загрузки") {
                        Text(pending.filename)
                        Button("Синхронизировать") { Task { await upload(pending) } }.disabled(busy || !family.networkAvailable)
                        Button("Отменить повтор", role: .destructive) {
                            Task { await discard(pending) }
                        }.disabled(busy)
                    }
                }
                Section("Вложения") {
                    ForEach(records.filter { !$0.hidden }) { item in
                        HStack {
                            Button { Task { await open(item) } } label: {
                                HStack {
                                    Image(systemName: item.mime == .pdf ? "doc.richtext" : "photo")
                                    VStack(alignment: .leading) {
                                        Text(item.filename).lineLimit(2)
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.buttonStyle(.borderless).disabled(busy)
                            Spacer()
                            Button(role: .destructive) { removing = item } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).disabled(busy)
                        }
                    }
                    if records.allSatisfy(\.hidden) && !busy { Text("Пока нет вложений").foregroundStyle(.secondary) }
                    Button("Обновить") { Task { await refresh() } }.disabled(busy)
                }
                if records.contains(where: { $0.hidden }) {
                    Section {
                        DisclosureGroup("Удалённые вложения", isExpanded: $showRemoved) {
                            ForEach(records.filter(\.hidden)) { item in
                                HStack {
                                    Text(item.filename).lineLimit(2)
                                    Spacer()
                                    Button("Восстановить") { Task { await setHidden(item, hidden: false) } }
                                        .buttonStyle(.borderless).disabled(busy)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Вложения")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(busy) }
            }
            .task {
                mode = UserDefaults.standard.string(forKey: family.storageKey + ".mode") ?? "balanced"
                await restorePending()
                await refresh()
                if let pending, family.networkAvailable { await upload(pending) }
            }
            .onChange(of: family.networkAvailable) { _, online in
                if online, let pending { Task { await upload(pending) } }
            }
            .onChange(of: family.pending) { _, count in
                if count == 0, family.networkAvailable, let pending { Task { await upload(pending) } }
            }
            .onChange(of: family.closed) { _, closed in
                if closed { records = []; pending = nil; review = nil; preview = nil; dismiss() }
            }
            .onChange(of: mode) { _, value in UserDefaults.standard.set(value, forKey: family.storageKey + ".mode") }
            .sheet(item: $review) { item in
                NavigationStack {
                    VStack {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.data.count), countStyle: .file))
                        ScrollView([.vertical,.horizontal]) {
                            #if os(macOS)
                            if let image = NSImage(data: item.data) { Image(nsImage: image) }
                            #else
                            if let image = UIImage(data: item.data) { Image(uiImage: image) }
                            #endif
                        }
                        if let error { Text(error).foregroundStyle(.red) }
                    }.navigationTitle("Проверьте читаемость")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Отмена") { review = nil }.disabled(busy) }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Сохранить") { Task { await accept(item) } }.disabled(busy)
                        }
                    }
                }.interactiveDismissDisabled(busy)
                #if os(macOS)
                .frame(minWidth: 440, minHeight: 420)
                #endif
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    guard !busy, pending == nil, queueReady, !queueUnreadable else { photo = nil; return }
                    busy = true
                    defer { busy = false; photo = nil }
                    do {
                        guard let raw = try await item.loadTransferable(type: Data.self), !family.closed else { throw NestCloudError.invalidResponse }
                        let quality = mode
                        let prepared = try await Task.detached { try Self.prepare(raw, name: "Фото", mode: quality) }.value
                        guard !family.closed else { return }
                        error = nil; review = prepared
                    } catch { self.error = "Проверьте формат и размер. Для HEIC или фото более 10 МБ выберите оптимальное качество." }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: false) { result in
                Task {
                    guard !busy, pending == nil, !family.closed, queueReady, !queueUnreadable else { return }
                    busy = true; defer { busy = false }
                    do {
                        guard let url = try result.get().first else { return }
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let quality = mode
                        let prepared = try await Task.detached {
                            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                            guard size > 0, size <= 40 * 1024 * 1024 else { throw NestCloudError.invalidResponse }
                            return try Self.prepare(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent, mode: quality)
                        }.value
                        guard !family.closed else { return }
                        busy = false; error = nil
                        if NestAttachmentKind.detect(prepared.data) == .pdf { await accept(prepared) }
                        else { review = prepared }
                    } catch { self.error = "Не удалось прочитать файл. Допустимы PDF до 10 МБ и фотографии." }
                }
            }
            .sheet(item: $preview) { value in
                AttachmentPreviewView(value: value)
            }
            .confirmationDialog("Переместить вложение в удалённые?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
                Button("Удалить", role: .destructive) { Task { await setHidden(item, hidden: true) } }
                Button("Отмена", role: .cancel) {}
            } message: { item in Text(item.filename) }
        }
        .interactiveDismissDisabled(busy)
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 450)
        #endif
    }

    nonisolated private static func prepare(_ input: Data, name: String, mode: String) throws -> NestPendingAttachment {
        guard !input.isEmpty, input.count <= 40 * 1024 * 1024 else { throw NestCloudError.invalidResponse }
        let data: Data
        let kind: NestAttachmentKind
        if let detected = NestAttachmentKind.detect(input), input.count <= NestAttachment.maxBytes, detected == .pdf || mode == "original" {
            data = input; kind = detected
        } else {
            guard mode != "original", NestAttachmentKind.detect(input) != .pdf,
                  let source = CGImageSourceCreateWithData(input as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: mode == "small" ? 1600 : 2500
                  ] as CFDictionary) else { throw NestCloudError.invalidResponse }
            let output = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw NestCloudError.invalidResponse }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: mode == "small" ? 0.62 : 0.83] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw NestCloudError.invalidResponse }
            if let original = NestAttachmentKind.detect(input), input.count <= output.length {
                data = input; kind = original
            } else { data = output as Data; kind = .jpeg }
        }
        let safe = name.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) || scalar == "/" || scalar == "\\" ? "_" : String(scalar)
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = String((safe.isEmpty ? "Вложение" : safe).prefix(75)) + "." + kind.suffix
        _ = try NestAttachment.validateFile(data, filename: filename)
        return NestPendingAttachment(filename: filename, data: data)
    }

    private func accept(_ item: NestPendingAttachment) async {
        guard !busy, !family.closed, pending == nil else { return }
        busy = true; notice = nil
        do { try await stage(item); review = nil; busy = false }
        catch { busy = false; self.error = "Не удалось сохранить файл на устройстве."; return }
        if family.networkAvailable { await upload(item) }
    }

    private func restorePending() async {
        guard !queueReady, let entryID else { return }
        do { pending = try await family.attachmentDrafts.read(entry: entryID); queueReady = true }
        catch { queueUnreadable = true; self.error = "Локальная очередь не прочитана. Файл не будет перезаписан." }
    }

    private func stage(_ item: NestPendingAttachment) async throws {
        guard !family.closed, let entryID else { throw NestCloudError.sessionRejected }
        try await family.attachmentDrafts.save(item, entry: entryID)
        guard !family.closed else { throw NestCloudError.sessionRejected }
        pending = item
        error = nil
    }

    private func discard(_ item: NestPendingAttachment) async {
        guard !busy, let entryID else { return }
        busy = true
        defer { busy = false }
        do {
            try await family.attachmentDrafts.clear(entry: entryID, expectedID: item.id)
            pending = nil; error = nil
        } catch { self.error = "Не удалось очистить локальную очередь." }
    }

    private func refresh() async {
        guard !busy, !family.closed, !queueUnreadable, family.networkAvailable, let entryID else { return }
        busy = true; defer { busy = false }
        do {
            let transport = try await family.attachmentTransport()
            let next = try await transport.list(entry: entryID)
            guard !family.closed else { return }
            records = next; error = nil
        } catch { if !queueUnreadable { self.error = "Вложения недоступны. Проверьте интернет и синхронизацию записи." } }
    }

    private func upload(_ item: NestPendingAttachment) async {
        guard !busy, !family.closed, family.networkAvailable, let entryID, pending?.id == item.id else { return }
        busy = true
        defer { busy = false }
        do {
            let transport = try await family.attachmentTransport()
            let existing = try await transport.list(entry: entryID)
            for file in existing where !file.hidden && file.bytes == item.data.count && file.mime == NestAttachmentKind.detect(item.data) {
                guard !family.closed else { return }
                let bytes = try await cachedDownload(file, transport: transport)
                if bytes == item.data {
                    try await family.attachmentDrafts.clear(entry: entryID, expectedID: item.id)
                    records = existing; pending = nil; error = nil
                    notice = "Файл уже есть в этом разделе. Копия не создана."
                    return
                }
            }
            guard !family.closed else { return }
            try await transport.upload(entry: entryID, id: item.id, filename: item.filename, data: item.data)
            guard !family.closed else { return }
            try await family.attachmentDrafts.clear(entry: entryID, expectedID: item.id)
            pending = nil; error = nil
            records = try await transport.list(entry: entryID)
        } catch {
            self.error = pending == nil ? "Файл загружен, но список не обновился. Нажмите «Обновить»." : "Файл сохранён на устройстве. Если раздел новый, сначала дождитесь его синхронизации, затем повторите загрузку."
        }
    }

    private func cachedDownload(_ file: NestAttachment, transport: NestAttachmentTransport) async throws -> Data {
        if let data = await family.viewedFiles.get(file) { return data }
        let data = try await transport.download(file)
        guard !family.closed else { throw NestCloudError.sessionRejected }
        try? await family.viewedFiles.put(data, file: file)
        return data
    }

    private func open(_ item: NestAttachment) async {
        guard !busy, !family.closed else { return }
        busy = true; defer { busy = false }
        do {
            let transport = try await family.attachmentTransport()
            let active = try await transport.list(entry: item.entryID)
            guard active.contains(item), !item.hidden else { throw NestCloudError.unauthorized }
            let data = try await cachedDownload(item, transport: transport)
            guard !family.closed else { return }
            preview = AttachmentPreview(attachment: item, data: data); error = nil
        } catch { self.error = "Не удалось открыть вложение. Проверьте связь." }
    }

    private func setHidden(_ item: NestAttachment, hidden: Bool) async {
        guard !busy, !family.closed, let entryID else { return }
        busy = true; defer { busy = false }
        do {
            let transport = try await family.attachmentTransport()
            try await transport.setHidden(item, hidden: hidden)
            if hidden { await family.viewedFiles.remove(item) }
            let next = try await transport.list(entry: entryID)
            guard !family.closed else { return }
            records = next; error = nil
        } catch { self.error = "Не удалось подтвердить изменение. Обновите список." }
    }
}

private struct AttachmentPreviewView: View {
    let value: AttachmentPreview
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if value.attachment.mime == .pdf {
                    if let document = PDFDocument(data: value.data) { AttachmentPDFView(document: document) }
                    else { Text("Не удалось прочитать PDF") }
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        #if os(macOS)
                        if let image = NSImage(data: value.data) {
                            Image(nsImage: image).resizable().scaledToFit()
                        } else { Text("Не удалось прочитать изображение") }
                        #else
                        if let image = UIImage(data: value.data) {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else { Text("Не удалось прочитать изображение") }
                        #endif
                    }
                }
            }.navigationTitle(value.attachment.filename)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        #if os(macOS)
        .frame(minWidth: 600, minHeight: 500)
        #endif
    }
}
#if os(macOS)
private struct AttachmentPDFView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView(); view.autoScales = true; view.document = document; return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
#else
private struct AttachmentPDFView: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView(); view.autoScales = true; view.document = document; return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
#endif
#endif

