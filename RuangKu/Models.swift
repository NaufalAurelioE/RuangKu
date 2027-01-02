import SwiftUI

enum Theme {
    static let background = Color(red: 0.04, green: 0.07, blue: 0.14)
    static let card = Color(red: 0.08, green: 0.12, blue: 0.23)
    static let cardElevated = Color(red: 0.11, green: 0.16, blue: 0.29)
    static let border = Color.white.opacity(0.08)
    static let accent = Color(red: 0.20, green: 0.50, blue: 0.98)
    static let savings = Color(red: 0.20, green: 0.83, blue: 0.60)
    static let videoColor = Color(red: 0.24, green: 0.55, blue: 1.0)
    static let photoColor = Color(red: 0.38, green: 0.78, blue: 0.98)
    static let liveColor = Color(red: 0.70, green: 0.50, blue: 0.98)
    static let screenshotColor = Color(red: 0.98, green: 0.70, blue: 0.28)
    static let danger = Color(red: 0.96, green: 0.33, blue: 0.36)
}

enum AppTab: String, CaseIterable, Identifiable {
    case report
    case swipe
    case scroll
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .report: return "Report"
        case .swipe: return "Swipe"
        case .scroll: return "Scroll"
        case .history: return "History"
        }
    }

    var icon: String {
        switch self {
        case .report: return "chart.pie.fill"
        case .swipe: return "rectangle.stack.fill"
        case .scroll: return "list.bullet.rectangle.portrait.fill"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

enum HistoryFilter: String, CaseIterable, Identifiable {
    case all
    case pendingReview
    case completed
    case skipped

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Semua"
        case .pendingReview: return "Cek Mata"
        case .completed: return "Selesai"
        case .skipped: return "Dilewati"
        }
    }
}

enum MediaCategory: String, CaseIterable, Identifiable, Codable {
    case all
    case video
    case photo
    case livePhoto
    case screenshot
    case screenRecording
    case favorite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .video: return "All Videos"
        case .photo: return "All Photos"
        case .livePhoto: return "Live Photos"
        case .screenshot: return "Screenshots"
        case .screenRecording: return "Screen rec."
        case .favorite: return "Favorites"
        }
    }
}

enum CodecFilter: String, CaseIterable, Identifiable {
    case any
    case hevc
    case h264
    case heic
    case jpeg
    case png
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "Any"
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        case .heic: return "HEIC"
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .other: return "Lainnya"
        }
    }
}

enum MinSizeFilter: Int64, CaseIterable, Identifiable {
    case any = 0
    case mb50 = 50_000_000
    case mb100 = 100_000_000
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000

    var id: Int64 { rawValue }

    var title: String {
        switch self {
        case .any: return "Any"
        case .mb50: return "50 MB"
        case .mb100: return "100 MB"
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        }
    }
}

enum VideoLengthFilter: Double, CaseIterable, Identifiable {
    case any = 0
    case over30s = 30
    case over1m = 60
    case over2m = 120
    case over5m = 300

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .any: return "Any"
        case .over30s: return "Over 30s"
        case .over1m: return "Over 1 min"
        case .over2m: return "Over 2 min"
        case .over5m: return "Over 5 min"
        }
    }
}

enum VideoResolutionFilter: String, CaseIterable, Identifiable {
    case any
    case res4K
    case res1080p
    case res720pOrLower

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "Any"
        case .res4K: return "4K"
        case .res1080p: return "1080p"
        case .res720pOrLower: return "720p or lower"
        }
    }
}

enum ImageResolutionFilter: String, CaseIterable, Identifiable {
    case any
    case under4MP
    case mp4to12
    case mp12to24
    case mp24Plus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "Any"
        case .under4MP: return "Under 4 MP"
        case .mp4to12: return "4–12 MP"
        case .mp12to24: return "12–24 MP"
        case .mp24Plus: return "24 MP+"
        }
    }
}

enum DriveStatusFilter: String, CaseIterable, Identifiable {
    case any
    case notInDrive
    case inDrive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "Semua"
        case .notInDrive: return "Belum di Drive"
        case .inDrive: return "Sudah di Drive"
        }
    }
}

enum ScrollDisplayMode: String, CaseIterable, Identifiable {
    case list
    case grid2
    case grid3

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .grid2: return "square.grid.2x2"
        case .grid3: return "square.grid.3x3"
        }
    }

    var title: String {
        switch self {
        case .list: return "List"
        case .grid2: return "Grid 2"
        case .grid3: return "Grid 3"
        }
    }
}

