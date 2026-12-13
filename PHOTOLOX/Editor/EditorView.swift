import PhotosUI
import SwiftUI

struct EditorView: View {
    @Bindable var model: EditorModel
    @State private var selection: PhotosPickerItem?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.hasPhoto {
                Workspace(model: model, selection: $selection)
            } else {
                EmptyState(selection: $selection, isLoading: model.isLoading)
            }
        }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            selection = nil
            Task { await model.load(item) }
        }
        .alert("Что-то пошло не так", isPresented: errorShown) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var errorShown: Binding<Bool> {
        Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )
    }
}

private struct Workspace: View {
    @Bindable var model: EditorModel
    @Binding var selection: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 0) {
            EditorTopBar(model: model, selection: $selection)
            PhotoCanvas(image: model.renderedImage, isLoading: model.isLoading, showsOriginal: $model.showsOriginal)
                .id(model.photoID)
            VStack(spacing: 10) {
                RegionPicker(model: model)
                AdjustmentPanel(model: model)
                    .frame(height: 250)
                GroupTabs(selection: $model.group, adjustments: model.adjustments)
            }
            .padding(.top, 14)
            .background(Palette.panel.ignoresSafeArea(edges: .bottom))
        }
    }
}

private struct EditorTopBar: View {
    @Bindable var model: EditorModel
    @Binding var selection: PhotosPickerItem?

    var body: some View {
        HStack(spacing: 22) {
            PhotosPicker(selection: $selection, matching: .images) {
                Image(systemName: "photo.on.rectangle")
            }
            .accessibilityLabel("Открыть другое фото")
            Button(action: model.undo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            .accessibilityLabel("Отменить")
            Button(action: model.redo) {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!model.canRedo)
            .accessibilityLabel("Повторить")
            Spacer()
            Button {
                model.showsMask.toggle()
            } label: {
                Image(systemName: model.showsMask ? "circle.lefthalf.filled.inverse" : "circle.lefthalf.filled")
            }
            .disabled(model.region == .photo || !model.isSubjectReady)
            .accessibilityLabel("Показать маску")
            ExportButton(status: model.exportStatus) {
                Task { await model.export() }
            }
        }
        .font(.system(size: 18, weight: .medium))
        .tint(.white)
        .padding(.horizontal, 20)
        .frame(height: 52)
    }
}

private struct ExportButton: View {
    let status: EditorModel.ExportStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                switch status {
                case .idle:
                    Text("Сохранить")
                case .exporting:
                    ProgressView()
                        .tint(.black)
                case .saved:
                    Label("Сохранено", systemImage: "checkmark")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Color.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(status == .idle)
        .sensoryFeedback(.success, trigger: status == .saved)
    }
}

private struct EmptyState: View {
    @Binding var selection: PhotosPickerItem?
    let isLoading: Bool

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image("Logo")
                .resizable()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityHidden(true)
                .padding(.bottom, 6)
            Text("PHOTOLOX")
                .font(.system(size: 34, weight: .semibold))
            Text("Цвет фона отдельно от человека")
                .foregroundStyle(.secondary)
            Spacer()
            PhotosPicker(selection: $selection, matching: .images) {
                Group {
                    if isLoading {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Text("Выбрать фото")
                    }
                }
                .font(.headline)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Color.white, in: Capsule())
            }
            .disabled(isLoading)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }
}
