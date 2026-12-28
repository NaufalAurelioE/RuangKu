import AVFoundation
import CoreMedia
import Foundation
import Photos
import SwiftUI
import UIKit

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

    // Settings & History
    @Published var settings: CompressionSettings {
        didSet { saveSettings() }
    }
    @Published var history: [CompressionRecord] = []

    // Compression Queue
    @Published var queueItems: [MediaItem] = []
    @Published var isCompressing: Bool = false
    @Published var isQueuePaused: Bool = false
    @Published var currentQueueIndex: Int = 0
    @Published var currentItemProgress: Double = 0
    @Published var currentItemName: String = ""
    @Published var queueCompletedCount: Int = 0
    @Published var queueSkippedCount: Int = 0
    @Published var queueFailedCount: Int = 0
    @Published var queueSavedBytes: Int64 = 0

    var summary: LibrarySummary {
        LibrarySummary.build(from: items)
    }

    var totalHistorySavedBytes: Int64 {
        history.reduce(0) { $0 + $1.savedBytes }
    }

    var pendingReviewCount: Int {
        history.filter { $0.status == .pendingReview }.count
    }

    /// ID item yang disembunyikan dari Scroll/Swipe saat toggle aktif:
    /// - pendingReview: baik asli maupun hasil kompres (menunggu di History -> Cek Mata)
    /// - completed: hasil kompresi saja (agar tidak dikompres ulang)
    var compressedOrPendingIDs: Set<String> {
        var ids = Set<String>()
        for rec in history {
            switch rec.status {
            case .pendingReview:
                ids.insert(rec.originalID)
                if let newID = rec.newID {
                    ids.insert(newID)
                }
            case .completed:
                if let newID = rec.newID {
                    ids.insert(newID)
                }
            case .skipped, .failed:
                break
            }
        }
        return ids
    }

    func isHiddenFromReviewLists(_ id: String) -> Bool {
        guard settings.hideCompressedInLists else { return false }
        return compressedOrPendingIDs.contains(id)
    }

    var isAuthorized: Bool {
        authStatus == .authorized || authStatus == .limited
    }

    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("ruangku_index_v2.json")
    }()

    private let historyURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("ruangku_history_v1.json")
    }()

    private let settingsKey = "ruangku_compression_settings_v1"

    private var enrichTask: Task<Void, Never>?
    private var compressionTask: Task<Void, Never>?
    private var currentCancelToken: CompressionCancelToken?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    init() {
        self.authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if let raw = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(CompressionSettings.self, from: raw) {
            self.settings = decoded
        } else {
            self.settings = CompressionSettings()
        }
        updateDeviceStorage()
        loadCache()
        loadHistory()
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

    private func saveSettings() {
        if let encoded = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(encoded, forKey: settingsKey)
        }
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

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? JSONDecoder().decode([CompressionRecord].self, from: data) else {
            return
        }
        self.history = decoded
    }

    private func saveHistory() {
        let snapshot = history
        let url = historyURL
        Task.detached(priority: .utility) {
            if let encoded = try? JSONEncoder().encode(snapshot) {
                try? encoded.write(to: url, options: .atomic)
            }
        }
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    // MARK: - Background Time Helper

    private func beginBackgroundGuard() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "RuangKuCompression") { [weak self] in
            Task { @MainActor in
                guard let self = self else { return }
                if self.isCompressing && !self.isQueuePaused {
                    self.isQueuePaused = true
                }
                self.endBackgroundGuard()
            }
        }
    }

    private func endBackgroundGuard() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    // MARK: - Pending Review Actions (Cek Mata)

    func approveCompressedRecord(_ record: CompressionRecord) async -> (success: Bool, errorMessage: String?) {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [record.originalID], options: nil)
        if let originalAsset = fetched.firstObject {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets([originalAsset] as NSArray)
                }
            } catch {
                return (false, error.localizedDescription)
            }
        }

        items.removeAll { $0.id == record.originalID }
        if let idx = history.firstIndex(where: { $0.id == record.id }) {
            history[idx].status = .completed
            history[idx].reason = "Disetujui (asli dipindah ke Recently Deleted)"
        }
        saveCache()
        saveHistory()
        updateDeviceStorage()
        return (true, nil)
    }

    func rejectCompressedRecord(_ record: CompressionRecord) async -> (success: Bool, errorMessage: String?) {
        if let newID = record.newID {
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [newID], options: nil)
            if let compressedAsset = fetched.firstObject {
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.deleteAssets([compressedAsset] as NSArray)
                    }
                } catch {
                    return (false, error.localizedDescription)
                }
            }
            items.removeAll { $0.id == newID }
        }

        if let idx = history.firstIndex(where: { $0.id == record.id }) {
            history[idx].status = .skipped
            history[idx].reason = "Dibatalkan user (file asli tetap disimpan)"
        }
        saveCache()
        saveHistory()
        updateDeviceStorage()
        return (true, nil)
    }

    // MARK: - Compression Queue

    func enqueueCompression(_ targets: [MediaItem]) {
        guard !targets.isEmpty else { return }
        let existingIDs = Set(queueItems.map { $0.id })
        let fresh = targets.filter { !existingIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }

        if isCompressing {
            queueItems.append(contentsOf: fresh)
            return
        }

        queueItems = fresh
        currentQueueIndex = 0
        currentItemProgress = 0
        queueCompletedCount = 0
        queueSkippedCount = 0
        queueFailedCount = 0
        queueSavedBytes = 0
        isQueuePaused = false
        isCompressing = true
        UIApplication.shared.isIdleTimerDisabled = true
        beginBackgroundGuard()
        runCompressionLoop()
    }

    @discardableResult
    func removeFromQueue(id: String) -> Bool {
        guard isCompressing else { return false }
        if let idx = queueItems.firstIndex(where: { $0.id == id }) {
            if idx > currentQueueIndex {
                queueItems.remove(at: idx)
                return true
            } else if idx == currentQueueIndex && queueItems.count == 1 {
                cancelQueue()
                return true
            }
        }
        return false
    }

    func togglePauseQueue() {
        isQueuePaused.toggle()
        if isQueuePaused {
            UIApplication.shared.isIdleTimerDisabled = false
            endBackgroundGuard()
        } else if isCompressing {
            UIApplication.shared.isIdleTimerDisabled = true
            beginBackgroundGuard()
        }
    }

    func cancelQueue() {
        currentCancelToken?.cancel()
        compressionTask?.cancel()
        isCompressing = false
        isQueuePaused = false
        currentItemProgress = 0
        currentItemName = ""
        queueItems.removeAll()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundGuard()
        updateDeviceStorage()
    }

    private func runCompressionLoop() {
        compressionTask?.cancel()
        compressionTask = Task {
            while currentQueueIndex < queueItems.count {
                if Task.isCancelled { break }
                while isQueuePaused {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if Task.isCancelled { break }
                }
                if Task.isCancelled { break }

                updateDeviceStorage()
                let item = queueItems[currentQueueIndex]
                currentItemName = item.filename
                currentItemProgress = 0

                let cancelToken = CompressionCancelToken()
                currentCancelToken = cancelToken
                let currentSettings = settings
                let freeBytes = deviceFreeBytes

                let result = await CompressionEngine.compress(
                    item: item,
                    settings: currentSettings,
                    deviceFreeBytes: freeBytes,
                    cancelToken: cancelToken
                ) { progress in
                    Task { @MainActor in
                        self.currentItemProgress = progress
                    }
                }

                currentCancelToken = nil
                if Task.isCancelled { break }

                let record = CompressionRecord(
                    id: UUID(),
                    date: Date(),
                    originalID: item.id,
                    newID: result.newAssetID,
                    filename: item.filename,
                    isVideo: item.isVideo,
                    originalBytes: item.fileSize,
                    compressedBytes: result.compressedBytes,
                    status: result.status,
                    reason: result.reason
                )
                history.insert(record, at: 0)
                saveHistory()

                switch result.status {
                case .completed:
                    queueCompletedCount += 1
                    queueSavedBytes += record.savedBytes
                    items.removeAll { $0.id == item.id }
                    if let newID = result.newAssetID, let newSize = result.compressedBytes {
                        let newItem = makeUpdatedItem(from: item, newID: newID, newSize: newSize, settings: currentSettings)
                        items.insert(newItem, at: 0)
                    }
                    saveCache()
                case .pendingReview:
                    queueCompletedCount += 1
                    queueSavedBytes += record.savedBytes
                    if let newID = result.newAssetID, let newSize = result.compressedBytes {
                        let newItem = makeUpdatedItem(from: item, newID: newID, newSize: newSize, settings: currentSettings)
                        items.insert(newItem, at: 0)
                        saveCache()
                    }
                case .skipped:
                    queueSkippedCount += 1
                case .failed:
                    queueFailedCount += 1
                }

                currentQueueIndex += 1
                updateDeviceStorage()
            }

            isCompressing = false
            isQueuePaused = false
            currentItemProgress = 0
            UIApplication.shared.isIdleTimerDisabled = false
            endBackgroundGuard()
            updateDeviceStorage()
        }
    }

    private func makeUpdatedItem(from original: MediaItem, newID: String, newSize: Int64, settings: CompressionSettings) -> MediaItem {
        let newCodec: String = original.isVideo
            ? settings.resolvedVideoCodec(for: original).title
            : settings.resolvedPhotoCodec(for: original).title
        return MediaItem(
            id: newID,
            filename: original.filename,
            isVideo: original.isVideo,
            isLivePhoto: false,
            isScreenshot: original.isScreenshot,
            isScreenRecording: original.isScreenRecording,
            isFavorite: original.isFavorite,
            fileSize: newSize,
            width: original.width,
            height: original.height,
            duration: original.duration,
            creationDate: original.creationDate,
            codec: newCodec,
            fps: original.fps,
            albumIDs: original.albumIDs
        )
    }

    // MARK: - Gallery Scanner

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

        var existingVideoMeta: [String: (codec: String?, fps: Int?)] = [:]
        for item in items where item.isVideo && (item.codec != nil || item.fps != nil) {
            existingVideoMeta[item.id] = (item.codec, item.fps)
        }

        let targetCacheURL = self.cacheURL
        let preservedMeta = existingVideoMeta

        Task.detached(priority: .userInitiated) {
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
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, 0x68657631:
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

            // Auto-sinkron status History jika file asli/kompres dihapus manual
            var historyChanged = false
            for idx in history.indices where history[idx].status == .pendingReview {
                let origDeleted = deletedIDSet.contains(history[idx].originalID)
                let newDeleted = history[idx].newID.map { deletedIDSet.contains($0) } ?? false
                if origDeleted && newDeleted {
                    history[idx].status = .skipped
                    history[idx].reason = "File asli & hasil kompres sudah dihapus"
                    historyChanged = true
                } else if origDeleted {
                    history[idx].status = .completed
                    history[idx].reason = "File asli sudah dihapus"
                    historyChanged = true
                } else if newDeleted {
                    history[idx].status = .skipped
                    history[idx].reason = "File hasil kompres sudah dihapus"
                    historyChanged = true
                }
            }
            if historyChanged {
                saveHistory()
            }

            saveCache()
            updateDeviceStorage()
            return (true, removedItems.count, nil)
        } catch {
            return (false, 0, error.localizedDescription)
        }
    }

    func markAssetsDeletedExternally(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let deletedIDSet = Set(ids)
        items.removeAll { deletedIDSet.contains($0.id) }

        var historyChanged = false
        for idx in history.indices where history[idx].status == .pendingReview {
            if deletedIDSet.contains(history[idx].originalID) {
                history[idx].status = .completed
                history[idx].reason = "File asli dipindah setelah upload Drive"
                historyChanged = true
            } else if let nid = history[idx].newID, deletedIDSet.contains(nid) {
                history[idx].status = .skipped
                history[idx].reason = "File kompres dihapus setelah upload"
                historyChanged = true
            }
        }
        if historyChanged {
            saveHistory()
        }
        saveCache()
        updateDeviceStorage()
    }
}
