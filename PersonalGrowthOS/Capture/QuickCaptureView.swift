import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class PhotoInputOperation: Identifiable {
    let id = UUID()
    fileprivate var completed = false
    fileprivate var task: Task<Void, Never>?
}

// Owns only uncommitted input files. Each completion must still own the current operation.
@MainActor
final class PhotoInputSession: ObservableObject {
    @Published private(set) var isLoading = false
    private var current: PhotoInputOperation?
    private var ownedURLs: Set<URL> = []

    func begin() -> PhotoInputOperation {
        current?.task?.cancel()
        let operation = PhotoInputOperation()
        current = operation
        isLoading = true
        return operation
    }

    func track(_ task: Task<Void, Never>, for operation: PhotoInputOperation) {
        guard current === operation, !operation.completed else { task.cancel(); return }
        operation.task = task
    }

    @discardableResult
    func finish(_ operation: PhotoInputOperation, sources: [MediaSource], replacing: Bool) -> Bool {
        guard !operation.completed else { return false }
        operation.completed = true
        operation.task = nil
        guard current === operation else {
            for source in sources where !ownedURLs.contains(source.url) { try? FileManager.default.removeItem(at: source.url) }
            return false
        }
        current = nil
        isLoading = false
        if replacing { removeOwnedFiles() }
        ownedURLs.formUnion(sources.map(\.url))
        return true
    }

    func cancel(_ operation: PhotoInputOperation) {
        guard current === operation else { return }
        operation.task?.cancel()
        current = nil
        isLoading = false
    }

    func cancelCurrent() {
        if let current { cancel(current) }
    }

    func end() {
        cancelCurrent()
        removeOwnedFiles()
    }

    private func removeOwnedFiles() {
        for url in ownedURLs { try? FileManager.default.removeItem(at: url) }
        ownedURLs = []
    }
}

@MainActor
final class CaptureDraftState: ObservableObject {
    @Published var body = ""
    @Published private(set) var imageSources: [MediaSource] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoadingImage = false

    func appendVoiceTranscript(_ transcript: String) {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body = text
        } else {
            body += (body.hasSuffix("\n") ? "" : "\n") + text
        }
    }

    func beginImageLoad() {
        isLoadingImage = true
        errorMessage = nil
    }

    func finishImageLoad(with result: Result<[MediaSource], Error>) {
        isLoadingImage = false
        switch result {
        case .success(let sources):
            imageSources.append(contentsOf: sources.prefix(remainingPhotoSlots))
            errorMessage = nil
        case .failure:
            errorMessage = String(localized: "The photo could not be loaded. Your text is still here.")
        }
    }

    func appendCameraImage(_ source: MediaSource) {
        finishImageLoad(with: .success([source]))
    }

    var remainingPhotoSlots: Int {
        EntryRules.maximumImageCount - imageSources.count
    }

    func removeImage(at index: Int) -> MediaSource? {
        guard imageSources.indices.contains(index) else { return nil }
        return imageSources.remove(at: index)
    }

    func moveImage(from index: Int, by offset: Int) {
        let destination = index + offset
        guard imageSources.indices.contains(index), imageSources.indices.contains(destination) else { return }
        imageSources.swapAt(index, destination)
    }

    func reportSaveFailure(_ error: Error) {
        switch error {
        case EntryValidationError.emptyContent:
            errorMessage = String(localized: "Add text or at least one photo before saving.")
        case MediaStoreError.insufficientCapacity:
            errorMessage = String(localized: "There is not enough storage to save these photos. Your draft was kept.")
        case MediaStoreError.unsupportedContentType:
            errorMessage = String(localized: "One photo uses an unsupported format. Your draft was kept.")
        case MediaStoreError.originalTooLarge:
            errorMessage = String(localized: "One photo is larger than 25 MB. Your draft was kept.")
        case MediaStoreError.imageTooLarge:
            errorMessage = String(localized: "One photo exceeds the 80-megapixel limit. Your draft was kept.")
        case EntryMediaOperationError.rollbackIncomplete:
            errorMessage = String(localized: "The entry was not saved and media recovery is required. Restart the app before trying again.")
        default:
            errorMessage = String(localized: "The entry could not be saved. Your draft was kept.")
        }
    }

    func reset() {
        body = ""
        imageSources = []
        errorMessage = nil
        isLoadingImage = false
    }
}

