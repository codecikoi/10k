import SwiftUI

struct PhotoCanvas: View {
    let image: CGImage?
    let isLoading: Bool
    @Binding var showsOriginal: Bool

    @State private var zoom: CGFloat = 1
    @State private var settledZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero
    @State private var pressTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .scaleEffect(zoom)
                    .offset(offset)
            }
            if isLoading {
                ProgressView()
                    .tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .gesture(magnify.simultaneously(with: pan))
        .onTapGesture(count: 2) {
            withAnimation(.snappy) { resetZoom() }
        }
        .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 8, perform: {}, onPressingChanged: pressChanged)
        .overlay(alignment: .top) {
            if showsOriginal {
                Text("Оригинал")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.top, 10)
            }
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                zoom = min(max(settledZoom * value.magnification, 1), 6)
            }
            .onEnded { _ in
                settledZoom = zoom
                if zoom == 1 { resetZoom() }
            }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard zoom > 1 else { return }
                offset = CGSize(
                    width: settledOffset.width + value.translation.width,
                    height: settledOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                settledOffset = offset
            }
    }

    private func resetZoom() {
        zoom = 1
        settledZoom = 1
        offset = .zero
        settledOffset = .zero
    }

    private func pressChanged(_ isPressing: Bool) {
        pressTask?.cancel()
        guard isPressing else {
            showsOriginal = false
            return
        }
        pressTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            showsOriginal = true
        }
    }
}
