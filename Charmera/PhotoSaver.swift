import CharmeraKit
import Foundation
import Photos

/// Saves the camera's photos and videos to the Photos library.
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
                // If the EXIF can't be written the photo is still saved, with the date only in the library.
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
            // Reuses the conversion if the video was already watched in the app. Photos takes the file.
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