enum CaptureImageLoadError: Error {
    case noData
    case unsupportedType
}

// Photo transfer and temporary-file writes can take time for large originals.
@concurrent
func selectedPhotoSources(_ items: [PhotosPickerItem], startingAt firstPosition: Int) async throws -> [MediaSource] {
    var sources: [MediaSource] = []
    do {
        for (offset, item) in items.enumerated() {
            try Task.checkCancellation()
            guard let type = item.supportedContentTypes.first(where: { $0.conforms(to: .image) }),
                  let ext = type.preferredFilenameExtension else { throw CaptureImageLoadError.unsupportedType }
            guard let data = try await item.loadTransferable(type: Data.self) else { throw CaptureImageLoadError.noData }
            try Task.checkCancellation()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("PGOS-Capture-\(UUID().uuidString).\(ext)")
            try data.write(to: url, options: .atomic)
            sources.append(MediaSource(url: url, originalFilename: "Selected Photo \(firstPosition + offset).\(ext)",
                                       contentType: type.preferredMIMEType ?? "image/\(ext)"))
        }
        try Task.checkCancellation()
        return sources
    } catch {
        for source in sources { try? FileManager.default.removeItem(at: source.url) }
        throw error
    }
}

// Private to the Record tab. Only the manifest is replaced while typing.
// Publish it after all new photos exist, then release photos it no longer names.
@MainActor
final class RecordDraftStore {
    private struct Photo: Codable {
        let id: UUID
        let filename: String
        let type: String
    }
    private struct Manifest: Codable {
        let entryID: UUID
        let text: String
        let photos: [Photo]
    }

    private let directory: URL
    private let files = FileManager.default
    private var manifest: URL { directory.appendingPathComponent("draft.json") }
    private var ids: [URL: UUID] = [:]
    private var prepared = false
    private(set) var entryID = UUID()

    init(root: URL) {
        directory = root.appendingPathComponent("LocalRecordDraft", isDirectory: true)
    }

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString) }

    func restore(in context: ModelContext) throws -> EntryCreationDraft? {
        guard files.fileExists(atPath: manifest.path) else { return nil }
        let saved = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifest))
        let id = saved.entryID
        // An interruption between committing the Entry and deleting the draft is safe.
        if try context.fetchCount(FetchDescriptor<Entry>(predicate: #Predicate { $0.id == id })) > 0 {
            try clear()
            return nil
        }
        guard saved.photos.count <= EntryRules.maximumImageCount,
              Set(saved.photos.map(\.id)).count == saved.photos.count else { throw CocoaError(.fileReadCorruptFile) }
        let images = try saved.photos.map { photo in
            let url = file(photo.id)
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
            return MediaSource(url: url, originalFilename: photo.filename, contentType: photo.type)
        }
        entryID = id
        ids = Dictionary(uniqueKeysWithValues: saved.photos.map { (file($0.id), $0.id) })
        return EntryCreationDraft(body: saved.text, images: images)
    }

    func write(text: String, images: [MediaSource]) throws {
        if text.isEmpty && images.isEmpty { try clear(); return }
        guard images.count <= EntryRules.maximumImageCount, Set(images.map(\.url)).count == images.count
        else { throw CocoaError(.fileWriteInvalidFileName) }
        if !prepared {
            var folder = directory
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.protectionKey: FileProtectionType.complete])
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try folder.setResourceValues(options)
            prepared = true
        }
        var next: [URL: UUID] = [:]
        var added: [URL] = []
        do {
            let photos = try images.map { source in
                let id = ids[source.url] ?? UUID()
                let target = file(id)
                if ids[source.url] == nil {
                    try files.copyItem(at: source.url, to: target)
                    added.append(target)
                    try files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
                }
                next[source.url] = id
                return Photo(id: id, filename: source.originalFilename, type: source.contentType)
            }
            let value = Manifest(entryID: entryID, text: text, photos: photos)
            try JSONEncoder().encode(value).write(to: manifest, options: [.atomic, .completeFileProtection])
        } catch {
            for url in added { try? files.removeItem(at: url) }
            throw error
        }
        for id in Set(ids.values).subtracting(next.values) { try? files.removeItem(at: file(id)) }
        ids = next
    }

    func owns(_ url: URL) -> Bool { url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL }

    func clear() throws {
        if files.fileExists(atPath: directory.path) { try files.removeItem(at: directory) }
        ids = [:]
        prepared = false
        entryID = UUID()
    }
}

