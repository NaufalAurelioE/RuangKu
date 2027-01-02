import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers
import UserNotifications

struct DriveUploadTarget: Identifiable, Codable, Sendable {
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

// MARK: - Background URLSession Delegate Coordinator

private final class BackgroundUploadCoordinator: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var receivedData: [Int: Data] = [:]
    private var progressHandlers: [Int: @Sendable (Int64, Int64) -> Void] = [:]
    private var continuations: [Int: CheckedContinuation<(Data, HTTPURLResponse?), Error>] = [:]
    private var activeTasks: [Int: URLSessionTask] = [:]

    lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: GoogleDriveUploader.backgroundSessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 180
        config.timeoutIntervalForResource = 60 * 60 * 6 // maks 6 jam per file
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func performFileUpload(
        request: URLRequest,
        fileURL: URL,
        cancelToken: DriveCancelToken,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> (Data, HTTPURLResponse?) {
        if cancelToken.isCancelled {
            throw CancellationError()
        }

        let task = session.uploadTask(with: request, fromFile: fileURL)
        let taskID = task.taskIdentifier

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                receivedData[taskID] = Data()
                progressHandlers[taskID] = onProgress
                continuations[taskID] = continuation
                activeTasks[taskID] = task
                lock.unlock()

                if cancelToken.isCancelled {
                    task.cancel()
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            cancelTask(taskID: taskID)
        }
    }

    func cancelActiveIfNeeded() {
        lock.lock()
        let tasks = Array(activeTasks.values)
        lock.unlock()
        for t in tasks { t.cancel() }
    }

    private func cancelTask(taskID: Int) {
        lock.lock()
        let task = activeTasks[taskID]
        lock.unlock()
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        lock.lock()
        let handler = progressHandlers[task.taskIdentifier]
        lock.unlock()
        handler?(totalBytesSent, totalBytesExpectedToSend)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        receivedData[dataTask.taskIdentifier, default: Data()].append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        lock.lock()
        let cont = continuations.removeValue(forKey: taskID)
        let data = receivedData.removeValue(forKey: taskID) ?? Data()
        progressHandlers.removeValue(forKey: taskID)
        activeTasks.removeValue(forKey: taskID)
        lock.unlock()

        guard let cont = cont else { return }
        if let error = error {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                cont.resume(throwing: CancellationError())
            } else {
                cont.resume(throwing: error)
            }
            return
        }
        cont.resume(returning: (data, task.response as? HTTPURLResponse))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            let handler = AppDelegate.backgroundURLCompletionHandler
            AppDelegate.backgroundURLCompletionHandler = nil
            handler?()
        }
    }
}

enum GoogleDriveUploader {
    static let backgroundSessionIdentifier = "com.ruangku.app.gdrive.bg"
    private static let maxRetriesPerFile: Int = 3
    private static let coordinator = BackgroundUploadCoordinator()

    static func cancelActiveBackgroundTask() {
        coordinator.cancelActiveIfNeeded()
    }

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

        // 2. Upload file via Background URLSession (streaming langsung dari disk oleh iOS)
        var offset: Int64 = 0
        var attempt = 0
        var sliceTempURL: URL?
        defer {
            if let sliceURL = sliceTempURL {
                try? FileManager.default.removeItem(at: sliceURL)
            }
        }

