import SwiftUI

/// 押した画像を全画面で大きく見る（アプリ内・X へは行かない）。
/// 左右スワイプで同じ投稿の他の画像・ピンチで拡大（ダブルタップで 2 倍／戻す）・下へ払うか × で閉じる。動画は含めない
struct SocialMediaViewerItem: Identifiable {
    let id = UUID()
    let urls: [URL]
    let start: Int

    /// media と押した位置から（画像だけを並べ、押した画像の位置に合わせる）。画像が無ければ nil
    init?(media: [SocialMedia], tapped: Int) {
        let images = media.prefix(4).enumerated().filter { !$0.element.isVideo }
        let urls = images.compactMap { URL(string: $0.element.url) }
        guard !urls.isEmpty, images.count == urls.count else { return nil }
        self.urls = urls
        self.start = images.firstIndex { $0.offset == tapped } ?? 0
    }
}

struct SocialMediaViewer: View {
    let item: SocialMediaViewerItem
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var zoomed = false
    @State private var dragY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
                .opacity(1 - min(0.6, abs(dragY) / 600))
                .ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(item.urls.indices, id: \.self) { i in
                    ZoomableImage(url: item.urls[i], zoomed: $zoomed)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: item.urls.count > 1 ? .automatic : .never))
            .scrollDisabled(zoomed)
            .offset(y: dragY)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { v in
                        guard !zoomed, abs(v.translation.height) > abs(v.translation.width) else { return }
                        dragY = max(0, v.translation.height)
                    }
                    .onEnded { v in
                        if !zoomed, v.translation.height > 120 || v.predictedEndTranslation.height > 300 {
                            dismiss()
                        } else {
                            withAnimation(.spring(duration: 0.25)) { dragY = 0 }
                        }
                    }
            )
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .padding(.trailing, 16)
            .padding(.top, 8)
            .accessibilityLabel("閉じる")
            .accessibilityIdentifier("social-viewer-close")
        }
        .onAppear { page = item.start }
        .onChange(of: page) { zoomed = false }
        .statusBarHidden()
    }
}

/// 1 枚: ピンチで拡大（1〜4 倍）・拡大中はドラッグで動かす・ダブルタップで 2 倍／戻す
private struct ZoomableImage: View {
    let url: URL
    @Binding var zoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if phase.error != nil {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.white.opacity(0.5))
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(scale)
        .offset(offset)
        .contentShape(Rectangle())
        .gesture(
            MagnifyGesture()
                .onChanged { v in scale = min(4, max(1, base * v.magnification)) }
                .onEnded { _ in
                    base = scale
                    if scale <= 1.01 { reset() } else { zoomed = true }
                }
        )
        .simultaneousGesture(
            DragGesture()
                .onChanged { v in
                    guard scale > 1 else { return }
                    offset = CGSize(width: baseOffset.width + v.translation.width, height: baseOffset.height + v.translation.height)
                }
                .onEnded { _ in baseOffset = offset }
        )
        .onTapGesture(count: 2) {
            withAnimation(.spring(duration: 0.25)) {
                if scale > 1 { reset() } else {
                    scale = 2; base = 2; zoomed = true
                }
            }
        }
        .onChange(of: zoomed) { if !zoomed && scale > 1 { reset() } }
        .accessibilityLabel("画像")
    }

    private func reset() {
        scale = 1; base = 1; offset = .zero; baseOffset = .zero; zoomed = false
    }
}