struct QuickCaptureView: View {
    @Environment(\.scenePhase) private var phase
    @State private var store: RecordDraftStore?
    @State private var restoreFailed = false
    @State private var writeFailed = false
    @State private var pendingWrite: Task<Void, Never>?

    let mediaStore: MediaStore
    let navigationTitle: String
    let saveDraft: ((EntryCreationDraft) throws -> Entry)?
    let showsCancel: Bool
    let cleansUpOnDisappear: Bool
    let voiceCapture: Binding<Bool>?
    let didSave: (Entry) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @StateObject private var draft = CaptureDraftState()
    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var isSaving = false
    @StateObject private var inputSession = PhotoInputSession()
    @State private var confirmsDiscard = false
    @State private var cameraOperation: PhotoInputOperation?

    init(mediaStore: MediaStore, didSave: @escaping () -> Void) {
        self.init(
            mediaStore: mediaStore,
            showsCancel: true,
            cleansUpOnDisappear: true,
            didSave: { _ in didSave() }
        )
    }

    init(
        mediaStore: MediaStore,
        showsCancel: Bool,
        cleansUpOnDisappear: Bool,
        voiceCapture: Binding<Bool>? = nil,
        didSave: @escaping (Entry) -> Void
    ) {
        self.mediaStore = mediaStore
        navigationTitle = String(localized: "Quick Capture")
        saveDraft = nil
        self.showsCancel = showsCancel
        self.cleansUpOnDisappear = cleansUpOnDisappear
        self.voiceCapture = voiceCapture
        self.didSave = didSave
    }

    init(
        mediaStore: MediaStore,
        navigationTitle: String,
        saveDraft: @escaping (EntryCreationDraft) throws -> Entry,
        didSave: @escaping (Entry) -> Void
    ) {
        self.mediaStore = mediaStore
        self.navigationTitle = navigationTitle
        self.saveDraft = saveDraft
        showsCancel = true
        cleansUpOnDisappear = true
        voiceCapture = nil
        self.didSave = didSave
    }

    private var hasPendingInput: Bool {
        !draft.body.isEmpty || !draft.imageSources.isEmpty || draft.isLoadingImage
    }

