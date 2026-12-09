import AVKit
import CharmeraKit
import SwiftUI

/// Visualizador em tela cheia: desliza entre as fotos e os vídeos do cartão.
struct MediaViewer: View {
    let model: CameraModel
    @State private var currentID: String
    @Environment(\.dismiss) private var dismiss

    init(model: CameraModel, initial: MediaItem) {
        self.model = model
        _currentID = State(initialValue: initial.id)
    }

    private var current: MediaItem? {
        model.items.first { $0.id == currentID }
    }

    var body: some View {
        TabView(selection: $currentID) {
            ForEach(model.items) { item in
                Group {
                    switch item.kind {
                    case .photo:
                        PhotoPage(item: item)
                    case .video:
                        VideoPage(item: item, isCurrent: item.id == currentID)
                    }
                }
                .tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(.black)
        .ignoresSafeArea()
        .overlay(alignment: .top) { topBar }
        .environment(\.colorScheme, .dark)
        .onChange(of: model.items) { _, items in
            // A câmera foi desconectada com o visualizador aberto.
            if !items.contains(where: { $0.id == currentID }) {
                dismiss()
            }
        }
    }

    private var topBar: some View {
        GlassEffectContainer {
            HStack(spacing: 10) {
                Button("Fechar", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .glassEffect(.regular.interactive(), in: .circle)

                Spacer()

                if let current {
                    HStack(spacing: 10) {
                        Text(Retro.stamp(current.date))
                            .stampStyle(size: 14)
                        Text(current.date.formatted(date: .omitted, time: .shortened))
                            .labelStyle(size: 12)
                            .foregroundStyle(.white.opacity(0.8))
                        if model.isImported(current) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(Retro.onYellow)
                                .padding(4)
                                .background(Retro.yellow, in: .circle)
                                .accessibilityLabel("Já importado")
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(caption(for: current))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func caption(for item: MediaItem) -> String {
        let date = item.date.formatted(date: .long, time: .shortened)
        return model.isImported(item) ? "\(date), já importado" : date
    }
}

private struct PhotoPage: View {
    let item: MediaItem
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                ZoomableImage(image: image)
            } else if let thumbnail = ThumbnailCache.shared.cached(for: item) {
                // A miniatura segura a tela enquanto o arquivo inteiro vem do cartão.
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let url = item.url
            image = await Task.detached {
                (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))
            }.value
        }
        .accessibilityLabel("Foto")
    }
}

private struct VideoPage: View {
    let item: MediaItem
    let isCurrent: Bool
    @State private var player: AVPlayer?
    @State private var failure: String?

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                if let thumbnail = ThumbnailCache.shared.cached(for: item) {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .opacity(0.5)
                }
                if let failure {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title)
                            .foregroundStyle(Retro.yellow)
                        Text("Não foi possível abrir o vídeo.")
                            .font(.headline)
                        Text(failure)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .padding(32)
                } else {
                    VStack(spacing: 12) {
                        ProgressView().tint(Retro.orange)
                        Text("Preparando vídeo")
                            .labelStyle(size: 12)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 20)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // O vídeo só é convertido e tocado quando a página dele está na tela.
        .task(id: isCurrent) {
            guard isCurrent else {
                player?.pause()
                return
            }
            if player == nil {
                do {
                    let movie = try await VideoCache.shared.movie(for: item)
                    guard !Task.isCancelled else { return }
                    player = AVPlayer(url: movie)
                } catch {
                    failure = error.localizedDescription
                    return
                }
            }
            player?.play()
        }
        .onDisappear { player?.pause() }
    }
}

/// Foto com zoom por pinça e por toque duplo, usando a rolagem nativa.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.toggleZoom(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func toggleZoom(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView = recognizer.view as? UIScrollView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let size = CGSize(width: scrollView.bounds.width / 2.5, height: scrollView.bounds.height / 2.5)
                let target = CGRect(
                    x: point.x - size.width / 2, y: point.y - size.height / 2,
                    width: size.width, height: size.height
                )
                scrollView.zoom(to: target, animated: true)
            }
        }
    }
}
