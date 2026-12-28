import SwiftUI

struct DriveFolderPickerView: View {
    @EnvironmentObject private var drive: GoogleDriveService
    @Environment(\.dismiss) private var dismiss

    let itemCount: Int
    let totalBytes: Int64
    let isCompressedCopy: Bool
    let onConfirm: (DriveFolder) -> Void

    @State private var pathStack: [DriveFolder] = []
    @State private var subfolders: [DriveFolder] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    @State private var showCreateAlert: Bool = false
    @State private var newFolderName: String = ""
    @State private var renameTarget: DriveFolder?
    @State private var renameText: String = ""

    private var currentFolder: DriveFolder? {
        pathStack.last
    }

    private var quotaNotEnough: Bool {
        if let free = drive.storageInfo?.freeBytes {
            return totalBytes > free
        }
        return false
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // Header
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.cardElevated, in: Circle())
                    }

                    Spacer()

                    Text("Pilih Folder Google Drive")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)

                    Spacer()

                    if drive.isSignedIn && currentFolder != nil {
                        Button {
                            newFolderName = ""
                            showCreateAlert = true
                        } label: {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Theme.accent)
                                .frame(width: 34, height: 34)
                                .background(Theme.cardElevated, in: Circle())
                        }
                    } else {
                        Spacer().frame(width: 34)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)

                if !drive.isSignedIn {
                    signInPromptView
                } else {
                    folderBrowserContent
                }
            }
        }
        .task {
            if drive.isSignedIn {
                await initializeBrowser()
            }
        }
        .alert("Folder Baru", isPresented: $showCreateAlert) {
            TextField("Contoh: Liburan 2026", text: $newFolderName)
            Button("Batal", role: .cancel) {}
            Button("Buat") {
                Task { await createNewFolder() }
            }
        } message: {
            Text("Folder akan dibuat di dalam \"\(currentFolder?.name ?? "RuangKu")\".")
        }
        .alert(
            "Ganti Nama Folder",
            isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )
        ) {
            TextField("Nama baru", text: $renameText)
            Button("Batal", role: .cancel) { renameTarget = nil }
            Button("Simpan") {
                if let target = renameTarget {
                    renameTarget = nil
                    Task { await renameExistingFolder(target) }
                }
            }
        }
    }

    private var signInPromptView: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "icloud.and.arrow.up.fill")
                .font(.system(size: 56))
                .foregroundColor(Theme.accent)
            Text("Hubungkan Google Drive")
                .font(.title3.weight(.bold))
                .foregroundColor(.white)
            Text("Login sekali pakai akun Google kamu. RuangKu hanya bisa mengakses folder & file yang dibuat oleh RuangKu sendiri (izin drive.file).")
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if let err = errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundColor(Theme.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                Task {
                    errorMessage = nil
                    do {
                        try await drive.signIn()
                        await initializeBrowser()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if drive.isAuthenticating {
                        ProgressView().tint(.white).scaleEffect(0.85)
                    } else {
                        Image(systemName: "person.badge.key.fill")
                    }
                    Text(drive.isAuthenticating ? "Menghubungkan..." : "Login dengan Google")
                }
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Theme.accent, in: Capsule())
            }
            .disabled(drive.isAuthenticating)
            .padding(.horizontal, 32)
            Spacer()
        }
    }

    private var folderBrowserContent: some View {
        VStack(spacing: 10) {
            // Quota bar
            if let info = drive.storageInfo {
                HStack {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.caption)
                        .foregroundColor(quotaNotEnough ? Theme.danger : Theme.savings)
                    Text(info.email)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                    Spacer()
                    if let free = info.freeBytes {
                        Text("Sisa: \(SizeFormat.string(free))")
                            .font(.caption.weight(.bold))
                            .foregroundColor(quotaNotEnough ? Theme.danger : Theme.savings)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
            }

            // Breadcrumb bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(pathStack.enumerated()), id: \.element.id) { idx, folder in
                        let isLast = idx == pathStack.count - 1
                        Button {
                            guard !isLast else { return }
                            pathStack = Array(pathStack.prefix(idx + 1))
                            Task { await loadSubfolders() }
                        } label: {
                            HStack(spacing: 4) {
                                if idx == 0 {
                                    Image(systemName: "folder.fill").font(.caption2)
                                }
                                Text(folder.name)
                                    .font(.caption.weight(isLast ? .bold : .medium))
                            }
                            .foregroundColor(isLast ? .white : .white.opacity(0.65))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isLast ? Theme.accent.opacity(0.32) : Theme.card, in: Capsule())
                        }
                        if !isLast {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white.opacity(0.35))
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            if let err = errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundColor(Theme.danger)
                    .padding(.horizontal, 16)
            }

            // Folder list
            if isLoading {
                Spacer()
                ProgressView().tint(Theme.accent)
                Spacer()
            } else if subfolders.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 42))
                        .foregroundColor(.white.opacity(0.3))
                    Text("Belum ada subfolder di sini.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.65))
                    Button {
                        newFolderName = ""
                        showCreateAlert = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                            Text("Buat Subfolder")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Theme.cardElevated, in: Capsule())
                    }
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(subfolders) { folder in
                            Button {
                                pathStack.append(folder)
                                Task { await loadSubfolders() }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill")
                                        .font(.title3)
                                        .foregroundColor(Theme.accent)
                                    Text(folder.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    Menu {
                                        Button {
                                            renameText = folder.name
                                            renameTarget = folder
                                        } label: {
                                            Label("Ganti Nama", systemImage: "pencil")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.subheadline)
                                            .foregroundColor(.white.opacity(0.5))
                                            .frame(width: 28, height: 28)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white.opacity(0.35))
                                }
                                .padding(14)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
            }

            // Bottom confirm CTA
            if let folder = currentFolder {
                VStack(spacing: 8) {
                    if quotaNotEnough {
                        Text("Sisa kuota Google Drive kemungkinan tidak cukup untuk \(SizeFormat.string(totalBytes)).")
                            .font(.caption)
                            .foregroundColor(Theme.danger)
                            .multilineTextAlignment(.center)
                    }
                    if isCompressedCopy {
                        Text("Yang di-upload: file hasil kompresi")
                            .font(.caption2)
                            .foregroundColor(Theme.savings)
                    } else if drive.settings.deleteAfterUpload {
                        Text("Mode Pindah Aktif: file di iPhone akan dipindah ke Recently Deleted setelah upload terverifikasi.")
                            .font(.caption2)
                            .foregroundColor(Theme.screenshotColor)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        onConfirm(folder)
                        dismiss()
                    } label: {
                        Text("Upload \(itemCount) item (\(SizeFormat.string(totalBytes))) ke \"\(folder.name)\"")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Theme.accent, in: Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Theme.card.opacity(0.95))
            }
        }
    }

    private func initializeBrowser() async {
        isLoading = true
        errorMessage = nil
        do {
            _ = try? await drive.fetchAccountAndQuota()
            let root = try await drive.ensureRootFolder()
            pathStack = [root]
            await loadSubfolders()
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    private func loadSubfolders() async {
        guard let parent = currentFolder else { return }
        isLoading = true
        errorMessage = nil
        do {
            subfolders = try await drive.listFolders(in: parent.id)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func createNewFolder() async {
        guard let parent = currentFolder else { return }
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let created = try await drive.createFolder(name: name, parentID: parent.id)
            subfolders.append(created)
            subfolders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func renameExistingFolder(_ target: DriveFolder) async {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let updated = try await drive.renameFolder(id: target.id, newName: name)
            if let idx = subfolders.firstIndex(where: { $0.id == target.id }) {
                subfolders[idx] = updated
                subfolders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