        while attempt < maxRetriesPerFile {
            if cancelToken.isCancelled {
                throw CancellationError()
            }
            attempt += 1

            let uploadSourceURL: URL
            let rangeHeaderValue: String
            let uploadLength: Int64

            if offset == 0 {
                uploadSourceURL = fileURL
                uploadLength = totalBytes
                rangeHeaderValue = "bytes 0-\(totalBytes - 1)/\(totalBytes)"
            } else {
                if let prev = sliceTempURL {
                    try? FileManager.default.removeItem(at: prev)
                }
                let partialURL = try createRemainingSliceFile(from: fileURL, offset: offset, totalBytes: totalBytes)
                sliceTempURL = partialURL
                uploadSourceURL = partialURL
                uploadLength = totalBytes - offset
                rangeHeaderValue = "bytes \(offset)-\(totalBytes - 1)/\(totalBytes)"
            }

            var putReq = URLRequest(url: sessionURL)
            putReq.httpMethod = "PUT"
            putReq.setValue("\(uploadLength)", forHTTPHeaderField: "Content-Length")
            putReq.setValue(rangeHeaderValue, forHTTPHeaderField: "Content-Range")
            putReq.setValue(mimeType, forHTTPHeaderField: "Content-Type")

            let baseOffset = offset
            do {
                let (respData, httpResp) = try await coordinator.performFileUpload(
                    request: putReq,
                    fileURL: uploadSourceURL,
                    cancelToken: cancelToken
                ) { sent, _ in
                    onProgress(min(baseOffset + sent, totalBytes), totalBytes)
                }

                guard let http = httpResp else {
                    throw GoogleDriveError.invalidResponse("Respons upload tidak valid")
                }

                if (200...299).contains(http.statusCode) {
                    let json = (try? JSONSerialization.jsonObject(with: respData)) as? [String: Any] ?? [:]
                    guard let fid = json["id"] as? String else {
                        throw GoogleDriveError.invalidResponse("ID file Drive tidak dikembalikan")
                    }
                    let name = (json["name"] as? String) ?? fileName
                    let reportedSize = (json["size"] as? String).flatMap { Int64($0) } ?? totalBytes
                    let link = json["webViewLink"] as? String
                    if reportedSize != totalBytes {
                        throw GoogleDriveError.custom("Verifikasi ukuran gagal (\(reportedSize) != \(totalBytes) bytes).")
                    }
                    onProgress(totalBytes, totalBytes)
                    return DriveUploadedFileResult(
                        driveFileID: fid,
                        name: name,
                        sizeBytes: reportedSize,
                        webViewLink: link
                    )
                } else if http.statusCode == 308 {
                    if let rh = http.value(forHTTPHeaderField: "Range"),
                       let nextOff = parseNextOffset(from: rh),
                       nextOff < totalBytes {
                        offset = nextOff
                        continue
                    }
                    throw GoogleDriveError.invalidResponse("Upload terhenti di tengah (308)")
                } else if http.statusCode >= 500 || http.statusCode == 429 {
                    if attempt >= maxRetriesPerFile {
                        let msg = parseErrorMessage(data: respData, code: http.statusCode)
                        throw GoogleDriveError.apiError(http.statusCode, msg)
                    }
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                    if let synced = await queryUploadedOffset(sessionURL: sessionURL, totalBytes: totalBytes), synced < totalBytes {
                        offset = synced
                    }
                } else {
                    let msg = parseErrorMessage(data: respData, code: http.statusCode)
                    if http.statusCode == 401 { throw GoogleDriveError.tokenExpired }
                    throw GoogleDriveError.apiError(http.statusCode, msg)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let driveErr as GoogleDriveError {
                throw driveErr
            } catch {
                if attempt >= maxRetriesPerFile {
                    throw error
                }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                if let synced = await queryUploadedOffset(sessionURL: sessionURL, totalBytes: totalBytes), synced < totalBytes {
                    offset = synced
                }
            }
        }

        throw GoogleDriveError.custom("Upload gagal setelah \(maxRetriesPerFile) kali percobaan.")
    }

    private static func createRemainingSliceFile(from sourceURL: URL, offset: Int64, totalBytes: Int64) throws -> URL {
        let sliceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruangku_slice_\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: sliceURL.path, contents: nil)

        let reader = try FileHandle(forReadingFrom: sourceURL)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: sliceURL)
        defer { try? writer.close() }

        try reader.seek(toOffset: UInt64(offset))
        let bufferSize = 4 * 1024 * 1024
        var copied: Int64 = offset
        while copied < totalBytes {
            let chunk: Data? = try autoreleasepool {
                try reader.read(upToCount: bufferSize)
            }
            guard let data = chunk, !data.isEmpty else { break }
            try writer.write(contentsOf: data)
            copied += Int64(data.count)
        }
        return sliceURL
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

    // MARK: - Export dengan Nama Asli Rapi (Tanpa "FullSizeRender")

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
        let preferredExt = (preferredName as NSString).pathExtension

