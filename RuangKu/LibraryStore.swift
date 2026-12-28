import Foundation
import Photos
import SwiftUI

@MainActor
final class LibraryStore: ObservableObject {
    @Published var authStatus: PHAuthorizationStatus
    @Published var items: [MediaItem] = []
    @Published var isScanning: Bool = false
    @Published var scanProgress: Double = 0
    @Published var scannedCount: Int = 0
    @Published var totalToScan: Int = 0
    @Published var lastScanDate: Date?
    @Published var deviceFreeBytes: Int64 = 0
    @Published var deviceTotalBytes: Int64 = 0

    var summary: LibrarySummary {
        LibrarySummary.build(from: items)
    }

    var isAuthorized: Bool {
        authStatus == .authorized || authStatus == .limited
    }

    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("ruangku_index_v1.json")
    }()

    init() {
        self.authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        updateDeviceStorage()
        loadCache()
        if isAuthorized && items.isEmpty {
            startScan()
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

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let payload = try? JSONDecoder().decode(LibraryCachePayload.self, from: data) else {
            return
        }
        self.items = payload.items
        self.lastScanDate = payload.lastScanDate
    }

    func startScan() {
        guard !isScanning, isAuthorized else { return }
        isScanning = true
        scanProgress = 0
        scannedCount = 0
        totalToScan = 0
        updateDeviceStorage()

        let targetCacheURL = self.cacheURL

        Task.detached(priority: .userInitiated) {
            let fetchOptions = PHFetchOptions()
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
                let filename = resources.first(where: {
                    $0.type == .photo || $0.type == .video
                })?.originalFilename ?? resources.first?.originalFilename ?? "IMG_\(index)"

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
                    creationDate: asset.creationDate
                )
                scanned.append(item)

                let current = index + 1
                if current % 100 == 0 || current == total {
                    let progress = total > 0 ? Double(current) / Double(total) : 1.0
                    Task { @MainActor in
                        self.scannedCount = current
                        self.scanProgress = progress
                    }
                }
            }

            let now = Date()
            let payload = LibraryCachePayload(lastScanDate: now, items: scanned)
            if let encoded = try? JSONEncoder().encode(payload) {
                try? encoded.write(to: targetCacheURL, options: .atomic)
            }

            await MainActor.run {
                self.items = scanned
                self.lastScanDate = now
                self.scannedCount = total
                self.scanProgress = 1.0
                self.isScanning = false
                self.updateDeviceStorage()
            }
        }
    }
}
