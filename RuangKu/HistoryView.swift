import SwiftUI
import UIKit

private enum HistoryMode: String, CaseIterable, Identifiable {
    case compression = "Kompresi"
    case drive = "Google Drive"
    var id: String { rawValue }
}

private struct DriveFolderSummaryChip: Identifiable {
    let id: String
    let name: String
    let totalCount: Int
    let deletableCount: Int
}

struct HistoryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager

    @State private var mode: HistoryMode = .compression
    @State private var filter: HistoryFilter = .all
    @State private var compareRecord: CompressionRecord?
    @State private var uploadCompressedTarget: DriveUploadTarget?

    @State private var selectedFolderID: String? = nil
    @State private var isSelectingDrive: Bool = false
    @State private var selectedDriveAssetIDs: Set<String> = []
    @State private var pendingDeleteAssetIDs: [String] = []
    @State private var pendingDeleteLabel: String = ""
    @State private var showDriveDeleteConfirm: Bool = false
    @State private var isDeletingDriveLocals: Bool = false
    @State private var driveDeleteError: String?
    @State private var isSyncingDrive: Bool = false
    @State private var syncAlertMessage: String?

    private var filteredHistory: [CompressionRecord] {
        switch filter {
        case .all:
            return library.history
        case .pendingReview:
            return library.history.filter { $0.status == .pendingReview }
        case .completed:
            return library.history.filter { $0.status == .completed }
        case .skipped:
            return library.history.filter { $0.status == .skipped || $0.status == .failed }
        }
    }

    private var totalUploadedBytes: Int64 {
        drive.uploadHistory
            .filter { $0.status == .uploaded }
            .reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("History")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                if library.pendingReviewCount > 0 {
                    Text("\(library.pendingReviewCount) Cek Mata")
                        .font(.caption.weight(.bold))
                        .foregroundColor(Theme.savings)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Theme.savings.opacity(0.18), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Picker("Mode Riwayat", selection: $mode) {
                ForEach(HistoryMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            if mode == .compression {
                compressionHistoryContent
            } else {
                driveHistoryContent
            }
        }
        .fullScreenCover(item: $compareRecord) { rec in
            CompareReviewView(record: rec)
                .environmentObject(library)
        }
        .sheet(item: $uploadCompressedTarget) { target in
            DriveFolderPickerView(
                itemCount: 1,
                totalBytes: target.expectedSizeBytes,
                isCompressedCopy: true
            ) { folder in
                driveQueue.enqueue(
                    targets: [target],
                    folder: folder,
                    driveService: drive
                ) { deletedIDs in
                    library.markAssetsDeletedExternally(deletedIDs)
                }
            }
            .environmentObject(drive)
        }
        .alert("Hapus \(pendingDeleteAssetIDs.count) item dari iPhone?", isPresented: $showDriveDeleteConfirm) {
            Button("Batal", role: .cancel) {
                pendingDeleteAssetIDs = []
            }
            Button("Hapus ke Recently Deleted", role: .destructive) {
                let targetIDSet = Set(pendingDeleteAssetIDs)
                pendingDeleteAssetIDs = []
                Task {
                    isDeletingDriveLocals = true
                    let targetItems = library.items.filter { targetIDSet.contains($0.id) }
                    if targetItems.isEmpty {
                        drive.markLocalDeleted(forAssetIDs: targetIDSet)
                        isDeletingDriveLocals = false
                        selectedDriveAssetIDs.removeAll()
                        isSelectingDrive = false
                        return
                    }
                    let res = await library.deleteItems(targetItems)
                    isDeletingDriveLocals = false
                    if res.success {
                        drive.markLocalDeleted(forAssetIDs: targetIDSet)
                        selectedDriveAssetIDs.removeAll()
                        isSelectingDrive = false
                    } else if let err = res.errorMessage {
                        driveDeleteError = err
                    }
                }
            }
        } message: {
            Text("\(pendingDeleteLabel) akan dipindahkan ke Recently Deleted di Apple Photos (aman selama 30 hari, file di Google Drive tetap utuh).")
        }
        .alert("Gagal Menghapus", isPresented: Binding(
            get: { driveDeleteError != nil },
            set: { if !$0 { driveDeleteError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(driveDeleteError ?? "")
        }
        .alert("Sinkronisasi Google Drive", isPresented: Binding(
            get: { syncAlertMessage != nil },
            set: { if !$0 { syncAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(syncAlertMessage ?? "")
        }
    }

    private var compressionHistoryContent: some View {
        let displayed = filteredHistory

        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total Hemat")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                    Text(SizeFormat.string(library.totalHistorySavedBytes))
                        .font(.title2.weight(.bold))
                        .foregroundColor(Theme.savings)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Total Riwayat")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                    Text("\(library.history.count) item")
                        .font(.headline)
                        .foregroundColor(.white)
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
            .padding(.horizontal, 16)

            Picker("Filter Riwayat", selection: $filter) {
                ForEach(HistoryFilter.allCases) { f in
                    Text(f.title).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            if displayed.isEmpty {
                Spacer()
                Text(filter == .pendingReview ? "Tidak ada item menunggu cek mata." : "Belum ada riwayat kompresi.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.6))
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(displayed) { record in
                            let canCompare = record.status == .pendingReview && record.newID != nil
                            let canUploadCompressed = (record.status == .completed || record.status == .pendingReview) && record.newID != nil

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(record.filename)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    statusBadge(record.status)
                                }

                                if let comp = record.compressedBytes, record.status == .completed || record.status == .pendingReview {
                                    Text("\(SizeFormat.string(record.originalBytes)) → \(SizeFormat.string(comp))  ·  Hemat \(SizeFormat.string(record.savedBytes)) (\(record.savedPercent)%)")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(Theme.savings)
                                } else if let reason = record.reason {
                                    Text(reason)
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.68))
                                }

                                if canCompare || canUploadCompressed {
                                    HStack(spacing: 8) {
                                        if canCompare {
                                            Button {
                                                compareRecord = record
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: "eye.fill")
                                                    Text("Bandingkan")
                                                }
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Theme.accent, in: Capsule())
                                            }
                                        }
                                        if canUploadCompressed, let newID = record.newID {
                                            Button {
                                                uploadCompressedTarget = DriveUploadTarget(
                                                    localAssetID: newID,
                                                    filename: record.filename,
                                                    expectedSizeBytes: record.compressedBytes ?? record.originalBytes,
                                                    isVideo: record.isVideo,
                                                    isLivePhoto: false,
                                                    isCompressedCopy: true
                                                )
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: "icloud.and.arrow.up.fill")
                                                    Text("Upload Hasil")
                                                }
                                                .font(.caption2.weight(.bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(Theme.savings.opacity(0.85), in: Capsule())
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.top, 2)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(canCompare ? Theme.accent.opacity(0.45) : Theme.border, lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var driveHistoryContent: some View {
        let existingLocalIDs = Set(library.items.map { $0.id })
        let folderChips = buildFolderChips(existingLocalIDs: existingLocalIDs)
        let displayed = drive.uploadHistory.filter { rec in
            guard let fid = selectedFolderID else { return true }
            return rec.folderID == fid
        }

        let deletableInfo = computeDeletable(from: displayed, existingLocalIDs: existingLocalIDs)
        let failedRecords = displayed.filter { $0.status == .failed }
        let selectedItems = library.items.filter { selectedDriveAssetIDs.contains($0.id) }
        let selectedBytes = selectedItems.reduce(Int64(0)) { $0 + $1.fileSize }

        return ZStack(alignment: .bottom) {
            VStack(spacing: 11) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total Terkirim")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.65))
                        Text(SizeFormat.string(totalUploadedBytes))
                            .font(.title2.weight(.bold))
                            .foregroundColor(Theme.accent)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        if let free = drive.storageInfo?.freeBytes {
                            Text("Sisa Kuota Drive")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.65))
                            Text(SizeFormat.string(free))
                                .font(.headline)
                                .foregroundColor(Theme.savings)
                        } else {
                            Text("Riwayat Upload")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.65))
                            Text("\(drive.uploadHistory.count) item")
                                .font(.headline)
                                .foregroundColor(.white)
                        }
                    }
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
                .padding(.horizontal, 16)

                if !folderChips.isEmpty {
                    driveFolderChipsBar(chips: folderChips)
                }

                // Action Bar: Sinkron | Ulangi Gagal | Pilih Beberapa | Hapus Semua
                if drive.isSignedIn || !deletableInfo.assetIDs.isEmpty || !failedRecords.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if drive.isSignedIn {
                                Button {
                                    performDriveSync()
                                } label: {
                                    HStack(spacing: 5) {
                                        if isSyncingDrive {
                                            ProgressView().tint(.white).scaleEffect(0.75)
                                        } else {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                        }
                                        Text(isSyncingDrive ? "Sinkron..." : "Sinkron Drive")
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(Theme.accent, in: Capsule())
                                }
                                .disabled(isSyncingDrive)
                            }
                            
                            if !failedRecords.isEmpty {
                                Button {
                                    retryFailedUploads(from: failedRecords)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.clockwise")
                                        Text("Ulangi Gagal (\(failedRecords.count))")
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(Theme.screenshotColor, in: Capsule())
                                }
                            }

                            if !deletableInfo.assetIDs.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        isSelectingDrive.toggle()
                                        if !isSelectingDrive {
                                            selectedDriveAssetIDs.removeAll()
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isSelectingDrive ? "xmark.circle" : "checkmark.circle")
                                        Text(isSelectingDrive ? "Batal Pilih" : "Pilih Beberapa")
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(isSelectingDrive ? Theme.cardElevated : Theme.card, in: Capsule())
                                    .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                                }

                                Button {
                                    let folderLabel = selectedFolderID.flatMap { id in folderChips.first(where: { $0.id == id })?.name } ?? "Semua Folder"
                                    pendingDeleteAssetIDs = deletableInfo.assetIDs
                                    pendingDeleteLabel = "\(deletableInfo.assetIDs.count) file (\(SizeFormat.string(deletableInfo.totalBytes))) dari folder \"\(folderLabel)\""
                                    showDriveDeleteConfirm = true
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "trash.fill")
                                        Text("Hapus Semua (\(deletableInfo.assetIDs.count))")
                                    }
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(Theme.danger.opacity(0.9), in: Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if displayed.isEmpty {
                    Spacer()
                    Text("Belum ada riwayat upload ke Google Drive.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.6))
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(displayed) { rec in
                                driveHistoryRow(rec: rec, existingLocalIDs: existingLocalIDs)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, isSelectingDrive && !selectedDriveAssetIDs.isEmpty ? 88 : 16)
                    }
                }
            }

            if isSelectingDrive && !selectedDriveAssetIDs.isEmpty {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(selectedDriveAssetIDs.count) dipilih")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                        Text(SizeFormat.string(selectedBytes))
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                    }
                    Spacer()
                    Button {
                        let ids = Array(selectedDriveAssetIDs)
                        pendingDeleteAssetIDs = ids
                        pendingDeleteLabel = "\(ids.count) file terpilih (\(SizeFormat.string(selectedBytes)))"
                        showDriveDeleteConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            if isDeletingDriveLocals {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            } else {
                                Image(systemName: "trash.fill")
                            }
                            Text("Hapus dari iPhone (\(selectedDriveAssetIDs.count))")
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 11)
                        .background(Theme.danger, in: Capsule())
                    }
                    .disabled(isDeletingDriveLocals)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }

    private func performDriveSync() {
        guard !isSyncingDrive else { return }
        isSyncingDrive = true
        Task {
            do {
                let result = try await drive.syncUploadedRecordsWithDrive()
                if result.removedCount == 0 && result.movedCount == 0 {
                    syncAlertMessage = "Semua \(result.checkedCount) file & foldernya sudah sinkron dengan Google Drive."
                } else {
                    var parts: [String] = []
                    if result.removedCount > 0 {
                        parts.append("\(result.removedCount) file terhapus di Drive (kembali jadi Belum di Drive)")
                    }
                    if result.movedCount > 0 {
                        parts.append("\(result.movedCount) file foldernya diperbarui")
                    }
                    syncAlertMessage = "Sinkronisasi selesai: " + parts.joined(separator: ", ") + "."
                }
            } catch {
                syncAlertMessage = "Gagal sinkronisasi: \(error.localizedDescription)"
            }
            isSyncingDrive = false
        }
    }

    private func retryFailedUploads(from failedRecords: [DriveUploadRecord]) {
        guard let firstFolderID = failedRecords.first?.folderID,
              let firstFolderName = failedRecords.first?.folderName else { return }

        let batch = failedRecords.filter { $0.folderID == firstFolderID }
        var seen = Set<String>()
        var targets: [DriveUploadTarget] = []
        var idsToRemove = Set<UUID>()

        for rec in batch {
            idsToRemove.insert(rec.id)
            let key = "\(rec.localAssetID)_\(rec.isCompressedCopy)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            targets.append(
                DriveUploadTarget(
                    localAssetID: rec.localAssetID,
                    filename: rec.filename,
                    expectedSizeBytes: rec.sizeBytes,
                    isVideo: rec.isVideo,
                    isLivePhoto: rec.isLivePhoto,
                    isCompressedCopy: rec.isCompressedCopy
                )
            )
        }

        drive.removeUploadRecords(ids: idsToRemove)
        let folder = DriveFolder(id: firstFolderID, name: firstFolderName, parentID: nil)
        driveQueue.enqueue(targets: targets, folder: folder, driveService: drive) { deletedIDs in
            library.markAssetsDeletedExternally(deletedIDs)
        }
    }

    private func driveFolderChipsBar(chips: [DriveFolderSummaryChip]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                let allActive = selectedFolderID == nil
                Button {
                    selectedFolderID = nil
                    selectedDriveAssetIDs.removeAll()
                } label: {
                    Text("Semua Folder")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(allActive ? Theme.accent : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: allActive ? 0 : 1))
                }

                ForEach(chips) { chip in
                    let active = selectedFolderID == chip.id
                    Button {
                        selectedFolderID = chip.id
                        selectedDriveAssetIDs.removeAll()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10))
                            Text(chip.name)
                                .font(.caption.weight(.semibold))
                            if chip.deletableCount > 0 {
                                Text("· \(chip.deletableCount) di HP")
                                    .font(.caption2)
                                    .opacity(0.85)
                            }
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(active ? Theme.accent : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: active ? 0 : 1))
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func driveHistoryRow(rec: DriveUploadRecord, existingLocalIDs: Set<String>) -> some View {
        let stillOnPhone = !rec.localDeleted && existingLocalIDs.contains(rec.localAssetID)
        let isSelectable = rec.status == .uploaded && !rec.isCompressedCopy && stillOnPhone
        let isChosen = selectedDriveAssetIDs.contains(rec.localAssetID)

        return Button {
            if isSelectingDrive && isSelectable {
                if isChosen {
                    selectedDriveAssetIDs.remove(rec.localAssetID)
                } else {
                    selectedDriveAssetIDs.insert(rec.localAssetID)
                }
            }
        } label: {
            HStack(spacing: 10) {
                if isSelectingDrive {
                    if isSelectable {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 21))
                            .foregroundColor(isChosen ? Theme.danger : .white.opacity(0.35))
                    } else {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 18))
                            .foregroundColor(.white.opacity(0.18))
                    }
                }

                if stillOnPhone {
                    AssetThumbnailView(
                        assetID: rec.localAssetID,
                        isVideo: rec.isVideo,
                        isLivePhoto: rec.isLivePhoto
                    )
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.cardElevated)
                        .frame(width: 54, height: 54)
                        .overlay(
                            Image(systemName: rec.status == .uploaded ? "checkmark.icloud.fill" : "exclamationmark.icloud")
                                .font(.title3)
                                .foregroundColor(rec.status == .uploaded ? Theme.savings : Theme.danger)
                        )
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(rec.filename)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Spacer()
                        driveStatusBadge(rec.status)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.caption2)
                            .foregroundColor(Theme.accent)
                        Text(rec.folderName)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white.opacity(0.78))
                            .lineLimit(1)
                        Text("· \(SizeFormat.string(rec.sizeBytes))")
                            .font(.caption)
                            .foregroundColor(Theme.savings)
                    }

                    HStack(spacing: 6) {
                        if rec.isCompressedCopy {
                            miniBadge("Hasil Kompres", color: Theme.accent)
                        }
                        if rec.status == .uploaded && !stillOnPhone && !rec.isCompressedCopy {
                            miniBadge("Sudah dihapus di HP", color: Theme.savings)
                        }
                        if let msg = rec.message {
                            Text(msg)
                                .font(.caption2)
                                .foregroundColor(rec.status == .failed ? Theme.danger : .white.opacity(0.58))
                                .lineLimit(1)
                        }
                    }

                    if !isSelectingDrive, rec.status == .uploaded, let link = rec.webViewLink, let url = URL(string: link) {
                        Button {
                            UIApplication.shared.open(url)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.right.square")
                                Text("Buka di Google Drive")
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundColor(Theme.accent)
                        }
                        .padding(.top, 1)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isChosen ? Theme.danger.opacity(0.14) : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isChosen ? Theme.danger.opacity(0.6) : Theme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func miniBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
    }

    private func buildFolderChips(existingLocalIDs: Set<String>) -> [DriveFolderSummaryChip] {
        var order: [String] = []
        var nameMap: [String: String] = [:]
        var totalMap: [String: Int] = [:]
        var deletableSetMap: [String: Set<String>] = [:]

        for rec in drive.uploadHistory {
            if nameMap[rec.folderID] == nil {
                order.append(rec.folderID)
                nameMap[rec.folderID] = rec.folderName
            }
            totalMap[rec.folderID, default: 0] += 1
            if rec.status == .uploaded && !rec.localDeleted && !rec.isCompressedCopy && existingLocalIDs.contains(rec.localAssetID) {
                deletableSetMap[rec.folderID, default: []].insert(rec.localAssetID)
            }
        }

        return order.map { fid in
            DriveFolderSummaryChip(
                id: fid,
                name: nameMap[fid] ?? "Folder",
                totalCount: totalMap[fid] ?? 0,
                deletableCount: deletableSetMap[fid]?.count ?? 0
            )
        }
    }

    private func computeDeletable(from records: [DriveUploadRecord], existingLocalIDs: Set<String>) -> (assetIDs: [String], totalBytes: Int64) {
        var seen = Set<String>()
        var ids: [String] = []
        var total: Int64 = 0
        for rec in records {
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

    private func driveStatusBadge(_ status: DriveUploadStatus) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .uploaded: return ("Terkirim", Theme.savings)
            case .failed: return ("Gagal", Theme.danger)
            case .cancelled: return ("Batal", Theme.screenshotColor)
            }
        }()
        return Text(label)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.2), in: Capsule())
    }

    private func statusBadge(_ status: CompressionRecordStatus) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .completed: return ("Selesai", Theme.savings)
            case .pendingReview: return ("Cek Mata", Theme.accent)
            case .skipped: return ("Dilewati", Theme.screenshotColor)
            case .failed: return ("Gagal", Theme.danger)
            }
        }()
        return Text(label)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.2), in: Capsule())
    }
}