        do {
            for res in selected {
                let rawName = res.originalFilename
                let rawExt = (rawName as NSString).pathExtension.lowercased()
                let ext = rawExt.isEmpty ? defaultExtension(for: res) : rawExt

                // Selalu pakai nama asli (misal IMG_2601.HEIC), bukan FullSizeRender.heic
                let uploadName: String
                if !baseName.isEmpty {
                    let finalExt = (!preferredExt.isEmpty && preferredExt.lowercased() == ext) ? preferredExt : ext
                    uploadName = "\(baseName).\(finalExt)"
                } else {
                    uploadName = rawName.isEmpty ? "IMG_\(UUID().uuidString.prefix(6)).\(ext)" : rawName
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
    static let shared = DriveUploadQueueManager()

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
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "RuangKuDriveQueue") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundGuard()
            }
        }
    }

    private func endBackgroundGuard() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func requestNotificationPermissionIfNeeded() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    private func postCompletionNotification(completed: Int, failed: Int, totalBytes: Int64, folderName: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "Upload Google Drive Selesai"
        if failed > 0 {
            content.body = "\(completed) file (\(SizeFormat.string(totalBytes))) terkirim ke \"\(folderName)\", \(failed) gagal."
        } else {
            content.body = "\(completed) file (\(SizeFormat.string(totalBytes))) berhasil dikirim ke \"\(folderName)\"."
        }
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let req = UNNotificationRequest(identifier: "ruangku_drive_done_\(UUID().uuidString)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(req)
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

        requestNotificationPermissionIfNeeded()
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

        runLoop(folder: folder, driveService: driveService, onLocalDeleted: onLocalDeleted)
    }

    func togglePause() {
        isPaused.toggle()
        if isPaused {
            UIApplication.shared.isIdleTimerDisabled = false
        } else if isUploading {
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }

    func cancelAll() {
        currentCancelToken?.cancel()
        GoogleDriveUploader.cancelActiveBackgroundTask()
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
            var pendingDeleteIDs: [String] = []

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

                beginBackgroundGuard()
                do {
                    let freeLocal = currentDeviceFreeBytes()
                    let bufferBytes = Int64(driveService.settings.safetyBufferGB * 1_000_000_000.0)
                    if freeLocal > 0 && freeLocal < target.expectedSizeBytes + bufferBytes {
                        throw GoogleDriveError.custom("Sisa ruang iPhone tidak cukup untuk salin sementara.")
                    }

                    let token = try await driveService.validAccessToken()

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

                    let note: String? = target.isLivePhoto ? "Live Photo (foto + video)" : nil
                    if driveService.settings.deleteAfterUpload && !target.isCompressedCopy {
                        pendingDeleteIDs.append(target.localAssetID)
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
                            message: note,
                            localDeleted: false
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
                    endBackgroundGuard()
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
                endBackgroundGuard()

                currentCancelToken = nil
                currentIndex += 1
            }

            if !pendingDeleteIDs.isEmpty && UIApplication.shared.applicationState == .active {
                let deletedIDs = await deleteLocalAssetsBatch(localIDs: pendingDeleteIDs)
                if !deletedIDs.isEmpty {
                    driveService.markLocalDeleted(forAssetIDs: Set(deletedIDs))
                    onLocalDeleted(deletedIDs)
                }
            }
            _ = try? await driveService.fetchAccountAndQuota()

            postCompletionNotification(
                completed: completedCount,
                failed: failedCount,
                totalBytes: uploadedTotalBytes,
                folderName: folder.name
            )

            isUploading = false
            isPaused = false
            currentFileProgress = 0
            currentFilename = ""
            UIApplication.shared.isIdleTimerDisabled = false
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

    private func deleteLocalAssetsBatch(localIDs: [String]) async -> [String] {
        let uniqueIDs = Array(Set(localIDs))
        guard !uniqueIDs.isEmpty else { return [] }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: uniqueIDs, options: nil)
        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        guard !assets.isEmpty else { return [] }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            return assets.map { $0.localIdentifier }
        } catch {
            return []
        }
    }
}
