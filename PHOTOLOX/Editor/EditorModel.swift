import CoreGraphics
import Observation
import PhotosUI
import SwiftUI

@MainActor
@Observable
final class EditorModel {
    enum SubjectStatus: Equatable {
        case none
        case detecting
        case ready(SubjectKind)
        case notFound
        case unavailable
    }

    enum ExportStatus: Equatable {
        case idle
        case exporting
        case saved
    }

    var edit = Edit() {
        didSet { if edit != oldValue { requestRender() } }
    }
    var region: Region = .photo {
        didSet { if showsMask { requestRender() } }
    }
    var group: AdjustmentGroup = .light
    var band: HueBand = .green
    var showsOriginal = false {
        didSet { if showsOriginal != oldValue { requestRender() } }
    }
    var showsMask = false {
        didSet { if showsMask != oldValue { requestRender() } }
    }
    var errorMessage: String?

    private(set) var renderedImage: CGImage?
    private(set) var photoID = 0
    private(set) var isLoading = false
    private(set) var subjectStatus: SubjectStatus = .none
    private(set) var exportStatus: ExportStatus = .idle

    private let renderer: PhotoRenderer?
    private var photo: LoadedPhoto?
    private var subject: DetectedSubject?
    private var committedEdit = Edit()
    private var undoStack: [Edit] = []
    private var redoStack: [Edit] = []
    private var isRendering = false
    private var needsRender = false
    private var loadGeneration = 0

    init() {
        renderer = try? PhotoRenderer()
        if renderer == nil {
            errorMessage = "Не удалось запустить обработку на GPU."
        }
    }

    var hasPhoto: Bool { photo != nil }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var subjectTitle: String {
        if case .ready(.object) = subjectStatus { return "Объект" }
        return "Человек"
    }

    var isSubjectReady: Bool {
        if case .ready = subjectStatus { return true }
        return false
    }

    var adjustments: Adjustments {
        get { edit[region] }
        set { edit[region] = newValue }
    }

    func load(_ item: PhotosPickerItem) async {
        await load { try? await item.loadTransferable(type: Data.self) }
    }

    func load(_ fetchData: () async -> Data?) async {
        guard let renderer else { return }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }

        guard
            let data = await fetchData(),
            let loaded = await Task.detached(priority: .userInitiated, operation: { renderer.loadPhoto(from: data) }).value
        else {
            if generation == loadGeneration { errorMessage = "Не получилось открыть это фото." }
            return
        }
        guard generation == loadGeneration else { return }

        photo = loaded
        photoID = generation
        subject = nil
        subjectStatus = .detecting
        region = .photo
        showsMask = false
        undoStack.removeAll()
        redoStack.removeAll()
        committedEdit = Edit()
        edit = Edit()
        requestRender()

        let detection = await Task.detached(priority: .userInitiated) {
            Result { try renderer.detectSubject(in: loaded.preview) }
        }.value
        guard generation == loadGeneration else { return }
        switch detection {
        case .success(let detected):
            subject = detected
            subjectStatus = detected.map { .ready($0.mask.kind) } ?? .notFound
        case .failure:
            subjectStatus = .unavailable
        }
        requestRender()
    }

    func commit() {
        guard edit != committedEdit else { return }
        undoStack.append(committedEdit)
        redoStack.removeAll()
        committedEdit = edit
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(edit)
        committedEdit = previous
        edit = previous
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(edit)
        committedEdit = next
        edit = next
    }

    func resetGroup() {
        adjustments = adjustments.resetting(group)
        commit()
    }

    func export() async {
        guard let renderer, let photo, exportStatus != .exporting else { return }
        exportStatus = .exporting
        let edit = edit
        let mask = subject?.mask
        do {
            let encoded = try await Task.detached(priority: .userInitiated) {
                try renderer.export(photo, subject: mask, edit: edit)
            }.value
            try await PhotoLibrary.save(encoded)
            exportStatus = .saved
            try? await Task.sleep(for: .seconds(2))
            if exportStatus == .saved { exportStatus = .idle }
        } catch {
            exportStatus = .idle
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "Не удалось сохранить фото."
        }
    }

    private func requestRender() {
        needsRender = true
        guard !isRendering else { return }
        isRendering = true
        Task { await renderPending() }
    }

    private func renderPending() async {
        while needsRender {
            needsRender = false
            guard let renderer, let photo else { break }
            let job = RenderJob(
                source: photo.preview,
                subject: subject,
                edit: showsOriginal ? Edit() : edit,
                highlightedRegion: showsMask ? region : nil
            )
            let image = await Task.detached(priority: .userInitiated) { renderer.render(job) }.value
            if let image { renderedImage = image }
        }
        isRendering = false
    }
}
