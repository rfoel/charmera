import CharmeraKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var model = CameraModel()
    @State private var isPickingFolder = false
    @State private var viewing: MediaItem?
    @Namespace private var zoom
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Retro.paper.ignoresSafeArea())
                .toolbar {
                    if model.state == .loaded {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("Opções", systemImage: "ellipsis") {
                                Button("Atualizar", systemImage: "arrow.clockwise") {
                                    Task { await model.refresh() }
                                }
                                Button("Trocar pasta", systemImage: "folder") {
                                    isPickingFolder = true
                                }
                            }
                            .disabled(model.isImporting)
                        }
                    }
                }
        }
        .tint(Retro.orange)
        .fullScreenCover(item: $viewing) { item in
            MediaViewer(model: model, initial: item)
                .navigationTransition(.zoom(sourceID: item.id, in: zoom))
        }
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                Task { await model.chooseFolder(url) }
            }
        }
        .alert(
            "Charmera",
            isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(model.alertMessage ?? "")
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                Task { await model.refresh() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .noFolder:
            Placard(
                symbol: "cable.connector",
                title: "Conecte a câmera",
                message: "Ligue a Charmera no iPhone pelo cabo USB e escolha a pasta dela."
            ) {
                Button("Escolher pasta") { isPickingFolder = true }
                    .buttonStyle(RetroButtonStyle())
            }

        case .unavailable:
            Placard(
                symbol: "cable.connector.slash",
                title: "Câmera não encontrada",
                message: "Conecte a câmera e tente de novo. Se ela não aparecer, escolha a pasta outra vez."
            ) {
                Button("Tentar de novo") {
                    Task { await model.refresh() }
                }
                .buttonStyle(RetroButtonStyle())
                Button("Escolher pasta") { isPickingFolder = true }
                    .buttonStyle(.glass)
            }

        case .loading:
            ProgressView()
                .tint(Retro.orange)

        case .loaded:
            if model.items.isEmpty {
                Placard(
                    symbol: "photo.on.rectangle",
                    title: "Nenhuma foto",
                    message: "A pasta escolhida não tem fotos nem vídeos da câmera."
                ) {}
            } else {
                MediaGrid(model: model, zoom: zoom) { viewing = $0 }
            }
        }
    }
}

/// Tela de aviso (sem pasta, câmera desconectada, cartão vazio) com a identidade do app.
private struct Placard<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Logotype(size: 34)
            RetroStripes(thickness: 7)
                .padding(.top, 14)
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(Retro.orange)
                .padding(.bottom, 20)
            Text(title)
                .font(.title2.weight(.heavy))
                .fontWidth(.expanded)
                .foregroundStyle(Retro.ink)
            Text(message)
                .font(.callout)
                .foregroundStyle(Retro.ink.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .padding(.horizontal, 36)
            VStack(spacing: 12) {
                actions
            }
            .padding(.top, 28)
            Spacer()
            Spacer()
        }
    }
}

