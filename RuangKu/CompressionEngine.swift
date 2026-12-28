import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import VideoToolbox

final class CompressionCancelToken: @unchecked Sendable {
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

private final class EngineResumeGuard: @unchecked Sendable {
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

struct CompressionResult: Sendable {
    let status: CompressionRecordStatus
    let newAssetID: String?
    let compressedBytes: Int64?
    let reason: String?
}

enum CompressionEngine {
    static func compress(
        item: MediaItem,
        settings: CompressionSettings,
        deviceFreeBytes: Int64,
        cancelToken: CompressionCancelToken,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async -> CompressionResult {
        if cancelToken.isCancelled {
            return CompressionResult(status: .skipped, newAssetID: nil, compressedBytes: nil, reason: "Dibatalkan")
        }

        if item.isLivePhoto {
            return CompressionResult(
                status: .skipped,
                newAssetID: nil,
                compressedBytes: nil,
                reason: "Live Photo dilewati (hadir di V2)"
            )
        }

        if item.isVideo && settings.isAllVideoKeepOriginal {
            return CompressionResult(
                status: .skipped,
                newAssetID: nil,
                compressedBytes: nil,
                reason: "Semua opsi Keep original (tidak ada yang diubah)"
            )
        }
        if !item.isVideo && settings.isAllPhotoKeepOriginal {
            return CompressionResult(
                status: .skipped,
                newAssetID: nil,
                compressedBytes: nil,
                reason: "Semua opsi Keep original (tidak ada yang diubah)"
            )
        }

        let bufferBytes = Int64(settings.safetyBufferGB * 1_000_000_000.0)
        let requiredBytes = item.fileSize + bufferBytes
        if deviceFreeBytes > 0 && deviceFreeBytes < requiredBytes {
            return CompressionResult(
                status: .skipped,
                newAssetID: nil,
                compressedBytes: nil,
                reason: "Sisa ruang kurang (butuh \(SizeFormat.string(requiredBytes)))"
            )
        }

        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil)
        guard let originalAsset = fetched.firstObject else {
            return CompressionResult(status: .failed, newAssetID: nil, compressedBytes: nil, reason: "Asset tidak ditemukan")
        }

        let tempURL: URL
        do {
            if item.isVideo {
                tempURL = try await compressVideo(
                    item: item,
                    asset: originalAsset,
                    settings: settings,
                    cancelToken: cancelToken,
                    onProgress: onProgress
                )
            } else {
                tempURL = try await compressPhoto(
                    item: item,
                    asset: originalAsset,
                    settings: settings,
                    onProgress: onProgress
                )
            }
        } catch {
            if cancelToken.isCancelled {
                return CompressionResult(status: .skipped, newAssetID: nil, compressedBytes: nil, reason: "Dibatalkan")
            }
            return CompressionResult(status: .failed, newAssetID: nil, compressedBytes: nil, reason: error.localizedDescription)
        }

        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        if cancelToken.isCancelled {
            return CompressionResult(status: .skipped, newAssetID: nil, compressedBytes: nil, reason: "Dibatalkan")
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path),
              let compressedSize = (attrs[.size] as? NSNumber)?.int64Value,
              compressedSize > 0 else {
            return CompressionResult(status: .failed, newAssetID: nil, compressedBytes: nil, reason: "File hasil kosong")
        }

        let saved = item.fileSize - compressedSize
        let savedPercent = item.fileSize > 0 ? (Double(saved) / Double(item.fileSize) * 100.0) : 0
        if saved <= 0 || savedPercent < Double(settings.minSavingsPercent) {
            let pctText = max(0, Int(savedPercent.rounded()))
            return CompressionResult(
                status: .skipped,
                newAssetID: nil,
                compressedBytes: compressedSize,
                reason: "Sudah optimal (hemat \(pctText)% < \(settings.minSavingsPercent)%)"
            )
        }

        guard let newID = await saveToPhotos(
            fileURL: tempURL,
            isVideo: item.isVideo,
            originalAsset: originalAsset,
            albumIDs: item.albumIDs
        ) else {
            return CompressionResult(status: .failed, newAssetID: nil, compressedBytes: compressedSize, reason: "Gagal menyimpan ke Apple Photos")
        }

        if settings.autoDeleteOriginal {
            let deleted = await deleteOriginal(originalAsset)
            if deleted {
                return CompressionResult(status: .completed, newAssetID: newID, compressedBytes: compressedSize, reason: nil)
            } else {
                return CompressionResult(
                    status: .pendingReview,
                    newAssetID: newID,
                    compressedBytes: compressedSize,
                    reason: "File asli batal dihapus (aman)"
                )
            }
        } else {
            return CompressionResult(
                status: .pendingReview,
                newAssetID: newID,
                compressedBytes: compressedSize,
                reason: "Menunggu cek mata"
            )
        }
    }

