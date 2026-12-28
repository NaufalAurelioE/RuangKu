import Foundation

enum GoogleDriveConfig {
    static let clientID = "569116987138-er61i80ojdcv7522u8mg6k9cuo2u9rb1.apps.googleusercontent.com"
    static let urlScheme = "com.googleusercontent.apps.569116987138-er61i80ojdcv7522u8mg6k9cuo2u9rb1"
    static let redirectURI = "\(urlScheme):/oauth2redirect"
    static let scopes = "https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/userinfo.email"
    static let rootFolderName = "RuangKu"
}

struct DriveTokens: Codable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date

    var isExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

struct DriveStorageInfo: Codable, Equatable, Sendable {
    let email: String
    let displayName: String?
    let limitBytes: Int64?
    let usageBytes: Int64
    let usageInDriveBytes: Int64

    var freeBytes: Int64? {
        guard let limit = limitBytes, limit > 0 else { return nil }
        return max(0, limit - usageBytes)
    }
}

struct DriveFolder: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let parentID: String?
}

enum DriveUploadStatus: String, Codable, Sendable {
    case uploaded
    case failed
    case cancelled
}

struct DriveUploadRecord: Identifiable, Codable, Sendable {
    let id: UUID
    let date: Date
    let localAssetID: String
    let filename: String
    let folderID: String
    let folderName: String
    let driveFileID: String?
    let webViewLink: String?
    let sizeBytes: Int64
    let isCompressedCopy: Bool
    let isVideo: Bool
    let isLivePhoto: Bool
    var status: DriveUploadStatus
    var message: String?
}

struct DriveUploadSettings: Codable, Equatable, Sendable {
    var deleteAfterUpload: Bool = false
    var safetyBufferGB: Double = 1.0
    var rootFolderID: String? = nil
    var lastFolderID: String? = nil
    var lastFolderName: String = GoogleDriveConfig.rootFolderName

    enum CodingKeys: String, CodingKey {
        case deleteAfterUpload
        case safetyBufferGB
        case rootFolderID
        case lastFolderID
        case lastFolderName
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deleteAfterUpload = try c.decodeIfPresent(Bool.self, forKey: .deleteAfterUpload) ?? false
        safetyBufferGB = try c.decodeIfPresent(Double.self, forKey: .safetyBufferGB) ?? 1.0
        rootFolderID = try c.decodeIfPresent(String.self, forKey: .rootFolderID)
        lastFolderID = try c.decodeIfPresent(String.self, forKey: .lastFolderID)
        lastFolderName = try c.decodeIfPresent(String.self, forKey: .lastFolderName) ?? GoogleDriveConfig.rootFolderName
    }
}

enum GoogleDriveError: LocalizedError {
    case notSignedIn
    case authCancelled
    case invalidState
    case invalidResponse(String)
    case apiError(Int, String)
    case tokenExpired
    case custom(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Belum login ke Google Drive."
        case .authCancelled:
            return "Login Google dibatalkan."
        case .invalidState:
            return "Verifikasi keamanan login gagal. Silakan coba lagi."
        case .invalidResponse(let detail):
            return "Respons server tidak valid: \(detail)"
        case .apiError(let code, let msg):
            return "Google Drive error (\(code)): \(msg)"
        case .tokenExpired:
            return "Sesi Google berakhir. Silakan login ulang di Settings."
        case .custom(let msg):
            return msg
        }
    }
}