private struct MediaGrid: View {
    let model: CameraModel
    let zoom: Namespace.ID
    let open: (MediaItem) -> Void

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 4)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(model.days) { day in
                        VStack(alignment: .leading, spacing: 10) {
                            dayHeader(day)
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(day.items) { item in
                                    Button {
                                        open(item)
                                    } label: {
                                        MediaCell(item: item, isImported: model.isImported(item))
                                    }
                                    .buttonStyle(.plain)
                                    .matchedTransitionSource(id: item.id, in: zoom)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .refreshable { await model.refresh() }
        .safeAreaInset(edge: .bottom) {
            ImportBar(model: model)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Logotype()
                .padding(.horizontal, 16)
            RetroStripes()
            Text(summary)
                .labelStyle()
                .foregroundStyle(Retro.ink.opacity(0.65))
                .padding(.horizontal, 16)
        }
    }

    private var summary: String {
        let photos = model.items.count { $0.kind == .photo }
        let videos = model.items.count - photos
        var parts: [String] = []
        if photos > 0 { parts.append(photos == 1 ? "1 foto" : "\(photos) fotos") }
        if videos > 0 { parts.append(videos == 1 ? "1 vídeo" : "\(videos) vídeos") }
        return parts.joined(separator: " · ")
    }

    private func dayHeader(_ day: CameraModel.Day) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(Retro.stamp(day.date))
                .stampStyle()
                .accessibilityLabel(day.date.formatted(date: .long, time: .omitted))
            Spacer()
            Text("\(day.items.count)")
                .labelStyle()
                .foregroundStyle(Retro.ink.opacity(0.5))
                .accessibilityLabel(day.items.count == 1 ? "1 item" : "\(day.items.count) itens")
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct MediaCell: View {
    let item: MediaItem
    let isImported: Bool
    @State private var thumbnail: CGImage?

    var body: some View {
        Retro.ink.opacity(0.08)
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .scaledToFill()
                }
            }
            .opacity(isImported ? 0.5 : 1)
            .overlay(alignment: .bottomLeading) {
                if item.kind == .video {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.6), in: .circle)
                        .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isImported {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(Retro.onYellow)
                        .padding(5)
                        .background(Retro.yellow, in: .circle)
                        .padding(5)
                }
            }
            .clipShape(.rect(cornerRadius: 7))
            .contentShape(.rect(cornerRadius: 7))
            .task(id: item.id) {
                thumbnail = await ThumbnailCache.shared.thumbnail(for: item)
            }
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isButton)
    }

    private var accessibilityLabel: String {
        let kind = item.kind == .video ? "Vídeo" : "Foto"
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        return isImported ? "\(kind), \(date), já importado" : "\(kind), \(date)"
    }
}

/// Barra flutuante de vidro com a ação de importar.
private struct ImportBar: View {
    let model: CameraModel

    var body: some View {
        let newCount = model.newItems.count
        Group {
            if let progress = model.progress {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Importando \(progress.done + 1) de \(progress.total)")
                            .labelStyle(size: 12)
                            .foregroundStyle(Retro.ink)
                        ProgressView(value: Double(progress.done), total: Double(progress.total))
                            .tint(Retro.orange)
                    }
                    Button("Cancelar", systemImage: "xmark") { model.cancelImport() }
                        .labelStyle(.iconOnly)
                        .font(.footnote.weight(.bold))
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                }
                .padding(.leading, 22)
                .padding(.trailing, 12)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
            } else if newCount > 0 {
                Button {
                    model.importNew()
                } label: {
                    Label(
                        newCount == 1 ? "Importar 1 novo" : "Importar \(newCount) novos",
                        systemImage: "arrow.down.to.line"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(RetroButtonStyle())
            } else {
                Label("Tudo importado", systemImage: "checkmark")
                    .labelStyle(size: 12)
                    .foregroundStyle(Retro.ink.opacity(0.75))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 13)
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

/// Botão principal: vidro tingido de amarelo, com letra preta.
struct RetroButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .heavy))
            .fontWidth(.expanded)
            .foregroundStyle(Retro.onYellow)
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
            .glassEffect(.regular.tint(Retro.yellow).interactive(), in: .capsule)
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// Miniaturas já carregadas, para a grade não reler o cartão a cada rolagem.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()

    init() {
        cache.countLimit = 600
    }

    /// A miniatura, se já estiver em memória.
    func cached(for item: MediaItem) -> CGImage? {
        cache.object(forKey: item.id as NSString)
    }

    func thumbnail(for item: MediaItem) async -> CGImage? {
        if let cached = cached(for: item) {
            return cached
        }
        let image = await Task.detached(priority: .utility) {
            JPEGTools.thumbnail(for: item, maxPixelSize: 400)
        }.value
        if let image {
            cache.setObject(image, forKey: item.id as NSString)
        }
        return image
    }
}