    private static func compressPhoto(
        item: MediaItem,
        asset: PHAsset,
        settings: CompressionSettings,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        onProgress(0.15)
        let imageData: Data = try await withCheckedThrowingContinuation { continuation in
            let guardOnce = EngineResumeGuard()
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.version = .current
            options.deliveryMode = .highQualityFormat

            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                guard guardOnce.tryClaim() else { return }
                if let data = data {
                    continuation.resume(returning: data)
                } else {
                    let msg = (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "Foto tidak bisa dibaca secara lokal"
                    continuation.resume(throwing: NSError(domain: "RuangKu", code: -1, userInfo: [NSLocalizedDescriptionKey: msg]))
                }
            }
        }

        onProgress(0.45)
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            throw NSError(domain: "RuangKu", code: -2, userInfo: [NSLocalizedDescriptionKey: "Format foto tidak didukung"])
        }

        let resolvedCodec = settings.resolvedPhotoCodec(for: item)
        let targetType: UTType = resolvedCodec == .heic ? .heic : .jpeg
        let ext = resolvedCodec == .heic ? "heic" : "jpg"
        let quality = resolvedCodec == .heic
            ? settings.effectivePhotoQuality.photoQuality
            : settings.effectivePhotoQuality.jpegQuality

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruangku_\(UUID().uuidString).\(ext)")

