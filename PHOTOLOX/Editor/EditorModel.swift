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

    /// Что делает палец на фото.
    enum Tool: Equatable {
        /// Обычные настройки: палец двигает и приближает фото.
        case adjust
        /// Новая область: рисуем её кистью и настраиваем, потом «Применить».
        case area
        /// Ручная правка маски человека.
        case refine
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

    private(set) var tool: Tool = .adjust {
        didSet {
            guard tool != oldValue else { return }
            isCurveOpen = false
            requestRender()
        }
    }
    /// Вместо ползунков «Света» открыт график кривой.
    private(set) var isCurveOpen = false
    var curveChannel: CurveChannel = .rgb
    /// Область, которую сейчас рисуют. В `edit` попадает только по «Применить».
    private(set) var draft: AreaEdit? {
        didSet { if draft != oldValue { requestRender() } }
    }
    /// В режиме области: открыта вкладка «Кисть» (рисуем) или одна из вкладок настроек.
    var isBrushTab = true {
        didSet { if isBrushTab != oldValue, tool == .area { requestRender() } }
    }
    var brush = BrushSettings()
    /// Видимый кусок фото, когда оно приближено сильнее, чем позволяет превью.
    var viewport: Viewport? {
        didSet {
            guard viewport != oldValue else { return }
            if viewport == nil { detail = nil }
            requestRender(includingPreview: false)
        }
    }

    private(set) var renderedImage: CGImage?
    /// Резкий кусок из оригинала для `viewport`.
    private(set) var detail: DetailImage?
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
    /// Шаги внутри кисти: отменяются отдельно от общей истории, а в неё попадают одним шагом.
    private var sessionCommitted: AreaEdit?
    private var sessionUndo: [AreaEdit] = []
    private var sessionRedo: [AreaEdit] = []
    private var isRendering = false
    private var previewDirty = false
    private var detailDirty = false
    /// Пока тянут ползунок или ведут мазок при приближении, видно только резкий кусок:
    /// превью перерисовывается один раз, когда палец отпустили.
    private var holdsPreview = false
    /// Палец ведёт мазок: его последний мазок рисуется заново на каждом кадре, остальное из кэша.
    private var isStroking = false
    private var loadGeneration = 0

    init() {
        renderer = try? PhotoRenderer()
        if renderer == nil {
            errorMessage = "Не удалось запустить обработку на GPU."
        }
    }

    var hasPhoto: Bool { photo != nil }
    var canUndo: Bool { tool == .adjust ? !undoStack.isEmpty : !sessionUndo.isEmpty }
    var canRedo: Bool { tool == .adjust ? !redoStack.isEmpty : !sessionRedo.isEmpty }

    /// Палец на фото рисует, а не двигает его.
    var isDrawing: Bool {
        switch tool {
        case .adjust: false
        case .area: isBrushTab
        case .refine: true
        }
    }

    /// Вместо ползунков на панели настройки кисти.
    var showsBrushControls: Bool {
        isDrawing
    }

    /// Мазки той маски, которую сейчас рисуют.
    var brushMask: BrushMask {
        session?.mask ?? BrushMask()
    }

    /// Размер фото в пикселях: под него строится приближение.
    var photoSize: CGSize? { photo?.pixelSize }

    /// Ширина превью в пикселях: пока на экране не больше, резкий кусок не нужен.
    var previewWidth: CGFloat { photo?.preview.extent.width ?? 0 }

    var subjectTitle: String {
        if case .ready(.object) = subjectStatus { return "Объект" }
        return "Человек"
    }

    var isSubjectReady: Bool {
        if case .ready = subjectStatus { return true }
        return false
    }

    /// Настройки, которые сейчас на ползунках: выбранной части фото или рисуемой области.
    var adjustments: Adjustments {
        get { tool == .area ? draft?.adjustments ?? .neutral : edit[region] }
        set {
            holdsPreview = true
            if tool == .area {
                draft?.adjustments = newValue
            } else {
                edit[region] = newValue
            }
        }
    }

    /// То, что меняет кисть: для области — вся область, для маски человека — только мазки.
    private var session: AreaEdit? {
        get {
            switch tool {
            case .adjust: nil
            case .area: draft
            case .refine: AreaEdit(mask: edit.subjectCorrection)
            }
        }
        set {
            guard let newValue else { return }
            switch tool {
            case .adjust: break
            case .area: draft = newValue
            case .refine: edit.subjectCorrection = newValue.mask
            }
        }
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
        tool = .adjust
        draft = nil
        endSession()
        viewport = nil
        region = .photo
        showsMask = false
        isCurveOpen = false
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
        defer { releasePreview() }
        if tool != .adjust {
            guard let session, session != sessionCommitted else { return }
            if let sessionCommitted { sessionUndo.append(sessionCommitted) }
            sessionRedo.removeAll()
            sessionCommitted = session
            return
        }
        guard edit != committedEdit else { return }
        undoStack.append(committedEdit)
        redoStack.removeAll()
        committedEdit = edit
    }

    func undo() {
        if tool != .adjust {
            guard let current = session, let previous = sessionUndo.popLast() else { return }
            sessionRedo.append(current)
            sessionCommitted = previous
            session = previous
            return
        }
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(edit)
        committedEdit = previous
        edit = previous
    }

    func redo() {
        if tool != .adjust {
            guard let current = session, let next = sessionRedo.popLast() else { return }
            sessionUndo.append(current)
            sessionCommitted = next
            session = next
            return
        }
        guard let next = redoStack.popLast() else { return }
        undoStack.append(edit)
        committedEdit = next
        edit = next
    }

    // MARK: - Кисть

    /// Новая область: сначала рисуем, потом настраиваем во вкладках.
    func startArea() {
        guard tool == .adjust, photo != nil else { return }
        showsMask = false
        isBrushTab = true
        brush.erases = false
        draft = AreaEdit()
        tool = .area
        beginSession()
    }

    /// Область уходит в общую историю одним шагом и дальше не меняется.
    func applyArea() {
        guard tool == .area, let area = draft else { return }
        tool = .adjust
        draft = nil
        endSession()
        guard !area.mask.isEmpty, !area.adjustments.isNeutral else { return }
        edit.areas.append(area)
        commit()
    }

    func cancelArea() {
        guard tool == .area else { return }
        tool = .adjust
        draft = nil
        endSession()
    }

    /// Ручная правка маски: закрашенное добавляется к человеку, стёртое уходит в фон.
    func startRefine() {
        guard tool == .adjust, isSubjectReady else { return }
        showsMask = false
        brush.erases = false
        tool = .refine
        beginSession()
    }

    func finishRefine() {
        guard tool == .refine else { return }
        tool = .adjust
        endSession()
        commit()
    }

    func cancelRefine() {
        guard tool == .refine else { return }
        edit.subjectCorrection = committedEdit.subjectCorrection
        tool = .adjust
        endSession()
    }

    /// «Сбросить» во вкладке кисти: стирает все мазки этой маски.
    func clearBrush() {
        guard var session, !session.mask.isEmpty else { return }
        session.mask = BrushMask()
        self.session = session
        commit()
    }

    /// Начало мазка. Точка в долях от размера фото, радиус в долях от его длинной стороны.
    func beginStroke(at point: CGPoint, radius: Double) {
        guard var session else { return }
        let stroke = BrushStroke(
            erases: brush.erases,
            radius: radius,
            isSoft: brush.isSoft,
            points: [SIMD2(point.x, point.y)]
        )
        session.mask.strokes.append(stroke)
        holdsPreview = true
        isStroking = true
        self.session = session
    }

    func continueStroke(to point: CGPoint) {
        guard var session, !session.mask.strokes.isEmpty else { return }
        session.mask.strokes[session.mask.strokes.count - 1].points.append(SIMD2(point.x, point.y))
        self.session = session
    }

    func endStroke() {
        isStroking = false
        commit()
    }

    /// Второй палец: начатый мазок был началом жеста приближения, а не рисованием.
    func cancelStroke() {
        isStroking = false
        if let sessionCommitted, session != sessionCommitted {
            session = sessionCommitted
        }
        releasePreview()
    }

    private func beginSession() {
        sessionCommitted = session
        sessionUndo.removeAll()
        sessionRedo.removeAll()
    }

    private func endSession() {
        sessionCommitted = nil
        sessionUndo.removeAll()
        sessionRedo.removeAll()
    }

    func resetGroup() {
        adjustments = adjustments.resetting(group)
        commit()
    }

    // MARK: - Кривая

    /// Кривая открывается на общей RGB: изменённые каналы отмечены точкой под кружком.
    func openCurve() {
        group = .light
        curveChannel = .rgb
        isCurveOpen = true
    }

    func closeCurve() {
        isCurveOpen = false
    }

    /// «Сбросить» в кривой: только открытый канал.
    func resetCurveChannel() {
        adjustments.curve[curveChannel] = ToneCurve.line
        commit()
    }

    func export() async {
        guard let renderer, let photo, tool == .adjust, exportStatus != .exporting else { return }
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

    /// Что подсвечено красным поверх фото.
    private var highlight: RenderJob.Highlight? {
        switch tool {
        case .adjust: showsMask ? .region(region) : nil
        case .area: isBrushTab ? .draft : nil
        case .refine: .region(.subject)
        }
    }

    private func releasePreview() {
        guard holdsPreview else { return }
        holdsPreview = false
        if previewDirty { requestRender() }
    }

    private func requestRender(includingPreview: Bool = true) {
        if includingPreview { previewDirty = true }
        detailDirty = true
        guard !isRendering else { return }
        isRendering = true
        Task { await renderPending() }
    }

    private func renderPending() async {
        while true {
            guard let renderer, let photo else { break }
            let viewport = viewport
            // При приближении превью на экране почти не видно: его можно отложить.
            let rendersPreview = previewDirty && !(holdsPreview && viewport != nil && detail != nil)
            let rendersDetail = detailDirty && viewport != nil
            if detailDirty, viewport == nil { detail = nil }
            detailDirty = false
            if rendersPreview { previewDirty = false }
            guard rendersPreview || rendersDetail else { break }

            let job = RenderJob(
                photo: photo,
                subject: subject,
                edit: showsOriginal ? Edit() : edit,
                draft: showsOriginal ? nil : draft,
                highlight: highlight,
                stroke: isStroking ? (tool == .refine ? .subjectCorrection : .draft) : nil,
                rendersPreview: rendersPreview,
                viewport: rendersDetail ? viewport : nil
            )
            let result = await Task.detached(priority: .userInitiated) { renderer.render(job) }.value
            if let preview = result.preview { renderedImage = preview }
            // Пока считали, приближение могли убрать: тогда кусок уже не нужен. Сдвинутый кусок
            // показывать можно, он встаёт на своё место на фото.
            if rendersDetail, self.viewport != nil, let detail = result.detail { self.detail = detail }
        }
        isRendering = false
    }
}
