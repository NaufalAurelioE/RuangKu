import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

private enum KeychainStore {
    private static let service = "com.ruangku.app.gdrive"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attrs as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private final class AuthAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        return MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            for scene in scenes {
                if let key = scene.windows.first(where: { $0.isKeyWindow }) {
                    return key
                }
                if let first = scene.windows.first {
                    return first
                }
            }
            return UIWindow()
        }
    }
}

@MainActor
final class GoogleDriveService: ObservableObject {
    static let shared = GoogleDriveService()
    @Published var isSignedIn: Bool = false
    @Published var isAuthenticating: Bool = false
    @Published var storageInfo: DriveStorageInfo?
    @Published var lastError: String?
    @Published var settings: DriveUploadSettings {
        didSet { saveSettings() }
    }
    @Published var uploadHistory: [DriveUploadRecord] = []
    
    var uploadedLocalAssetIDs: Set<String> {
        Set(uploadHistory.filter { $0.status == .uploaded }.map { $0.localAssetID })
    }

    private let tokenAccount = "oauth_tokens_v1"
    private let settingsKey = "ruangku_gdrive_settings_v1"
    private let historyURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent("ruangku_drive_history_v1.json")
    }()

    private var tokens: DriveTokens?
    private var authSession: ASWebAuthenticationSession?
    private let anchorProvider = AuthAnchorProvider()

    init() {
        if let raw = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(DriveUploadSettings.self, from: raw) {
            self.settings = decoded
        } else {
            self.settings = DriveUploadSettings()
        }
        loadTokens()
        loadHistory()
        if isSignedIn {
            Task {
                try? await fetchAccountAndQuota()
            }
        }
    }

    // MARK: - Persistence

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private func loadTokens() {
        guard let data = KeychainStore.load(account: tokenAccount),
              let decoded = try? JSONDecoder().decode(DriveTokens.self, from: data) else {
            tokens = nil
            isSignedIn = false
            return
        }
        tokens = decoded
        isSignedIn = true
    }

    private func saveTokens(_ newTokens: DriveTokens) {
        tokens = newTokens
        isSignedIn = true
        if let data = try? JSONEncoder().encode(newTokens) {
            KeychainStore.save(data, account: tokenAccount)
        }
    }

    func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? JSONDecoder().decode([DriveUploadRecord].self, from: data) else {
            return
        }
        uploadHistory = decoded
    }

    func saveHistory() {
        let snapshot = uploadHistory
        let url = historyURL
        Task.detached(priority: .utility) {
            if let encoded = try? JSONEncoder().encode(snapshot) {
                try? encoded.write(to: url, options: .atomic)
            }
        }
    }

    func appendRecord(_ record: DriveUploadRecord) {
        uploadHistory.insert(record, at: 0)
        saveHistory()
    }

    func alreadyUploaded(localAssetID: String, folderID: String) -> Bool {
        uploadHistory.contains {
            $0.localAssetID == localAssetID &&
            $0.folderID == folderID &&
            $0.status == .uploaded
        }
    }

    func clearUploadHistory() {
        uploadHistory.removeAll()
        saveHistory()
    }

    func removeUploadRecords(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        uploadHistory.removeAll { ids.contains($0.id) }
        saveHistory()
    }

    func syncUploadedRecordsWithDrive() async throws -> (checkedCount: Int, removedCount: Int, movedCount: Int) {
        guard isSignedIn else {
            throw GoogleDriveError.notSignedIn
        }
        let token = try await validAccessToken()

        // 1. Ambil daftar semua folder buatan RuangKu (id -> name)
        var folderNameByID: [String: String] = [:]
        var folderPageToken: String? = nil
        let folderQuery = "mimeType = 'application/vnd.google-apps.folder' and trashed = false"

        repeat {
            var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items: [URLQueryItem] = [
                URLQueryItem(name: "spaces", value: "drive"),
                URLQueryItem(name: "q", value: folderQuery),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,name)"),
                URLQueryItem(name: "pageSize", value: "1000")
            ]
            if let pt = folderPageToken, !pt.isEmpty {
                items.append(URLQueryItem(name: "pageToken", value: pt))
            }
            comps.queryItems = items

            let json = try await performJSONRequest(url: comps.url!, method: "GET", token: token)
            let folders = (json["files"] as? [[String: Any]]) ?? []
            for f in folders {
                if let fid = f["id"] as? String, let name = f["name"] as? String {
                    folderNameByID[fid] = name
                }
            }
            folderPageToken = json["nextPageToken"] as? String
        } while folderPageToken != nil && !(folderPageToken?.isEmpty ?? true)

        // 2. Ambil semua file aktif beserta parent folder-nya (id + parents)
        var liveFileIDs = Set<String>()
        var fileParentByID: [String: String] = [:]
        var pageToken: String? = nil
        let query = "mimeType != 'application/vnd.google-apps.folder' and trashed = false"

        repeat {
            var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
            var items: [URLQueryItem] = [
                URLQueryItem(name: "spaces", value: "drive"),
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "fields", value: "nextPageToken,files(id,parents)"),
                URLQueryItem(name: "pageSize", value: "1000")
            ]
            if let pt = pageToken, !pt.isEmpty {
                items.append(URLQueryItem(name: "pageToken", value: pt))
            }
            comps.queryItems = items

            let json = try await performJSONRequest(url: comps.url!, method: "GET", token: token)
            let files = (json["files"] as? [[String: Any]]) ?? []
            for file in files {
                if let fid = file["id"] as? String {
                    liveFileIDs.insert(fid)
                    if let parents = file["parents"] as? [String], let firstParent = parents.first {
                        fileParentByID[fid] = firstParent
                    }
                }
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil && !(pageToken?.isEmpty ?? true)

        _ = try? await fetchAccountAndQuota()

        // 3. Cek file terhapus + file pindah folder / folder ganti nama
        var checkedCount = 0
        var missingRecordIDs = Set<UUID>()
        var movedCount = 0
        var unknownParentCache: [String: String] = [:]

        for idx in uploadHistory.indices {
            guard uploadHistory[idx].status == .uploaded,
                  let fid = uploadHistory[idx].driveFileID else { continue }
            checkedCount += 1

            if !liveFileIDs.contains(fid) {
                missingRecordIDs.insert(uploadHistory[idx].id)
                continue
            }

            if let newParentID = fileParentByID[fid] {
                let resolvedName: String
                if let known = folderNameByID[newParentID] {
                    resolvedName = known
                } else if let cached = unknownParentCache[newParentID] {
                    resolvedName = cached
                } else if let meta = try? await getFolderMetadata(id: newParentID) {
                    resolvedName = meta.name
                    unknownParentCache[newParentID] = meta.name
                } else {
                    resolvedName = "Folder Drive Lain"
                    unknownParentCache[newParentID] = resolvedName
                }

                if uploadHistory[idx].folderID != newParentID || uploadHistory[idx].folderName != resolvedName {
                    uploadHistory[idx].folderID = newParentID
                    uploadHistory[idx].folderName = resolvedName
                    movedCount += 1
                }
            }
        }

        if !missingRecordIDs.isEmpty {
            uploadHistory.removeAll { missingRecordIDs.contains($0.id) }
        }
        if !missingRecordIDs.isEmpty || movedCount > 0 {
            saveHistory()
        }
        return (checkedCount, missingRecordIDs.count, movedCount)
    }

    func markLocalDeleted(forAssetIDs ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for idx in uploadHistory.indices {
            if ids.contains(uploadHistory[idx].localAssetID) && !uploadHistory[idx].localDeleted {
                uploadHistory[idx].localDeleted = true
                changed = true
            }
        }
        if changed {
            saveHistory()
        }
    }

    func deletableUploadedAssets(existingLocalIDs: Set<String>) -> (assetIDs: [String], totalBytes: Int64) {
        var seen = Set<String>()
        var ids: [String] = []
        var total: Int64 = 0
        for rec in uploadHistory {
            guard rec.status == .uploaded,
                  !rec.localDeleted,
                  !rec.isCompressedCopy,
                  existingLocalIDs.contains(rec.localAssetID),
                  !seen.contains(rec.localAssetID) else { continue }
            seen.insert(rec.localAssetID)
            ids.append(rec.localAssetID)
            total += rec.sizeBytes
        }
        return (ids, total)
    }

    // MARK: - OAuth 2.0 + PKCE

    func signIn() async throws {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        let codeVerifier = generateRandomBase64URL(byteCount: 32)
        let challengeHash = SHA256.hash(data: Data(codeVerifier.utf8))
        let codeChallenge = base64URLEncode(Data(challengeHash))
        let state = generateRandomBase64URL(byteCount: 16)

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: GoogleDriveConfig.clientID),
            URLQueryItem(name: "redirect_uri", value: GoogleDriveConfig.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleDriveConfig.scopes),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]

        guard let authURL = components.url else {
            throw GoogleDriveError.custom("URL login Google tidak valid.")
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: GoogleDriveConfig.urlScheme
            ) { url, error in
                self.authSession = nil
                if let error = error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionErrorDomain &&
                        nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: GoogleDriveError.authCancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                guard let url = url else {
                    continuation.resume(throwing: GoogleDriveError.invalidResponse("URL callback kosong"))
                    return
                }
                continuation.resume(returning: url)
            }
            session.presentationContextProvider = self.anchorProvider
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            if !session.start() {
                self.authSession = nil
                continuation.resume(throwing: GoogleDriveError.custom("Gagal membuka browser login Google."))
            }
        }

        let cbComponents = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        let returnedState = cbComponents?.queryItems?.first(where: { $0.name == "state" })?.value
        if returnedState != state {
            throw GoogleDriveError.invalidState
        }
        if let errParam = cbComponents?.queryItems?.first(where: { $0.name == "error" })?.value {
            throw GoogleDriveError.custom("Login ditolak: \(errParam)")
        }
        guard let code = cbComponents?.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GoogleDriveError.invalidResponse("Authorization code tidak ditemukan")
        }

        let newTokens = try await exchangeCodeForTokens(code: code, codeVerifier: codeVerifier)
        saveTokens(newTokens)
        try await fetchAccountAndQuota()
        _ = try? await ensureRootFolder()
    }

    func signOut() {
        KeychainStore.delete(account: tokenAccount)
        tokens = nil
        isSignedIn = false
        storageInfo = nil
        lastError = nil
        settings.rootFolderID = nil
        settings.lastFolderID = nil
        settings.lastFolderName = GoogleDriveConfig.rootFolderName
    }

    private func exchangeCodeForTokens(code: String, codeVerifier: String) async throws -> DriveTokens {
        let params: [String: String] = [
            "client_id": GoogleDriveConfig.clientID,
            "code": code,
            "code_verifier": codeVerifier,
            "grant_type": "authorization_code",
            "redirect_uri": GoogleDriveConfig.redirectURI
        ]
        let json = try await postForm(urlString: "https://oauth2.googleapis.com/token", params: params)
        guard let access = json["access_token"] as? String else {
            let desc = (json["error_description"] as? String) ?? (json["error"] as? String) ?? "Token tidak ditemukan"
            throw GoogleDriveError.invalidResponse(desc)
        }
        let refresh = json["refresh_token"] as? String
        let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3500
        return DriveTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
    }

    func validAccessToken() async throws -> String {
        guard let current = tokens else {
            throw GoogleDriveError.notSignedIn
        }
        if !current.isExpired {
            return current.accessToken
        }
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            signOut()
            throw GoogleDriveError.tokenExpired
        }
        let params: [String: String] = [
            "client_id": GoogleDriveConfig.clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        do {
            let json = try await postForm(urlString: "https://oauth2.googleapis.com/token", params: params)
            guard let access = json["access_token"] as? String else {
                signOut()
                throw GoogleDriveError.tokenExpired
            }
            let expiresIn = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3500
            let updated = DriveTokens(
                accessToken: access,
                refreshToken: (json["refresh_token"] as? String) ?? refreshToken,
                expiresAt: Date().addingTimeInterval(expiresIn)
            )
            saveTokens(updated)
            return updated.accessToken
        } catch {
            signOut()
            throw GoogleDriveError.tokenExpired
        }
    }

    // MARK: - Account & Quota

    @discardableResult
    func fetchAccountAndQuota() async throws -> DriveStorageInfo {
        let token = try await validAccessToken()
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/about")!
        comps.queryItems = [
            URLQueryItem(name: "fields", value: "user(emailAddress,displayName),storageQuota(limit,usage,usageInDrive)")
        ]
        let json = try await performJSONRequest(url: comps.url!, method: "GET", token: token)
        let userDict = json["user"] as? [String: Any]
        let quotaDict = json["storageQuota"] as? [String: Any]

        let email = (userDict?["emailAddress"] as? String) ?? "Akun Google"
        let displayName = userDict?["displayName"] as? String
        let limit = (quotaDict?["limit"] as? String).flatMap { Int64($0) }
        let usage = (quotaDict?["usage"] as? String).flatMap { Int64($0) } ?? 0
        let inDrive = (quotaDict?["usageInDrive"] as? String).flatMap { Int64($0) } ?? 0

        let info = DriveStorageInfo(
            email: email,
            displayName: displayName,
            limitBytes: limit,
            usageBytes: usage,
            usageInDriveBytes: inDrive
        )
        self.storageInfo = info
        return info
    }

    // MARK: - Folder Management

    func ensureRootFolder() async throws -> DriveFolder {
        if let cachedID = settings.rootFolderID {
            if let existing = try? await getFolderMetadata(id: cachedID) {
                return existing
            }
        }

        let token = try await validAccessToken()
        let escapedName = escapeQueryValue(GoogleDriveConfig.rootFolderName)
        let query = "mimeType = 'application/vnd.google-apps.folder' and name = '\(escapedName)' and 'root' in parents and trashed = false"
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name,parents)"),
            URLQueryItem(name: "pageSize", value: "10")
        ]
        let json = try await performJSONRequest(url: comps.url!, method: "GET", token: token)
        if let files = json["files"] as? [[String: Any]],
           let first = files.first,
           let id = first["id"] as? String,
           let name = first["name"] as? String {
            let folder = DriveFolder(id: id, name: name, parentID: "root")
            settings.rootFolderID = id
            if settings.lastFolderID == nil {
                settings.lastFolderID = id
                settings.lastFolderName = name
            }
            return folder
        }

        let created = try await createFolder(name: GoogleDriveConfig.rootFolderName, parentID: "root")
        settings.rootFolderID = created.id
        if settings.lastFolderID == nil {
            settings.lastFolderID = created.id
            settings.lastFolderName = created.name
        }
        return created
    }

    func getFolderMetadata(id: String) async throws -> DriveFolder {
        let token = try await validAccessToken()
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files/\(id)")!
        comps.queryItems = [
            URLQueryItem(name: "fields", value: "id,name,parents,trashed")
        ]
        let json = try await performJSONRequest(url: comps.url!, method: "GET", token: token)
        if let trashed = json["trashed"] as? Bool, trashed {
            throw GoogleDriveError.custom("Folder berada di Sampah Google Drive.")
        }
        guard let fid = json["id"] as? String, let name = json["name"] as? String else {
            throw GoogleDriveError.invalidResponse("Metadata folder tidak lengkap")
        }
        let parents = json["parents"] as? [String]
        return DriveFolder(id: fid, name: name, parentID: parents?.first)
    }

    func listFolders(in parentID: String) async throws -> [DriveFolder] {
        let token = try await validAccessToken()
        let escapedParent = escapeQueryValue(parentID)
        let query = "mimeType = 'application/vnd.google-apps.folder' and '\(escapedParent)' in parents and trashed = false"
        var comps = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "fields", value: "files(id,name,parents)"),
            URLQueryItem(name: "orderBy", value: "name"),
            URLQueryItem(name: "pageSize", value: "100")
        ]
        let json = try await performJSONRequest(url: comps.url!, method: "GET", token: token)
        let files = (json["files"] as? [[String: Any]]) ?? []
        return files.compactMap { dict in
            guard let id = dict["id"] as? String, let name = dict["name"] as? String else { return nil }
            let parents = dict["parents"] as? [String]
            return DriveFolder(id: id, name: name, parentID: parents?.first)
        }
    }

    func createFolder(name: String, parentID: String) async throws -> DriveFolder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GoogleDriveError.custom("Nama folder tidak boleh kosong.")
        }
        let token = try await validAccessToken()
        let url = URL(string: "https://www.googleapis.com/drive/v3/files?fields=id,name,parents")!
        var bodyDict: [String: Any] = [
            "name": trimmed,
            "mimeType": "application/vnd.google-apps.folder"
        ]
        if parentID != "root" {
            bodyDict["parents"] = [parentID]
        }
        let body = try JSONSerialization.data(withJSONObject: bodyDict)
        let json = try await performJSONRequest(url: url, method: "POST", token: token, jsonBody: body)
        guard let id = json["id"] as? String, let fname = json["name"] as? String else {
            throw GoogleDriveError.invalidResponse("Gagal membuat folder")
        }
        let parents = json["parents"] as? [String]
        return DriveFolder(id: id, name: fname, parentID: parents?.first ?? parentID)
    }

    func renameFolder(id: String, newName: String) async throws -> DriveFolder {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GoogleDriveError.custom("Nama folder tidak boleh kosong.")
        }
        let token = try await validAccessToken()
        let url = URL(string: "https://www.googleapis.com/drive/v3/files/\(id)?fields=id,name,parents")!
        let body = try JSONSerialization.data(withJSONObject: ["name": trimmed])
        let json = try await performJSONRequest(url: url, method: "PATCH", token: token, jsonBody: body)
        guard let fid = json["id"] as? String, let fname = json["name"] as? String else {
            throw GoogleDriveError.invalidResponse("Gagal mengganti nama folder")
        }
        let parents = json["parents"] as? [String]
        return DriveFolder(id: fid, name: fname, parentID: parents?.first)
    }

    // MARK: - HTTP Helpers

    private func performJSONRequest(
        url: URL,
        method: String,
        token: String,
        jsonBody: Data? = nil
    ) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let jsonBody = jsonBody {
            req.httpBody = jsonBody
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

        guard (200...299).contains(statusCode) else {
            let errDict = obj["error"] as? [String: Any]
            let msg = (errDict?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? "HTTP \(statusCode)"
            if statusCode == 401 {
                throw GoogleDriveError.tokenExpired
            }
            throw GoogleDriveError.apiError(statusCode, msg)
        }
        return obj
    }

    private func postForm(urlString: String, params: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: urlString)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = params.map { key, val in
            "\(percentEncode(key))=\(percentEncode(val))"
        }.joined(separator: "&")
        req.httpBody = encoded.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200...299).contains(statusCode) else {
            let desc = (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? "HTTP \(statusCode)"
            throw GoogleDriveError.apiError(statusCode, desc)
        }
        return obj
    }

    private func escapeQueryValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
    }

    private func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func generateRandomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