struct MediaFilterState: Equatable {
    var category: MediaCategory = .all
    var codec: CodecFilter = .any
    var minSize: MinSizeFilter = .any
    var videoLength: VideoLengthFilter = .any
    var videoResolution: VideoResolutionFilter = .any
    var imageResolution: ImageResolutionFilter = .any
    var albumID: String? = nil
    var driveStatus: DriveStatusFilter = .any

    var activeFilterCount: Int {
        var count = 0
        if category != .all { count += 1 }
        if codec != .any { count += 1 }
        if minSize != .any { count += 1 }
        if videoLength != .any { count += 1 }
        if videoResolution != .any { count += 1 }
        if imageResolution != .any { count += 1 }
        if albumID != nil { count += 1 }
        if driveStatus != .any { count += 1 }
        return count
    }

    mutating func reset() {
        self = MediaFilterState()
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case largest
    case smallest
    case newest
    case oldest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .largest: return "Terbesar"
        case .smallest: return "Terkecil"
        case .newest: return "Terbaru"
        case .oldest: return "Terlama"
        }
    }
}

// MARK: - Compression Settings & Presets

enum CompressionPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case max720p
    case balanced1080p
    case keep4K
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .max720p: return "Max"
        case .balanced1080p: return "Balanced"
        case .keep4K: return "Keep 4K"
        case .custom: return "Custom"
        }
    }

    var subtitle: String? {
        switch self {
        case .max720p: return "720p"
        case .balanced1080p: return "1080p"
        case .keep4K: return nil
        case .custom: return nil
        }
    }
}

enum TargetVideoResolution: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepOriginal
    case res4K
    case res1080p
    case res720p

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepOriginal: return "Keep original"
        case .res4K: return "4K (2160p)"
        case .res1080p: return "1080p"
        case .res720p: return "720p"
        }
    }

    var maxLongEdge: CGFloat? {
        switch self {
        case .keepOriginal: return nil
        case .res4K: return 3840
        case .res1080p: return 1920
        case .res720p: return 1280
        }
    }
}

enum TargetFrameRate: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepOriginal
    case fps60
    case fps30
    case fps24

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepOriginal: return "Keep original"
        case .fps60: return "60 fps"
        case .fps30: return "30 fps"
        case .fps24: return "24 fps"
        }
    }

    var numericValue: Int? {
        switch self {
        case .keepOriginal: return nil
        case .fps60: return 60
        case .fps30: return 30
        case .fps24: return 24
        }
    }
}

enum TargetVideoCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepOriginal
    case hevc
    case h264

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepOriginal: return "Keep original"
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        }
    }
}

enum TargetPhotoCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepOriginal
    case heic
    case jpeg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepOriginal: return "Keep original"
        case .heic: return "HEIC"
        case .jpeg: return "JPEG"
        }
    }
}

enum TargetQuality: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepOriginal
    case high
    case medium
    case low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepOriginal: return "Keep original"
        case .high: return "High"
        case .medium: return "Balanced"
        case .low: return "Small"
        }
    }

    var hevcBitsPerPixel: Double {
        switch self {
        case .keepOriginal: return 0.056
        case .high: return 0.044
        case .medium: return 0.026
        case .low: return 0.015
        }
    }

    var photoQuality: CGFloat {
        switch self {
        case .keepOriginal: return 0.92
        case .high: return 0.86
        case .medium: return 0.72
        case .low: return 0.56
        }
    }

    var jpegQuality: CGFloat {
        switch self {
        case .keepOriginal: return 0.94
        case .high: return 0.90
        case .medium: return 0.78
        case .low: return 0.62
        }
    }
}

struct CompressionSettings: Codable, Equatable, Sendable {
    var preset: CompressionPreset = .custom
    var videoResolution: TargetVideoResolution = .keepOriginal
    var videoFrameRate: TargetFrameRate = .keepOriginal
    var videoCodec: TargetVideoCodec = .hevc
    var videoQuality: TargetQuality = .high
    var photoCodec: TargetPhotoCodec = .heic
    var photoQuality: TargetQuality = .high
    var autoDeleteOriginal: Bool = false
    var minSavingsPercent: Int = 10
    var safetyBufferGB: Double = 1.0
    var hideCompressedInLists: Bool = true