    var body: some View {
        let photoButtonTitle = draft.imageSources.isEmpty
            ? String(localized: "Choose Photos")
            : String(localized: "Add Photos")

        NavigationStack {
            Form {
                if restoreFailed || writeFailed {
                    Section {
                        Text(restoreFailed ? String(localized: "Could not reopen your local draft.") :
                             String(localized: "Draft changes could not be saved on this device."))
                            .foregroundStyle(.red)
                        Button("Retry") { if restoreFailed { restore() } else { persist() } }
                    }
                }
                Section("What do you want to remember?") {
                    TextEditor(text: $draft.body)
                        .frame(minHeight: 140)
                        .accessibilityLabel("What do you want to remember?")
                        .accessibilityIdentifier("capture-body")
                        .disabled(restoreFailed)
                    if let voiceCapture, !restoreFailed {
                        Button {
                            voiceCapture.wrappedValue = true
                        } label: {
                            Label("Voice Input", systemImage: "mic")
                        }
                        .accessibilityIdentifier("capture-voice-input")
                    }
                }

                Section("Photo") {
                    PhotosPicker(
                        selection: $selectedItems,
                        maxSelectionCount: max(1, draft.remainingPhotoSlots),
                        selectionBehavior: .ordered,
                        matching: .images,
                        preferredItemEncoding: .current
                    ) {
                        Label(
                            photoButtonTitle,
                            systemImage: "photo"
                        )
                    }
                    .accessibilityIdentifier("capture-photo-picker")
                    .disabled(draft.remainingPhotoSlots == 0 || draft.isLoadingImage)

                    Button {
                        cameraOperation = inputSession.begin()
                        draft.beginImageLoad()
                    } label: {
                        Label("Take Photo", systemImage: "camera")
                    }
                    .disabled(
                        !CameraCaptureView.isAvailable
                            || draft.remainingPhotoSlots == 0 || draft.isLoadingImage
                    )

                    if !draft.imageSources.isEmpty {
                        ForEach(Array(draft.imageSources.enumerated()), id: \.element.url) { index, source in
                            LocalImagePreviewRow(
                                source: source,
                                position: index + 1,
                                total: draft.imageSources.count,
                                canMoveUp: index > 0,
                                canMoveDown: index < draft.imageSources.count - 1,
                                moveUp: { draft.moveImage(from: index, by: -1) },
                                moveDown: { draft.moveImage(from: index, by: 1) },
                                remove: { removeImage(at: index) }
                            )
                        }
                    }
                    if draft.isLoadingImage {
                        HStack {
                            ProgressView("Loading photo…")
                            Spacer()
                            if cameraOperation == nil {
                                Button("Cancel") {
                                    inputSession.cancelCurrent()
                                    selectedItems = []
                                    draft.finishImageLoad(with: .success([]))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                .disabled(restoreFailed)

                if let errorMessage = draft.errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("capture-error")
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !showsCancel && (hasPendingInput || restoreFailed || writeFailed) {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .destructive) { confirmsDiscard = true } label: {
                            Label("Discard draft", systemImage: "trash")
                        }.accessibilityIdentifier("record-discard")
                    }
                }
                if showsCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            if hasPendingInput { confirmsDiscard = true } else { dismiss() }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(
                            isSaving
                                || draft.isLoadingImage
                                || (draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    && draft.imageSources.isEmpty)
                        )
                        .accessibilityIdentifier("capture-save")
                }
            }
            .onChange(of: selectedItems) { _, items in
                guard !items.isEmpty else { return }
                load(items)
            }
            .sheet(isPresented: voiceCapture ?? .constant(false)) {
                if restoreFailed {
                    Text("Could not reopen your local draft.")
                } else {
                    VoiceCaptureView { draft.appendVoiceTranscript($0); persist() }
                }
            }
            .sheet(item: $cameraOperation) { operation in
                CameraCaptureView(
                    completion: { result in
                        switch result {
                        case .success(let source):
                            guard inputSession.finish(operation, sources: [source], replacing: false) else { return }
                            draft.appendCameraImage(source)
                        case .failure(let error):
                            guard inputSession.finish(operation, sources: [], replacing: false) else { return }
                            draft.finishImageLoad(with: .failure(error))
                        }
                        if cameraOperation === operation { cameraOperation = nil }
                    },
                    cancellation: {
                        guard cameraOperation === operation else { return }
                        inputSession.cancel(operation)
                        draft.finishImageLoad(with: .success([]))
                        cameraOperation = nil
                    }
                )
                .interactiveDismissDisabled()
                .ignoresSafeArea()
            }
            .onAppear { if !showsCancel && store == nil { restore() } }
            .onChange(of: draft.body) { _, _ in
                guard store != nil, !restoreFailed else { return }
                pendingWrite?.cancel()
                pendingWrite = Task {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    persist()
                }
            }
            .onChange(of: draft.imageSources.map(\.url)) { _, _ in persist() }
            .onChange(of: phase) { _, state in
                if state != .active && pendingWrite != nil { persist() }
            }
            .onDisappear {
                if pendingWrite != nil { persist() }
                if cleansUpOnDisappear {
                    inputSession.end()
                }
            }
        }
        .interactiveDismissDisabled(showsCancel && (hasPendingInput || isSaving))
        .alert("Discard unsaved changes?", isPresented: $confirmsDiscard) {
            Button("Discard", role: .destructive) {
                if showsCancel { inputSession.end(); dismiss() }
                else {
                    do { try store?.clear() } catch { writeFailed = true; return }
                    restoreFailed = false
                    reset()
                }
            }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private func restore() {
        let local = RecordDraftStore(root: mediaStore.rootURL)
        store = local
        do {
            if let value = try local.restore(in: modelContext) {
                draft.body = value.body ?? ""
                draft.finishImageLoad(with: .success(value.images))
            }
            restoreFailed = false
        } catch { restoreFailed = true }
    }

    private func persist() {
        pendingWrite?.cancel()
        pendingWrite = nil
        guard let store, !restoreFailed else { return }
        do {
            try store.write(text: draft.body, images: draft.imageSources)
            writeFailed = false
        } catch { writeFailed = true }
    }

    private func reset() {
        pendingWrite?.cancel()
        pendingWrite = nil
        inputSession.end()
        draft.reset()
        selectedItems = []
        writeFailed = false
    }

    private func load(_ items: [PhotosPickerItem]) {
        let operation = inputSession.begin()
        draft.beginImageLoad()
        let task = Task {
            do {
                let sources = try await selectedPhotoSources(items, startingAt: draft.imageSources.count + 1)
                guard inputSession.finish(operation, sources: sources, replacing: false) else { return }
                draft.finishImageLoad(with: .success(sources))
                selectedItems = []
            } catch {
                if inputSession.finish(operation, sources: [], replacing: false) {
                    draft.finishImageLoad(with: .failure(error))
                    selectedItems = []
                }
            }
        }
        inputSession.track(task, for: operation)
    }

    private func save() {
        isSaving = true
        do {
            let entryDraft = EntryCreationDraft(
                body: draft.body,
                images: draft.imageSources
            )
            let entry: Entry
            if let saveDraft {
                entry = try saveDraft(entryDraft)
            } else {
                let service = EntryCreationService(
                    persistence: ModelContextEntryPersistence(context: modelContext),
                    mediaStore: mediaStore
                )
                entry = try service.create(entryDraft, id: store?.entryID ?? UUID())
            }
            reset()
            do { try store?.clear() }
            catch { restoreFailed = true }
            isSaving = false
            didSave(entry)
        } catch {
            isSaving = false
            draft.reportSaveFailure(error)
        }
    }

    private func removeImage(at index: Int) {
        guard let source = draft.removeImage(at: index), store?.owns(source.url) != true else { return }
        do {
            try FileManager.default.removeItem(at: source.url)
        } catch {
            // Temporary files are retried during view cleanup.
        }
    }
}

struct LocalImagePreviewRow: View {
    let source: MediaSource
    let position: Int
    let total: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
            .task(id: source.url) {
                let image = await Self.loadThumbnail(at: source.url)
                guard !Task.isCancelled else { return }
                thumbnail = image
            }
            VStack(alignment: .leading) {
                Text("Photo \(position) of \(total)")
                Text(source.originalFilename)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Move Up", systemImage: "arrow.up", action: moveUp)
                    .disabled(!canMoveUp)
                Button("Move Down", systemImage: "arrow.down", action: moveDown)
                    .disabled(!canMoveDown)
                Button("Remove", systemImage: "trash", role: .destructive, action: remove)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Actions for photo \(position) of \(total)")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Photo \(position) of \(total), \(source.originalFilename)")
    }
    @concurrent private static func loadThumbnail(at url: URL) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return ThumbnailStore.downsampledImage(at: url, maximumPixelSize: 160)
    }

}