        guard let destination = CGImageDestinationCreateWithURL(outURL as CFURL, targetType.identifier as CFString, 1, nil) else {
            throw NSError(domain: "RuangKu", code: -3, userInfo: [NSLocalizedDescriptionKey: "Gagal membuat file tujuan"])
        }

        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, destOptions as CFDictionary)

        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: outURL)
            throw NSError(domain: "RuangKu", code: -4, userInfo: [NSLocalizedDescriptionKey: "Gagal mengompres foto"])
        }

        onProgress(1.0)
        return outURL
    }

    private static func compressVideo(
        item: MediaItem,
        asset: PHAsset,
        settings: CompressionSettings,
        cancelToken: CompressionCancelToken,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let avAsset: AVAsset = try await withCheckedThrowingContinuation { continuation in
            let guardOnce = EngineResumeGuard()
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.version = .current

            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { result, _, info in
                guard guardOnce.tryClaim() else { return }
                if let result = result {
                    continuation.resume(returning: result)
                } else {
                    let msg = (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "Video tidak bisa dibaca secara lokal"
                    continuation.resume(throwing: NSError(domain: "RuangKu", code: -10, userInfo: [NSLocalizedDescriptionKey: msg]))
                }
            }
        }

        let videoTracks = try await avAsset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw NSError(domain: "RuangKu", code: -11, userInfo: [NSLocalizedDescriptionKey: "Track video tidak ditemukan"])
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let sourceFPS = max(1, try await videoTrack.load(.nominalFrameRate))
        let sourceBitrate = Double(try await videoTrack.load(.estimatedDataRate))
        let durationTime = try await avAsset.load(.duration)
        let totalSeconds = max(0.1, CMTimeGetSeconds(durationTime))
        let formatDescs = try await videoTrack.load(.formatDescriptions)

        let resolvedCodec = settings.resolvedVideoCodec(for: item)
        let codecType: AVVideoCodecType = resolvedCodec == .hevc ? .hevc : .h264

        var hdrColorProperties: [String: String]?
        if let firstDesc = formatDescs.first,
           let ext = CMFormatDescriptionGetExtensions(firstDesc) as? [String: Any] {
            let prim = ext[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
            let tf = ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String
            let matrix = ext[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String
            if prim == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String),
               matrix == (kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String),
               (tf == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) ||
                tf == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)) {
                hdrColorProperties = [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                    AVVideoTransferFunctionKey: tf == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
                        ? AVVideoTransferFunction_ITU_R_2100_HLG
                        : AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
                ]
            }
        }

        let origW = abs(naturalSize.width)
        let origH = abs(naturalSize.height)
        let longEdge = max(origW, origH)
        var targetW = origW
        var targetH = origH
        if let maxEdge = settings.effectiveVideoResolution.maxLongEdge, longEdge > maxEdge {
            let scale = maxEdge / longEdge
            targetW = origW * scale
            targetH = origH * scale
        }
        let evenW = max(16, (Int(targetW.rounded()) / 2) * 2)
        let evenH = max(16, (Int(targetH.rounded()) / 2) * 2)

        let targetFPSInt: Int? = {
            guard let desired = settings.effectiveVideoFrameRate.numericValue else { return nil }
            return Float(desired) < sourceFPS - 1 ? desired : nil
        }()
        let effectiveFPS = Double(targetFPSInt ?? Int(sourceFPS.rounded()))

        var bpp = settings.effectiveVideoQuality.hevcBitsPerPixel
        if effectiveFPS <= 32 { bpp *= 1.15 }
        if resolvedCodec == .h264 { bpp *= 1.55 }
        var targetBitrate = Double(evenW * evenH) * effectiveFPS * bpp
        if sourceBitrate > 0 {
            targetBitrate = min(targetBitrate, sourceBitrate * 0.85)
        }
        let finalBitrate = Int(min(max(targetBitrate, 500_000), 45_000_000))

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruangku_\(UUID().uuidString).mov")

        let reader = try AVAssetReader(asset: avAsset)
        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)

        let videoReaderSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: hdrColorProperties != nil && codecType == .hevc
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        let videoReaderOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReaderSettings)
        videoReaderOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoReaderOutput) else {
            throw NSError(domain: "RuangKu", code: -12, userInfo: [NSLocalizedDescriptionKey: "Reader video gagal disiapkan"])
        }
        reader.add(videoReaderOutput)

        var compressionProps: [String: Any] = [
            AVVideoAverageBitRateKey: finalBitrate,
            AVVideoExpectedSourceFrameRateKey: effectiveFPS,
            AVVideoMaxKeyFrameIntervalKey: max(24, Int(effectiveFPS * 2.0))
        ]
        if codecType == .hevc && hdrColorProperties != nil {
            compressionProps[kVTCompressionPropertyKey_ProfileLevel as String] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
        }
        var videoWriterSettings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: evenW,
            AVVideoHeightKey: evenH,
            AVVideoCompressionPropertiesKey: compressionProps
        ]
        if codecType == .hevc, let hdr = hdrColorProperties {
            videoWriterSettings[AVVideoColorPropertiesKey] = hdr
        }

        let videoWriterInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriterSettings)
        videoWriterInput.transform = preferredTransform
        videoWriterInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoWriterInput) else {
            throw NSError(domain: "RuangKu", code: -13, userInfo: [NSLocalizedDescriptionKey: "Encoder video gagal disiapkan"])
        }
        writer.add(videoWriterInput)

        let audioTracks = try await avAsset.loadTracks(withMediaType: .audio)
        var audioReaderOutput: AVAssetReaderTrackOutput?
        var audioWriterInput: AVAssetWriterInput?

        if let audioTrack = audioTracks.first {
            let audioFormats = try await audioTrack.load(.formatDescriptions)
            var sampleRate: Double = 48_000
            var channels: UInt32 = 2
            if let desc = audioFormats.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                if asbd.mSampleRate >= 8000 { sampleRate = asbd.mSampleRate }
                if asbd.mChannelsPerFrame >= 1 { channels = min(asbd.mChannelsPerFrame, 2) }
            }

            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            aOut.alwaysCopiesSampleData = false

            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 128_000
            ]
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            aIn.expectsMediaDataInRealTime = false

            if reader.canAdd(aOut) && writer.canAdd(aIn) {
                reader.add(aOut)
                writer.add(aIn)
                audioReaderOutput = aOut
                audioWriterInput = aIn
            }
        }

        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "RuangKu", code: -14, userInfo: [NSLocalizedDescriptionKey: "Gagal memulai penulisan video"])
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? NSError(domain: "RuangKu", code: -15, userInfo: [NSLocalizedDescriptionKey: "Gagal membaca video sumber"])
        }
        writer.startSession(atSourceTime: .zero)

        let minFrameInterval: Double = targetFPSInt.map { (1.0 / Double($0)) - 0.004 } ?? 0

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumeGuard = EngineResumeGuard()
            let group = DispatchGroup()

            group.enter()
            let videoQueue = DispatchQueue(label: "com.ruangku.compress.video", qos: .userInitiated)
            var lastVideoPTS: Double = -10.0
            var lastReportedProgress: Double = 0
            var videoFinished = false

            videoWriterInput.requestMediaDataWhenReady(on: videoQueue) {
                while videoWriterInput.isReadyForMoreMediaData && !videoFinished {
                    if cancelToken.isCancelled || writer.status == .failed || reader.status == .failed {
                        videoFinished = true
                        videoWriterInput.markAsFinished()
                        group.leave()
                        return
                    }
                    autoreleasepool {
                        if let sample = videoReaderOutput.copyNextSampleBuffer() {
                            let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
                            if minFrameInterval > 0 && pts - lastVideoPTS < minFrameInterval {
                                return
                            }
                            lastVideoPTS = pts
                            if !videoWriterInput.append(sample) {
                                videoFinished = true
                                videoWriterInput.markAsFinished()
                                group.leave()
                                return
                            }

                            let progress = min(max(pts / totalSeconds, 0), 0.99)
                            if progress - lastReportedProgress >= 0.02 {
                                lastReportedProgress = progress
                                onProgress(progress)
                            }
                        } else {
                            videoFinished = true
                            videoWriterInput.markAsFinished()
                            group.leave()
                        }
                    }
                }
            }

            if let aOut = audioReaderOutput, let aIn = audioWriterInput {
                group.enter()
                let audioQueue = DispatchQueue(label: "com.ruangku.compress.audio", qos: .userInitiated)
                var audioFinished = false

                aIn.requestMediaDataWhenReady(on: audioQueue) {
                    while aIn.isReadyForMoreMediaData && !audioFinished {
                        if cancelToken.isCancelled || writer.status == .failed || reader.status == .failed {
                            audioFinished = true
                            aIn.markAsFinished()
                            group.leave()
                            return
                        }
                        autoreleasepool {
                            if let sample = aOut.copyNextSampleBuffer() {
                                if !aIn.append(sample) {
                                    audioFinished = true
                                    aIn.markAsFinished()
                                    group.leave()
                                    return
                                }
                            } else {
                                audioFinished = true
                                aIn.markAsFinished()
                                group.leave()
                            }
                        }
                    }
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                if cancelToken.isCancelled {
                    reader.cancelReading()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outURL)
                    if resumeGuard.tryClaim() {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }

                if reader.status == .failed {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outURL)
                    if resumeGuard.tryClaim() {
                        continuation.resume(throwing: reader.error ?? NSError(domain: "RuangKu", code: -16, userInfo: [NSLocalizedDescriptionKey: "Gagal membaca video"]))
                    }
                    return
                }

                if writer.status == .failed {
                    reader.cancelReading()
                    try? FileManager.default.removeItem(at: outURL)
                    if resumeGuard.tryClaim() {
                        continuation.resume(throwing: writer.error ?? NSError(domain: "RuangKu", code: -18, userInfo: [NSLocalizedDescriptionKey: "Encoder video gagal di tengah proses"]))
                    }
                    return
                }

                guard writer.status == .writing else {
                    reader.cancelReading()
                    try? FileManager.default.removeItem(at: outURL)
                    if resumeGuard.tryClaim() {
                        continuation.resume(throwing: NSError(domain: "RuangKu", code: -19, userInfo: [NSLocalizedDescriptionKey: "Status writer tidak valid"]))
                    }
                    return
                }

                writer.finishWriting {
                    guard resumeGuard.tryClaim() else { return }
                    if writer.status == .completed {
                        onProgress(1.0)
                        continuation.resume()
                    } else {
                        try? FileManager.default.removeItem(at: outURL)
                        continuation.resume(throwing: writer.error ?? NSError(domain: "RuangKu", code: -17, userInfo: [NSLocalizedDescriptionKey: "Gagal menyelesaikan kompresi"]))
                    }
                }
            }
        }

        return outURL
    }

    private static func saveToPhotos(
        fileURL: URL,
        isVideo: Bool,
        originalAsset: PHAsset,
        albumIDs: [String]
    ) async -> String? {
        var createdID: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request: PHAssetChangeRequest?
                if isVideo {
                    request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
                } else {
                    request = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
                }
                guard let req = request else { return }
                req.creationDate = originalAsset.creationDate
                req.location = originalAsset.location
                req.isFavorite = originalAsset.isFavorite

                if let placeholder = req.placeholderForCreatedAsset {
                    createdID = placeholder.localIdentifier
                    if !albumIDs.isEmpty {
                        let albums = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albumIDs, options: nil)
                        albums.enumerateObjects { collection, _, _ in
                            if collection.canPerform(.addContent) {
                                let albumChange = PHAssetCollectionChangeRequest(for: collection)
                                albumChange?.addAssets([placeholder] as NSArray)
                            }
                        }
                    }
                }
            }
            return createdID
        } catch {
            return nil
        }
    }

    private static func deleteOriginal(_ asset: PHAsset) async -> Bool {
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
