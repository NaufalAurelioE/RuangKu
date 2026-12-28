import AVFoundation
import CoreMedia
import Foundation
import Photos
import SwiftUI

private final class ResumeOnceGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published var authStatus: PHAuthorizationStatus
    @Published var items: [MediaItem] = []
    @Published var albums: [AlbumInfo] = []
    @Published var isScanning: Bool = false
    @Published var scanStatusText: String = "Memindai galeri..."
    @Published var scanProgress: Double = 0
    @Published var scannedCount: Int = 0
    @Published var totalToScan: Int = 0
    @Published var isEnrichingVideos: Bool = false
    @Published var enrichedVideoCount: Int = 0
    @Published var totalVideosToEnrich: Int = 0
    @Published var lastScanDate: Date?
    @Published var deviceFreeBytes: Int64 = 0
    @Published var deviceTotalBytes: Int64 = 0
    @Published var recentlyDeletedBatch: [MediaItem] = []

    var summary: LibrarySummary {
        LibrarySummary.build(from: items)
    }

    var isAuthorized: Bool {
        authStatus == .authorized || authStatus == .limited
    }

    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("ruangku_index_v2.json")
    }()

    private var enrichTask: Task<Void, Never>?

    init() {
        self.authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        updateDeviceStorage()
        loadCache()
        if isAuthorized {
            if items.isEmpty {
                startScan()
            } else if items.contains(where: { $0.isVideo && ($0.codec == nil || $0.fps == nil) }) {
                startVideoMetadataEnrichment()
            }
        }
    }

    func refreshAuthorization() {
        authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        updateDeviceStorage()
    }

    func requestAccess() {
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            self.authStatus = status
            self.updateDeviceStorage()
            if self.isAuthorized {
                self.startScan()
            }
        }
    }

    func updateDeviceStorage() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeTotalCapacityKey
        ]) {
            deviceFreeBytes = values.volumeAvailableCapacityForImportantUsage ?? 0
            deviceTotalBytes = Int64(values.volumeTotalCapacity ?? 0)
        }
    }

    func albumNames(for item: MediaItem) -> [String] {
        guard !item.albumIDs.isEmpty else { return [] }
        let dict = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0.title) })
        return item.albumIDs.compactMap { dict[$0] }
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let payload = try? JSONDecoder().decode(LibraryCachePayload.self, from: data) else {
            return
        }
        self.items = payload.items
        self.albums = payload.albums
        self.lastScanDate = payload.lastScanDate
    }

    private func saveCache() {
        let payload = LibraryCachePayload(
            lastScanDate: lastScanDate ?? Date(),
            items: items,
            albums: albums
        )
        let url = cacheURL
        Task.detached(priority: .utility) {
            if let encoded = try? JSONEncoder().encode(payload) {
                try? encoded.write(to: url, options: .atomic)
            }
        }
    }

    func startScan() {
        guard !isScanning, isAuthorized else { return }
        enrichTask?.cancel()
        isEnrichingVideos = false
        isScanning = true
        scanStatusText = "Memindai galeri..."
        scanProgress = 0
        scannedCount = 0
        totalToScan = 0
        updateDeviceStorage()

        // Pertahankan cache codec/fps video lama agar scan ulang tetap cepat
        var existingVideoMeta: [String: (codec: String?, fps: Int?)] = [:]
        for item in items where item.isVideo && (item.codec != nil || item.fps != nil) {
            existingVideoMeta[item.id] = (item.codec, item.fps)
        }

        let targetCacheURL = self.cacheURL
        let preservedMeta = existingVideoMeta

        Task.detached(priority: .userInitiated) {
            // 1. Pre-fetch daftar album buatan pengguna
            var albumInfos: [AlbumInfo] = []
            var assetToAlbums: [String: [String]] = [:]

            let albumCollections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            albumCollections.enumerateObjects { collection, _, _ in
                let title = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Album"
                let assetsInAlbum = PHAsset.fetchAssets(in: collection, options: nil)
                let count = assetsInAlbum.count
                if count > 0 {
                    albumInfos.append(AlbumInfo(id: collection.localIdentifier, title: title, count: count))
                    assetsInAlbum.enumerateObjects { asset, _, _ in
                        assetToAlbums[asset.localIdentifier, default: []].append(collection.localIdentifier)
                    }
                }
            }
            albumInfos.sort { $0.count > $1.count }

            // 2. Fetch semua aset User Library
            let fetchOptions = PHFetchOptions()
            fetchOptions.includeAssetSourceTypes = [.typeUserLibrary]
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: fetchOptions)
            let total = result.count

            await MainActor.run {
                self.totalToScan = total
            }

            var scanned: [MediaItem] = []
            scanned.reserveCapacity(total)

            result.enumerateObjects { asset, index, _ in
                let resources = PHAssetResource.assetResources(for: asset)
                let primaryResource = resources.first(where: { $0.type == .photo || $0.type == .video }) ?? resources.first
                let filename = primaryResource?.originalFilename ?? "IMG_\(index)"

                let hasFullSize = resources.contains(where: {
                    $0.type == .fullSizePhoto || $0.type == .fullSizeVideo
                })
                let relevantResources: [PHAssetResource]
                if hasFullSize {
                    relevantResources = resources.filter {
                        $0.type == .fullSizePhoto || $0.type == .fullSizeVideo || $0.type == .fullSizePairedVideo
                    }
                } else {
                    relevantResources = resources.filter {
                        $0.type == .photo || $0.type == .video || $0.type == .pairedVideo
                    }
                }
                let finalResources = relevantResources.isEmpty ? resources.filter {
                    $0.type != .adjustmentData && $0.type != .adjustmentBasePhoto && $0.type != .adjustmentBaseVideo
                } : relevantResources

                var totalSize: Int64 = 0
                for res in finalResources {
                    if let num = res.value(forKey: "fileSize") as? NSNumber {
                        totalSize += num.int64Value
                    }
                }

                let isVideo = asset.mediaType == .video
                let isLivePhoto = asset.mediaSubtypes.contains(.photoLive)
                let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
                let lowerName = filename.lowercased()
                let isScreenRecording = isVideo && (lowerName.contains("screenrecording") || lowerName.contains("rpreplay"))

                let photoCodec: String? = isVideo ? nil : Self.detectPhotoCodec(from: primaryResource, filename: filename)
                let cachedVideo = preservedMeta[asset.localIdentifier]

                let item = MediaItem(
                    id: asset.localIdentifier,
                    filename: filename,
                    isVideo: isVideo,
                    isLivePhoto: isLivePhoto,
                    isScreenshot: isScreenshot,
                    isScreenRecording: isScreenRecording,
                    isFavorite: asset.isFavorite,
                    fileSize: totalSize,
                    width: asset.pixelWidth,
                    height: asset.pixelHeight,
                    duration: asset.duration,
                    creationDate: asset.creationDate,
                    codec: isVideo ? cachedVideo?.codec : photoCodec,
                    fps: isVideo ? cachedVideo?.fps : nil,
                    albumIDs: assetToAlbums[asset.localIdentifier] ?? []
                )
                scanned.append(item)

                let current = index + 1
                if current % 150 == 0 || current == total {
                    let progress = total > 0 ? Double(current) / Double(total) : 1.0
                    Task { @MainActor in
                        self.scannedCount = current
                        self.scanProgress = progress
                    }
                }
            }

            let now = Date()
            let payload = LibraryCachePayload(lastScanDate: now, items: scanned, albums: albumInfos)
            if let encoded = try? JSONEncoder().encode(payload) {
                try? encoded.write(to: targetCacheURL, options: .atomic)
            }

            await MainActor.run {
                self.items = scanned
                self.albums = albumInfos
                self.lastScanDate = now
                self.scannedCount = total
                self.scanProgress = 1.0
                self.isScanning = false
                self.updateDeviceStorage()
                self.startVideoMetadataEnrichment()
            }
        }
    }

    nonisolated private static func detectPhotoCodec(from resource: PHAssetResource?, filename: String) -> String {
        let uti = resource?.uniformTypeIdentifier.lowercased() ?? ""
        if uti.contains("heic") || uti.contains("heif") { return "HEIC" }
        if uti.contains("jpeg") || uti.contains("jpg") { return "JPEG" }
        if uti.contains("png") { return "PNG" }
        if uti.contains("gif") { return "GIF" }
        if uti.contains("webp") { return "WEBP" }
        if uti.contains("dng") || uti.contains("raw") { return "RAW" }

        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "heic", "heif": return "HEIC"
        case "jpg", "jpeg": return "JPEG"
        case "png": return "PNG"
        case "gif": return "GIF"
        case "webp": return "WEBP"
        case "dng", "raw", "cr2", "arw": return "RAW"
        default: return ext.isEmpty ? "Foto" : ext.uppercased()
        }
    }

    func startVideoMetadataEnrichment() {
        enrichTask?.cancel()
        let missingVideos = items
            .filter { $0.isVideo && ($0.codec == nil || $0.fps == nil) }
            .sorted { $0.fileSize > $1.fileSize }

        guard !missingVideos.isEmpty else {
            isEnrichingVideos = false
            return
        }

        isEnrichingVideos = true
        enrichedVideoCount = 0
        totalVideosToEnrich = missingVideos.count

        let idsToCheck = missingVideos.map { $0.id }

        enrichTask = Task {
            var pendingUpdates: [String: (codec: String?, fps: Int?)] = [:]
            var processed = 0

            for id in idsToCheck {
                if Task.isCancelled { break }
                let meta = await Self.readVideoMetadata(for: id)
                if meta.codec != nil || meta.fps != nil {
                    pendingUpdates[id] = meta
                }
                processed += 1

                if processed % 20 == 0 || processed == idsToCheck.count {
                    let updatesSnapshot = pendingUpdates
                    pendingUpdates.removeAll()
                    let doneCount = processed

                    if !updatesSnapshot.isEmpty {
                        var copy = self.items
                        for i in copy.indices {
                            if let upd = updatesSnapshot[copy[i].id] {
                                if let c = upd.codec { copy[i].codec = c }
                                if let f = upd.fps { copy[i].fps = f }
                            }
                        }
                        self.items = copy
                    }
                    self.enrichedVideoCount = doneCount
                }
            }

            if !Task.isCancelled {
                self.isEnrichingVideos = false
                self.saveCache()
            }
        }
    }

    nonisolated private static func readVideoMetadata(for localIdentifier: String) async -> (codec: String?, fps: Int?) {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = fetched.firstObject else { return (nil, nil) }

        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .fastFormat
        options.version = .current

        let avAsset: AVAsset? = await withCheckedContinuation { continuation in
            let guardOnce = ResumeOnceGuard()
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { result, _, _ in
                if guardOnce.tryClaim() {
                    continuation.resume(returning: result)
                }
            }
        }

        guard let avAsset = avAsset else { return (nil, nil) }
        do {
            let tracks = try await avAsset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { return (nil, nil) }
            let rawFPS = try await track.load(.nominalFrameRate)
            let roundedFPS = normalizeFPS(rawFPS)

            let formats = try await track.load(.formatDescriptions)
            var codecName: String?
            if let desc = formats.first {
                let subType = CMFormatDescriptionGetMediaSubType(desc)
                codecName = mapVideoCodec(subType)
            }
            return (codecName, roundedFPS)
        } catch {
            return (nil, nil)
        }
    }

    nonisolated private static func normalizeFPS(_ raw: Float) -> Int? {
        guard raw > 0 else { return nil }
        if raw >= 115 && raw <= 125 { return 120 }
        if raw >= 55 && raw <= 65 { return 60 }
        if raw >= 47 && raw <= 52 { return 50 }
        if raw >= 28 && raw <= 32 { return 30 }
        if raw >= 22 && raw <= 26 { return 24 }
        return Int(raw.rounded())
    }

    nonisolated private static func mapVideoCodec(_ subType: CMVideoCodecType) -> String {
        switch subType {
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, 0x68657631: // 'hev1'
            return "HEVC"
        case kCMVideoCodecType_H264:
            return "H.264"
        case 0x6170636E, 0x61706368, 0x61706373, 0x6170636F, 0x61703468, 0x61703478:
            return "ProRes"
        default:
            return "Video"
        }
    }

    func deleteItems(_ targetItems: [MediaItem]) async -> (success: Bool, deletedCount: Int, errorMessage: String?) {
        let ids = targetItems.map { $0.id }
        guard !ids.isEmpty else { return (false, 0, nil) }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        guard !assets.isEmpty else {
            return (false, 0, "File tidak ditemukan di galeri.")
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            let deletedIDSet = Set(assets.map { $0.localIdentifier })
            let removedItems = items.filter { deletedIDSet.contains($0.id) }
            items.removeAll { deletedIDSet.contains($0.id) }
            recentlyDeletedBatch = removedItems
            saveCache()
            updateDeviceStorage()
            return (true, removedItems.count, nil)
        } catch {
            return (false, 0, error.localizedDescription)
        }
    }
}
