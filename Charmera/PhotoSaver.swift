import CharmeraKit
import Foundation
import Photos

/// Salva fotos e vídeos da câmera na biblioteca do Fotos.
enum PhotoSaver {
    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    static func save(_ item: MediaItem) async throws {
        switch item.kind {
        case .photo:
            let data = try await Task.detached {
                let original = try Data(contentsOf: item.url)
                // Se o EXIF não puder ser gravado, a foto entra mesmo assim, com a data só na biblioteca.
                return JPEGTools.embeddingCaptureDate(item.date, in: original) ?? original
            }.value
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = item.name
                request.addResource(with: .photo, data: data, options: options)
                request.creationDate = item.date
            }

        case .video:
            // Aproveita a conversão já feita se o vídeo foi assistido no app. O Fotos fica com o arquivo.
            let movie = try await VideoCache.shared.movie(for: item)
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = (item.name as NSString).deletingPathExtension + ".mov"
                options.shouldMoveFile = true
                request.addResource(with: .video, fileURL: movie, options: options)
                request.creationDate = item.date
            }
        }
    }
}
