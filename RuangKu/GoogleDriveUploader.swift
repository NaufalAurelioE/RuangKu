import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

struct DriveUploadTarget: Identifiable, Sendable {
    var id: String { "\(localAssetID)_\(isCompressedCopy ? "comp" : "orig")" }
    let localAssetID: String
    let filename: String
    let expectedSizeBytes: Int64
    let isVideo: Bool
    let isLivePhoto: Bool
    let isCompressedCopy: Bool
}

final class DriveCancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private final class DriveResumeOnceGuard: @unchecked Sendable {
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

struct DriveUploadedFileResult: Sendable {
    let driveFileID: String
    let name: String
    let sizeBytes: Int64
    let webViewLink: String?
}

enum GoogleDriveUploader {
    private static let chunkSize: Int = 8 * 1024 * 1024 // 8 MB (kelipatan 256 KB)
    private static let maxRetriesPerChunk: Int = 3

    static func uploadFileResumable(
        fileURL: URL,
        fileName: String,
        mimeType: String,
        parentFolderID: String,
        accessToken: String,
        cancelToken: DriveCancelToken,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> DriveUploadedFileResult {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let totalBytes = (attrs[.size] as? NSNumber)?.int64Value,
              totalBytes > 0 else {
            throw GoogleDriveError.custom("File sementara kosong atau tidak ditemukan.")
        }

        // 1. Inisiasi sesi resumable upload
        let initURL = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id,name,size,webViewLink")!
        var initReq = URLRequest(url: initURL)
        initReq.httpMethod = "POST"
        initReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        initReq.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        initReq.setValue(mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
        initReq.setValue("\(totalBytes)", forHTTPHeaderField: "X-Upload-Content-Length")

        let meta: [String: Any] = [
            "name": fileName,
            "parents": [parentFolderID]
        ]
        initReq.httpBody = try JSONSerialization.data(withJSONObject: meta)

        let (initData, initResp) = try await URLSession.shared.data(for: initReq)
        guard let initHTTP = initResp as? HTTPURLResponse else {
            throw GoogleDriveError.invalidResponse("Gagal memulai sesi upload")
        }
        guard (200...299).contains(initHTTP.statusCode),
              let sessionLocation = initHTTP.value(forHTTPHeaderField: "Location"),
              let sessionURL = URL(string: sessionLocation) else {
            let msg = parseErrorMessage(data: initData, code: initHTTP.statusCode)
            if initHTTP.statusCode == 401 { throw GoogleDriveError.tokenExpired }
            throw GoogleDriveError.apiError(initHTTP.statusCode, msg)
        }

        // 2. Streaming per chunk 8 MB dari disk
        let fileHandle = try FileHandle(forReadingFrom: fileURL)
        defer { try? fileHandle.close() }

        var offset: Int64 = 0
        var finalResult: DriveUploadedFileResult?

        while offset < totalBytes {
            if cancelToken.isCancelled {
                throw CancellationError()
            }

            let remaining = totalBytes - offset
            let readLength = Int(min(Int64(chunkSize), remaining))

            try fileHandle.seek(toOffset: UInt64(offset))
            let chunkData: Data = try autoreleasepool {
                guard let data = try fileHandle.read(upToCount: readLength), !data.isEmpty else {
                    throw GoogleDriveError.custom("Gagal membaca data file pada posisi \(offset).")
                }
                return data
            }

            let rangeEnd = offset + Int64(chunkData.count) - 1
            var attempt = 0
            var chunkDone = false

            while !chunkDone {
                if cancelToken.isCancelled {
                    throw CancellationError()
                }
                attempt += 1

                var putReq = URLRequest(url: sessionURL)
                putReq.httpMethod = "PUT"
                putReq.timeoutInterval = 180
                putReq.setValue("\(chunkData.count)", forHTTPHeaderField: "Content-Length")
                putReq.setValue("bytes \(offset)-\(rangeEnd)/\(totalBytes)", forHTTPHeaderField: "Content-Range")
                putReq.setValue(mimeType, forHTTPHeaderField: "Content-Type")

                do {
                    let (respData, resp) = try await URLSession.shared.upload(for: putReq, from: chunkData)
                    guard let httpResp = resp as? HTTPURLResponse else {
                        throw GoogleDriveError.invalidResponse("Respons upload tidak valid")
                    }

                    if httpResp.statusCode == 308 {
                        if let rangeHeader = httpResp.value(forHTTPHeaderField: "Range"),
                           let nextOffset = parseNextOffset(from: rangeHeader) {
                            offset = nextOffset
                        } else {
                            offset = rangeEnd + 1
                        }
                        onProgress(min(offset, totalBytes), totalBytes)
                        chunkDone = true
                    } else if (200...299).contains(httpResp.statusCode) {
                        let json = (try? JSONSerialization.jsonObject(with: respData)) as? [String: Any] ?? [:]
                        guard let fid = json["id"] as? String else {
                            throw GoogleDriveError.invalidResponse("ID file Drive tidak dikembalikan")
                        }
                        let name = (json["name"] as? String) ?? fileName
                        let reportedSize = (json["size"] as? String).flatMap { Int64($0) } ?? totalBytes
                        let link = json["webViewLink"] as? String
                        // Verifikasi ukuran byte-per-byte
                        if reportedSize != totalBytes {
                            throw GoogleDriveError.custom("Verifikasi ukuran gagal (\(reportedSize) != \(totalBytes) bytes).")
                        }
                        finalResult = DriveUploadedFileResult(
                            driveFileID: fid,
                            name: name,
                            sizeBytes: reportedSize,
                            webViewLink: link
                        )
                        offset = totalBytes
                        onProgress(totalBytes, totalBytes)
                        chunkDone = true
                    } else if httpResp.statusCode >= 500 || httpResp.statusCode == 429 {
                        if attempt >= maxRetriesPerChunk {
                            let msg = parseErrorMessage(data: respData, code: httpResp.statusCode)
                            throw GoogleDriveError.apiError(httpResp.statusCode, msg)
                        }
                        try await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                        if let synced = await queryUploadedOffset(sessionURL: sessionURL, totalBytes: totalBytes) {
                            offset = synced
                            if offset > rangeEnd {
                                onProgress(min(offset, totalBytes), totalBytes)
                                chunkDone = true
                            }
                        }
                    } else {
                        let msg = parseErrorMessage(data: respData, code: httpResp.statusCode)
                        if httpResp.statusCode == 401 { throw GoogleDriveError.tokenExpired }
                        throw GoogleDriveError.apiError(httpResp.statusCode, msg)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let driveErr as GoogleDriveError {
                    throw driveErr
                } catch {
                    if attempt >= maxRetriesPerChunk {
                        throw error
                    }
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                    if let synced = await queryUploadedOffset(sessionURL: sessionURL, totalBytes: totalBytes) {
                        offset = synced
                        if offset > rangeEnd {
                            onProgress(min(offset, totalBytes), totalBytes)
                            chunkDone = true
                        }
                    }
                }
            }
        }

        guard let result = finalResult else {
            throw GoogleDriveError.invalidResponse("Upload selesai tanpa hasil file.")
        }
        return result
    }

    private static func queryUploadedOffset(sessionURL: URL, totalBytes: Int64) async -> Int64? {
        var req = URLRequest(url: sessionURL)
        req.httpMethod = "PUT"
        req.setValue("0", forHTTPHeaderField: "Content-Length")
        req.setValue("bytes */\(totalBytes)", forHTTPHeaderField: "Content-Range")
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode == 308,
              let rangeHeader = http.value(forHTTPHeaderField: "Range") else {
            return nil
        }
        return parseNextOffset(from: rangeHeader)
    }

    private static func parseNextOffset(from rangeHeader: String) -> Int64? {
        // Format: "bytes=0-8388607"
        let cleaned = rangeHeader.replacingOccurrences(of: "bytes=", with: "")
        let parts = cleaned.split(separator: "-")
        guard parts.count == 2, let lastByte = Int64(parts[1]) else { return nil }
        return lastByte + 1
    }

    private static func parseErrorMessage(data: Data, code: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = json["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return msg
        }
        return String(data: data, encoding: .utf8) ?? "HTTP \(code)"
    }

    // MARK: - Streaming Export from Apple Photos (100% Original, Low RAM)

    static func exportOriginalResources(for localAssetID: String, preferredName: String) async throws -> [(url: URL, filename: String, mimeType: String)] {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localAssetID], options: nil)
        guard let asset = fetched.firstObject else {
            throw GoogleDriveError.custom("File tidak ditemukan di Apple Photos.")
        }

        let resources = PHAssetResource.assetResources(for: asset)
        let hasFullSize = resources.contains { $0.type == .fullSizePhoto || $0.type == .fullSizeVideo }
        let selected: [PHAssetResource]
        if hasFullSize {
            selected = resources.filter {
                $0.type == .fullSizePhoto || $0.type == .fullSizeVideo || $0.type == .fullSizePairedVideo
            }
        } else {
            selected = resources.filter {
                $0.type == .photo || $0.type == .video || $0.type == .pairedVideo
            }
        }

        guard !selected.isEmpty else {
            throw GoogleDriveError.custom("Resource asli tidak tersedia secara lokal.")
        }

        var exported: [(url: URL, filename: String, mimeType: String)] = []
        let baseName = (preferredName as NSString).deletingPathExtension

        do {
            for res in selected {
                let rawName = res.originalFilename
                let ext = (rawName as NSString).pathExtension.isEmpty
                    ? defaultExtension(for: res)
                    : (rawName as NSString).pathExtension.lowercased()
                let uploadName: String
                if selected.count > 1 {
                    let finalBase = baseName.isEmpty ? (rawName as NSString).deletingPathExtension : baseName
                    uploadName = "\(finalBase).\(ext)"
                } else {
                    uploadName = rawName.isEmpty ? "\(baseName).\(ext)" : rawName
                }

                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ruangku_gdrive_\(UUID().uuidString).\(ext)")

                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = false

                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let guardOnce = DriveResumeOnceGuard()
                    PHAssetResourceManager.default().writeData(for: res, toFile: tempURL, options: options) { error in
                        guard guardOnce.tryClaim() else { return }
                        if let error = error {
                            try? FileManager.default.removeItem(at: tempURL)
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    }
                }

                let mime = mimeType(for: res, fileExtension: ext)
                exported.append((url: tempURL, filename: uploadName, mimeType: mime))
            }
            return exported
        } catch {
            for item in exported {
                try? FileManager.default.removeItem(at: item.url)
            }
            throw error
        }
    }

    private static func defaultExtension(for resource: PHAssetResource) -> String {
        switch resource.type {
        case .video, .fullSizeVideo, .pairedVideo, .fullSizePairedVideo:
            return "mov"
        default:
            return "heic"
        }
    }

    private static func mimeType(for resource: PHAssetResource, fileExtension: String) -> String {
        if let ut = UTType(resource.uniformTypeIdentifier), let mime = ut.preferredMIMEType {
            return mime
        }
        switch fileExtension.lowercased() {
        case "mov": return "video/quicktime"
        case "mp4", "m4v": return "video/mp4"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "dng": return "image/x-adobe-dng"
        default: return "application/octet-stream"
        }
    }
}

// MARK: - Upload Queue Manager

@MainActor
final class DriveUploadQueueManager: ObservableObject {
    @Published var isUploading: Bool = false
    @Published var isPaused: Bool = false
    @Published var queueTargets: [DriveUploadTarget] = []
    @Published var currentIndex: Int = 0
    @Published var currentFilename: String = ""
    @Published var currentFolderName: String = ""
    @Published var currentFileProgress: Double = 0
    @Published var currentBytesSent: Int64 = 0
    @Published var currentTotalBytes: Int64 = 0
    @Published var completedCount: Int = 0
    @Published var failedCount: Int = 0
    @Published var uploadedTotalBytes: Int64 = 0
    @Published var lastSummaryMessage: String?

    private var uploadTask: Task<Void, Never>?
    private var currentCancelToken: DriveCancelToken?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private func beginBackgroundGuard() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "RuangKuDriveUpload") { [weak self] in
            Task { @MainActor in
                guard let self = self else { return }
                if self.isUploading && !self.isPaused {
                    self.isPaused = true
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

    func enqueue(
        targets: [DriveUploadTarget],
        folder: DriveFolder,
        driveService: GoogleDriveService,
        onLocalDeleted: @escaping ([String]) -> Void
    ) {
        guard !targets.isEmpty else { return }
        guard driveService.isSignedIn else {
            lastSummaryMessage = "Silakan login ke Google Drive terlebih dahulu di Settings."
            return
        }

        driveService.settings.lastFolderID = folder.id
        driveService.settings.lastFolderName = folder.name

        if isUploading {
            let existing = Set(queueTargets.map { $0.id })
            let fresh = targets.filter { !existing.contains($0.id) }
            queueTargets.append(contentsOf: fresh)
            return
        }

        queueTargets = targets
        currentIndex = 0
        currentFolderName = folder.name
        currentFileProgress = 0
        currentBytesSent = 0
        currentTotalBytes = 0
        completedCount = 0
        failedCount = 0
        uploadedTotalBytes = 0
        lastSummaryMessage = nil
        isPaused = false
        isUploading = true
        UIApplication.shared.isIdleTimerDisabled = true
        beginBackgroundGuard()

        runLoop(folder: folder, driveService: driveService, onLocalDeleted: onLocalDeleted)
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            UIApplication.shared.isIdleTimerDisabled = false
            endBackgroundGuard()
        } else if isUploading {
            UIApplication.shared.isIdleTimerDisabled = true
            beginBackgroundGuard()
        }
    }

    func cancelAll() {
        currentCancelToken?.cancel()
        uploadTask?.cancel()
        isUploading = false
        isPaused = false
        currentFileProgress = 0
        currentFilename = ""
        queueTargets.removeAll()
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundGuard()
    }

    private func runLoop(
        folder: DriveFolder,
        driveService: GoogleDriveService,
        onLocalDeleted: @escaping ([String]) -> Void
    ) {
        uploadTask?.cancel()
        uploadTask = Task {
            var deletedIDs: [String] = []

            while currentIndex < queueTargets.count {
                if Task.isCancelled { break }
                while isPaused {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if Task.isCancelled { break }
                }
                if Task.isCancelled { break }

                let target = queueTargets[currentIndex]
                currentFilename = target.filename
                currentFileProgress = 0
                currentBytesSent = 0
                currentTotalBytes = target.expectedSizeBytes

                let cancelToken = DriveCancelToken()
                currentCancelToken = cancelToken

                do {
                    // Cek ruang temp lokal iPhone
                    let freeLocal = currentDeviceFreeBytes()
                    let bufferBytes = Int64(driveService.settings.safetyBufferGB * 1_000_000_000.0)
                    if freeLocal > 0 && freeLocal < target.expectedSizeBytes + bufferBytes {
                        throw GoogleDriveError.custom("Sisa ruang iPhone tidak cukup untuk salin sementara.")
                    }

                    // Ambil token segar
                    let token = try await driveService.validAccessToken()

                    // Export streaming ke disk sementara
                    let exportedFiles = try await GoogleDriveUploader.exportOriginalResources(
                        for: target.localAssetID,
                        preferredName: target.filename
                    )
                    defer {
                        for f in exportedFiles {
                            try? FileManager.default.removeItem(at: f.url)
                        }
                    }

                    let totalActualBytes: Int64 = exportedFiles.reduce(0) { sum, f in
                        let s = (try? FileManager.default.attributesOfItem(atPath: f.url.path)[.size] as? NSNumber)?.int64Value ?? 0
                        return sum + s
                    }
                    currentTotalBytes = totalActualBytes

                    var cumulativeSent: Int64 = 0
                    var lastResult: DriveUploadedFileResult?

                    for fileItem in exportedFiles {
                        let baseSent = cumulativeSent
                        let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileItem.url.path)[.size] as? NSNumber)?.int64Value ?? 0

                        let uploaded = try await GoogleDriveUploader.uploadFileResumable(
                            fileURL: fileItem.url,
                            fileName: fileItem.filename,
                            mimeType: fileItem.mimeType,
                            parentFolderID: folder.id,
                            accessToken: token,
                            cancelToken: cancelToken
                        ) { sent, _ in
                            let overallSent = baseSent + sent
                            let pct = totalActualBytes > 0 ? Double(overallSent) / Double(totalActualBytes) : 0
                            Task { @MainActor in
                                self.currentBytesSent = overallSent
                                self.currentFileProgress = min(max(pct, 0), 1)
                            }
                        }
                        cumulativeSent += fileSize
                        lastResult = uploaded
                    }

                    // Semua file bagian terverifikasi byte-per-byte
                    var note: String? = target.isLivePhoto ? "Live Photo (foto + video)" : nil
                    if driveService.settings.deleteAfterUpload && !target.isCompressedCopy {
                        let ok = await deleteLocalAsset(localID: target.localAssetID)
                        if ok {
                            deletedIDs.append(target.localAssetID)
                            note = (note != nil ? "\(note!) · " : "") + "Asli dipindah ke Recently Deleted"
                        } else {
                            note = (note != nil ? "\(note!) · " : "") + "File iPhone batal dihapus (aman)"
                        }
                    }

                    driveService.appendRecord(
                        DriveUploadRecord(
                            id: UUID(),
                            date: Date(),
                            localAssetID: target.localAssetID,
                            filename: target.filename,
                            folderID: folder.id,
                            folderName: folder.name,
                            driveFileID: lastResult?.driveFileID,
                            webViewLink: lastResult?.webViewLink,
                            sizeBytes: totalActualBytes,
                            isCompressedCopy: target.isCompressedCopy,
                            isVideo: target.isVideo,
                            isLivePhoto: target.isLivePhoto,
                            status: .uploaded,
                            message: note
                        )
                    )
                    completedCount += 1
                    uploadedTotalBytes += totalActualBytes
                } catch is CancellationError {
                    driveService.appendRecord(
                        DriveUploadRecord(
                            id: UUID(),
                            date: Date(),
                            localAssetID: target.localAssetID,
                            filename: target.filename,
                            folderID: folder.id,
                            folderName: folder.name,
                            driveFileID: nil,
                            webViewLink: nil,
                            sizeBytes: target.expectedSizeBytes,
                            isCompressedCopy: target.isCompressedCopy,
                            isVideo: target.isVideo,
                            isLivePhoto: target.isLivePhoto,
                            status: .cancelled,
                            message: "Dibatalkan"
                        )
                    )
                    break
                } catch {
                    driveService.appendRecord(
                        DriveUploadRecord(
                            id: UUID(),
                            date: Date(),
                            localAssetID: target.localAssetID,
                            filename: target.filename,
                            folderID: folder.id,
                            folderName: folder.name,
                            driveFileID: nil,
                            webViewLink: nil,
                            sizeBytes: target.expectedSizeBytes,
                            isCompressedCopy: target.isCompressedCopy,
                            isVideo: target.isVideo,
                            isLivePhoto: target.isLivePhoto,
                            status: .failed,
                            message: error.localizedDescription
                        )
                    )
                    failedCount += 1
                }

                currentCancelToken = nil
                currentIndex += 1
            }

            if !deletedIDs.isEmpty {
                onLocalDeleted(deletedIDs)
            }
            _ = try? await driveService.fetchAccountAndQuota()

            isUploading = false
            isPaused = false
            currentFileProgress = 0
            currentFilename = ""
            UIApplication.shared.isIdleTimerDisabled = false
            endBackgroundGuard()
            lastSummaryMessage = "Upload selesai: \(completedCount) berhasil, \(failedCount) gagal."
        }
    }

    private func currentDeviceFreeBytes() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) {
            return values.volumeAvailableCapacityForImportantUsage ?? 0
        }
        return 0
    }

    private func deleteLocalAsset(localID: String) async -> Bool {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
        guard let asset = fetched.firstObject else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets([asset] as NSArray)
            }
            return true
        } catch {
            return false
        }
    }
}