    enum CodingKeys: String, CodingKey {
        case preset
        case videoResolution
        case videoFrameRate
        case videoCodec
        case videoQuality
        case photoCodec
        case photoQuality
        case autoDeleteOriginal
        case minSavingsPercent
        case safetyBufferGB
        case hideCompressedInLists
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decodeIfPresent(CompressionPreset.self, forKey: .preset) ?? .custom
        videoResolution = try c.decodeIfPresent(TargetVideoResolution.self, forKey: .videoResolution) ?? .keepOriginal
        videoFrameRate = try c.decodeIfPresent(TargetFrameRate.self, forKey: .videoFrameRate) ?? .keepOriginal
        videoCodec = try c.decodeIfPresent(TargetVideoCodec.self, forKey: .videoCodec) ?? .hevc
        videoQuality = try c.decodeIfPresent(TargetQuality.self, forKey: .videoQuality) ?? .high
        photoCodec = try c.decodeIfPresent(TargetPhotoCodec.self, forKey: .photoCodec) ?? .heic
        photoQuality = try c.decodeIfPresent(TargetQuality.self, forKey: .photoQuality) ?? .high
        autoDeleteOriginal = try c.decodeIfPresent(Bool.self, forKey: .autoDeleteOriginal) ?? false
        minSavingsPercent = try c.decodeIfPresent(Int.self, forKey: .minSavingsPercent) ?? 10
        safetyBufferGB = try c.decodeIfPresent(Double.self, forKey: .safetyBufferGB) ?? 1.0
        hideCompressedInLists = try c.decodeIfPresent(Bool.self, forKey: .hideCompressedInLists) ?? true
    }

    var effectiveVideoResolution: TargetVideoResolution {
        switch preset {
        case .max720p: return .res720p
        case .balanced1080p: return .res1080p
        case .keep4K: return .keepOriginal
        case .custom: return videoResolution
        }
    }

    var effectiveVideoFrameRate: TargetFrameRate {
        switch preset {
        case .max720p: return .fps30
        case .balanced1080p: return .keepOriginal
        case .keep4K: return .keepOriginal
        case .custom: return videoFrameRate
        }
    }

    var effectiveVideoCodec: TargetVideoCodec {
        switch preset {
        case .custom: return videoCodec
        default: return .hevc
        }
    }

    var effectiveVideoQuality: TargetQuality {
        switch preset {
        case .max720p: return .low
        case .balanced1080p: return .medium
        case .keep4K: return .high
        case .custom: return videoQuality
        }
    }

    var effectivePhotoCodec: TargetPhotoCodec {
        switch preset {
        case .custom: return photoCodec
        default: return .heic
        }
    }

    var effectivePhotoQuality: TargetQuality {
        switch preset {
        case .max720p: return .low
        case .balanced1080p: return .medium
        case .keep4K: return .high
        case .custom: return photoQuality
        }
    }

    var isAllVideoKeepOriginal: Bool {
        effectiveVideoResolution == .keepOriginal &&
        effectiveVideoFrameRate == .keepOriginal &&
        effectiveVideoCodec == .keepOriginal &&
        effectiveVideoQuality == .keepOriginal
    }

    var isAllPhotoKeepOriginal: Bool {
        effectivePhotoCodec == .keepOriginal &&
        effectivePhotoQuality == .keepOriginal
    }

    func resolvedVideoCodec(for item: MediaItem) -> TargetVideoCodec {
        let desired = effectiveVideoCodec
        if desired == .keepOriginal {
            return (item.codec?.uppercased() == "H.264") ? .h264 : .hevc
        }
        return desired
    }

    func resolvedPhotoCodec(for item: MediaItem) -> TargetPhotoCodec {
        let desired = effectivePhotoCodec
        if desired == .keepOriginal {
            return (item.codec?.uppercased() == "JPEG") ? .jpeg : .heic
        }
        return desired
    }
}

enum CompressionRecordStatus: String, Codable, Sendable {
    case completed
    case pendingReview
    case skipped
    case failed
}

struct CompressionRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let date: Date
    let originalID: String
    let newID: String?
    let filename: String
    let isVideo: Bool
    let originalBytes: Int64
    let compressedBytes: Int64?
    var status: CompressionRecordStatus
    var reason: String?

    var savedBytes: Int64 {
        guard let compressed = compressedBytes, status == .completed || status == .pendingReview else { return 0 }
        return max(0, originalBytes - compressed)
    }

    var savedPercent: Int {
        guard originalBytes > 0, savedBytes > 0 else { return 0 }
        return Int((Double(savedBytes) / Double(originalBytes) * 100.0).rounded())
    }
}

enum SizeFormat {
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .decimal
        f.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        return f
    }()

    static func string(_ bytes: Int64) -> String {
        formatter.string(fromByteCount: max(0, bytes))
    }
}

enum DateFormatHelper {
    private static let shortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    private static let longFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy · HH:mm"
        return f
    }()

    static func string(_ date: Date) -> String {
        shortFormatter.string(from: date)
    }

    static func longString(_ date: Date) -> String {
        longFormatter.string(from: date)
    }
}

struct AlbumInfo: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let count: Int
}

struct MediaItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let filename: String
    let isVideo: Bool
    let isLivePhoto: Bool
    let isScreenshot: Bool
    let isScreenRecording: Bool
    let isFavorite: Bool
    let fileSize: Int64
    let width: Int
    let height: Int
    let duration: Double
    let creationDate: Date?
    var codec: String?
    var fps: Int?
    var albumIDs: [String]

    var megapixels: Double {
        Double(width * height) / 1_000_000.0
    }

    var resolutionLabel: String {
        let maxDim = max(width, height)
        let minDim = min(width, height)
        guard minDim > 0 else { return "-" }
        if isVideo {
            if maxDim >= 3800 || minDim >= 2100 { return "4K" }
            if maxDim >= 1900 || minDim >= 1000 { return "1080p" }
            if maxDim >= 1200 || minDim >= 700 { return "720p" }
            return "\(minDim)p"
        } else {
            if megapixels >= 1.0 {
                return String(format: "%.0f MP", megapixels)
            }
            return "\(width)×\(height)"
        }
    }

    var formattedFPS: String? {
        guard isVideo, let fps = fps, fps > 0 else { return nil }
        return "\(fps) fps"
    }

    var formattedDuration: String? {
        guard isVideo, duration > 0 else { return nil }
        let total = Int(duration.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    var formattedDate: String {
        guard let date = creationDate else { return "-" }
        return DateFormatHelper.string(date)
    }

    var formattedDateTime: String {
        guard let date = creationDate else { return "-" }
        return DateFormatHelper.longString(date)
    }

    func estimatedSavingsBytes(using settings: CompressionSettings) -> Int64? {
        if isLivePhoto { return nil }
        guard fileSize > 0 else { return nil }

        if isVideo {
            if settings.isAllVideoKeepOriginal { return 0 }
            guard duration > 0, width > 0, height > 0 else { return nil }
            let origLong = Double(max(width, height))
            let origShort = Double(min(width, height))
            var outLong = origLong
            var outShort = origShort
            if let maxEdge = settings.effectiveVideoResolution.maxLongEdge, origLong > maxEdge {
                let scale = maxEdge / origLong
                outLong = origLong * scale
                outShort = origShort * scale
            }
            let srcFPS = Double(fps ?? 30)
            let outFPS: Double
            if let targetFPS = settings.effectiveVideoFrameRate.numericValue {
                outFPS = min(srcFPS, Double(targetFPS))
            } else {
                outFPS = srcFPS
            }
            var bpp = settings.effectiveVideoQuality.hevcBitsPerPixel
            if outFPS <= 32 { bpp *= 1.15 }
            if settings.resolvedVideoCodec(for: self) == .h264 { bpp *= 1.55 }
            let estVideoBitrate = min(max(outLong * outShort * outFPS * bpp, 500_000), 45_000_000)
            let estTotalBytes = Int64(((estVideoBitrate + 128_000) / 8.0) * duration)
            let saved = fileSize - estTotalBytes
            guard saved > 0 else { return 0 }
            let pct = Double(saved) / Double(fileSize) * 100.0
            return pct >= Double(settings.minSavingsPercent) ? saved : 0
        } else {
            if settings.isAllPhotoKeepOriginal { return 0 }
            let c = (codec ?? "").uppercased()
            let quality = settings.effectivePhotoQuality
            let targetHEIC = settings.resolvedPhotoCodec(for: self) == .heic
            var factor: Double = 1.0
            if targetHEIC {
                if c == "JPEG" || c == "PNG" || c == "RAW" {
                    factor = quality == .keepOriginal ? 0.62 : (quality == .high ? 0.55 : (quality == .medium ? 0.40 : 0.28))
                } else if c == "HEIC" {
                    factor = quality == .keepOriginal ? 0.96 : (quality == .high ? 0.88 : (quality == .medium ? 0.68 : 0.48))
                } else {
                    factor = 0.65
                }
            } else {
                factor = quality == .keepOriginal ? 0.95 : (quality == .high ? 0.90 : (quality == .medium ? 0.68 : 0.50))
            }
            let estSize = Int64(Double(fileSize) * factor)
            let saved = fileSize - estSize
            guard saved > 0 else { return 0 }
            let pct = Double(saved) / Double(fileSize) * 100.0
            return pct >= Double(settings.minSavingsPercent) ? saved : 0
        }
    }

    func matchesCategory(_ category: MediaCategory) -> Bool {
        switch category {
        case .all: return true
        case .video: return isVideo
        case .photo: return !isVideo
        case .livePhoto: return isLivePhoto
        case .screenshot: return isScreenshot
        case .screenRecording: return isScreenRecording
        case .favorite: return isFavorite
        }
    }

    func matchesCodec(_ filter: CodecFilter) -> Bool {
        guard filter != .any else { return true }
        let c = (codec ?? "").uppercased()
        switch filter {
        case .any: return true
        case .hevc: return c == "HEVC"
        case .h264: return c == "H.264"
        case .heic: return c == "HEIC"
        case .jpeg: return c == "JPEG"
        case .png: return c == "PNG"
        case .other:
            return !c.isEmpty && !["HEVC", "H.264", "HEIC", "JPEG", "PNG"].contains(c)
        }
    }

    func matchesVideoResolution(_ filter: VideoResolutionFilter) -> Bool {
        guard filter != .any else { return true }
        guard isVideo else { return false }
        let maxDim = max(width, height)
        let minDim = min(width, height)
        switch filter {
        case .any: return true
        case .res4K: return maxDim >= 3800 || minDim >= 2100
        case .res1080p: return (maxDim >= 1900 || minDim >= 1000) && !(maxDim >= 3800 || minDim >= 2100)
        case .res720pOrLower: return minDim > 0 && !(maxDim >= 1900 || minDim >= 1000)
        }
    }

    func matchesImageResolution(_ filter: ImageResolutionFilter) -> Bool {
        guard filter != .any else { return true }
        guard !isVideo else { return false }
        let mp = megapixels
        switch filter {
        case .any: return true
        case .under4MP: return mp < 4.0
        case .mp4to12: return mp >= 4.0 && mp < 12.0
        case .mp12to24: return mp >= 12.0 && mp < 24.0
        case .mp24Plus: return mp >= 24.0
        }
    }

    func matches(_ filter: MediaFilterState) -> Bool {
        guard matchesCategory(filter.category) else { return false }
        guard matchesCodec(filter.codec) else { return false }
        if filter.minSize != .any && fileSize < filter.minSize.rawValue { return false }
        if filter.videoLength != .any && (!isVideo || duration < filter.videoLength.rawValue) { return false }
        if filter.videoResolution != .any && !matchesVideoResolution(filter.videoResolution) { return false }
        if filter.imageResolution != .any && !matchesImageResolution(filter.imageResolution) { return false }
        if let albumID = filter.albumID, !albumIDs.contains(albumID) { return false }
        return true
    }

    func matches(_ filter: MediaFilterState, uploadedIDs: Set<String>) -> Bool {
        guard matches(filter) else { return false }
        switch filter.driveStatus {
        case .any:
            return true
        case .inDrive:
            return uploadedIDs.contains(id)
        case .notInDrive:
            return !uploadedIDs.contains(id)
        }
    }
}

struct LibraryCachePayload: Codable, Sendable {
    let lastScanDate: Date
    let items: [MediaItem]
    let albums: [AlbumInfo]
}

struct LibrarySummary {
    var totalCount: Int = 0
    var totalBytes: Int64 = 0
    var videoCount: Int = 0
    var videoBytes: Int64 = 0
    var h264VideoCount: Int = 0
    var h264VideoBytes: Int64 = 0
    var regularPhotoCount: Int = 0
    var regularPhotoBytes: Int64 = 0
    var livePhotoCount: Int = 0
    var livePhotoBytes: Int64 = 0
    var screenshotCount: Int = 0
    var screenshotBytes: Int64 = 0
    var screenRecordingCount: Int = 0
    var screenRecordingBytes: Int64 = 0

    static func build(from items: [MediaItem]) -> LibrarySummary {
        var s = LibrarySummary()
        s.totalCount = items.count
        for item in items {
            s.totalBytes += item.fileSize
            if item.isVideo {
                s.videoCount += 1
                s.videoBytes += item.fileSize
                if item.codec == "H.264" {
                    s.h264VideoCount += 1
                    s.h264VideoBytes += item.fileSize
                }
                if item.isScreenRecording {
                    s.screenRecordingCount += 1
                    s.screenRecordingBytes += item.fileSize
                }
            } else if item.isScreenshot {
                s.screenshotCount += 1
                s.screenshotBytes += item.fileSize
            } else if item.isLivePhoto {
                s.livePhotoCount += 1
                s.livePhotoBytes += item.fileSize
            } else {
                s.regularPhotoCount += 1
                s.regularPhotoBytes += item.fileSize
            }
        }
        return s
    }
}
