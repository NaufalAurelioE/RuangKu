import Photos
import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager

    @State private var selectedTab: AppTab = .report
    @State private var scrollFilter: MediaFilterState = MediaFilterState()
    @State private var showQueueSheet: Bool = false
    @State private var showDriveQueueSheet: Bool = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            if library.isAuthorized {
                mainInterface
            } else {
                PermissionView()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            library.refreshAuthorization()
        }
        .sheet(isPresented: $showQueueSheet) {
            CompressionQueueSheet()
                .environmentObject(library)
        }
        .sheet(isPresented: $showDriveQueueSheet) {
            DriveUploadQueueSheet()
                .environmentObject(driveQueue)
        }
    }

    private var mainInterface: some View {
        // ZStack menjaga ke-4 tab tetap hidup agar posisi scroll, search & centangan tidak reset saat pindah tab
        ZStack {
            ReportView(onJumpToFilter: { newFilter in
                scrollFilter = newFilter
                selectedTab = .scroll
            })
            .opacity(selectedTab == .report ? 1 : 0)
            .allowsHitTesting(selectedTab == .report)
            .accessibilityHidden(selectedTab != .report)
            .zIndex(selectedTab == .report ? 1 : 0)

            SwipeReviewView(filter: $scrollFilter)
                .opacity(selectedTab == .swipe ? 1 : 0)
                .allowsHitTesting(selectedTab == .swipe)
                .accessibilityHidden(selectedTab != .swipe)
                .zIndex(selectedTab == .swipe ? 1 : 0)

            ScrollListView(filter: $scrollFilter)
                .opacity(selectedTab == .scroll ? 1 : 0)
                .allowsHitTesting(selectedTab == .scroll)
                .accessibilityHidden(selectedTab != .scroll)
                .zIndex(selectedTab == .scroll ? 1 : 0)

            HistoryView()
                .opacity(selectedTab == .history ? 1 : 0)
                .allowsHitTesting(selectedTab == .history)
                .accessibilityHidden(selectedTab != .history)
                .zIndex(selectedTab == .history ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if driveQueue.isUploading {
                    Button {
                        showDriveQueueSheet = true
                    } label: {
                        DriveUploadBannerView()
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                }

                if library.isCompressing {
                    Button {
                        showQueueSheet = true
                    } label: {
                        CompressionBannerView()
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                } else if library.isScanning {
                    ScanningBannerView(
                        text: library.scanStatusText,
                        current: library.scannedCount,
                        total: library.totalToScan,
                        progress: library.scanProgress
                    )
                    .padding(.horizontal, 16)
                } else if library.isEnrichingVideos {
                    ScanningBannerView(
                        text: "Membaca FPS & codec video...",
                        current: library.enrichedVideoCount,
                        total: library.totalVideosToEnrich,
                        progress: library.totalVideosToEnrich > 0
                            ? Double(library.enrichedVideoCount) / Double(library.totalVideosToEnrich)
                            : 0
                    )
                    .padding(.horizontal, 16)
                }

                CustomTabBar(
                    selectedTab: $selectedTab,
                    pendingReviewCount: library.pendingReviewCount
                )
                .padding(.horizontal, 18)
                .padding(.bottom, 6)
            }
        }
    }
}

// MARK: - Drive Upload Progress Banner & Sheet

struct DriveUploadBannerView: View {
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if driveQueue.isPaused {
                    Image(systemName: "pause.circle.fill")
                        .foregroundColor(Theme.screenshotColor)
                } else {
                    ProgressView()
                        .tint(Theme.accent)
                        .scaleEffect(0.8)
                }
                Text(driveQueue.isPaused ? "Upload Dijeda" : "Upload ke Drive...")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                Text(driveQueue.currentFilename)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Text("\(min(driveQueue.currentIndex + 1, driveQueue.queueTargets.count)) / \(driveQueue.queueTargets.count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundColor(Theme.accent)
            }
            ProgressView(value: min(max(driveQueue.currentFileProgress, 0), 1))
                .tint(Theme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.accent.opacity(0.45), lineWidth: 1)
        )
    }
}

struct DriveUploadQueueSheet: View {
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    Text("Antrean Google Drive")
                        .font(.title3.weight(.bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.cardElevated, in: Circle())
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "folder.fill")
                            .foregroundColor(Theme.accent)
                        Text("Tujuan: \(driveQueue.currentFolderName)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Theme.accent)
                        Spacer()
                    }

                    Text(driveQueue.currentFilename.isEmpty ? "Menyiapkan..." : driveQueue.currentFilename)
                        .font(.headline)
                        .foregroundColor(.white)
                        .lineLimit(1)

                    ProgressView(value: min(max(driveQueue.currentFileProgress, 0), 1))
                        .tint(Theme.accent)

                    HStack {
                        Text("\(SizeFormat.string(driveQueue.currentBytesSent)) / \(SizeFormat.string(driveQueue.currentTotalBytes))")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(Theme.savings)
                        Spacer()
                        Text("Item \(min(driveQueue.currentIndex + 1, max(1, driveQueue.queueTargets.count))) dari \(driveQueue.queueTargets.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))

                HStack(spacing: 10) {
                    driveStatBox(title: "Berhasil", value: "\(driveQueue.completedCount)", color: Theme.savings)
                    driveStatBox(title: "Gagal", value: "\(driveQueue.failedCount)", color: Theme.danger)
                }

                HStack {
                    Text("Total Terkirim Sesi Ini")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.7))
                    Spacer()
                    Text(SizeFormat.string(driveQueue.uploadedTotalBytes))
                        .font(.headline.weight(.bold))
                        .foregroundColor(Theme.savings)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("Upload berjalan di latar belakang meski kamu pindah aplikasi (jangan ditutup paksa dari App Switcher). Notifikasi akan muncul saat selesai.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.55))
                    .multilineTextAlignment(.center)

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        driveQueue.togglePause()
                    } label: {
                        HStack {
                            Image(systemName: driveQueue.isPaused ? "play.fill" : "pause.fill")
                            Text(driveQueue.isPaused ? "Lanjut" : "Pause")
                        }
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: Capsule())
                    }

                    Button {
                        driveQueue.cancelAll()
                        dismiss()
                    } label: {
                        Text("Batal")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.danger, in: Capsule())
                    }
                }
            }
            .padding(18)
        }
    }

    private func driveStatBox(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title2.weight(.bold))
                .foregroundColor(color)
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Compression Progress Banner & Sheet

struct CompressionBannerView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if library.isQueuePaused {
                    Image(systemName: "pause.circle.fill")
                        .foregroundColor(Theme.screenshotColor)
                } else {
                    ProgressView()
                        .tint(Theme.savings)
                        .scaleEffect(0.8)
                }
                Text(library.isQueuePaused ? "Dijeda" : "Mengompres...")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                Text(library.currentItemName)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Text("\(min(library.currentQueueIndex + 1, library.queueItems.count)) / \(library.queueItems.count)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundColor(Theme.savings)
            }
            ProgressView(value: min(max(library.currentItemProgress, 0), 1))
                .tint(Theme.savings)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.savings.opacity(0.4), lineWidth: 1)
        )
    }
}

struct CompressionQueueSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    Text("Antrean Kompresi")
                        .font(.title3.weight(.bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.cardElevated, in: Circle())
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(library.currentItemName.isEmpty ? "Menyiapkan..." : library.currentItemName)
                        .font(.headline)
                        .foregroundColor(.white)
                        .lineLimit(1)
                    ProgressView(value: min(max(library.currentItemProgress, 0), 1))
                        .tint(Theme.savings)
                    HStack {
                        Text("\(Int((library.currentItemProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(Theme.savings)
                        Spacer()
                        Text("Item \(min(library.currentQueueIndex + 1, max(1, library.queueItems.count))) dari \(library.queueItems.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))

                HStack(spacing: 10) {
                    statBox(title: "Berhasil", value: "\(library.queueCompletedCount)", color: Theme.savings)
                    statBox(title: "Dilewati", value: "\(library.queueSkippedCount)", color: Theme.screenshotColor)
                    statBox(title: "Gagal", value: "\(library.queueFailedCount)", color: Theme.danger)
                }

                HStack {
                    Text("Total Hemat Sesi Ini")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.7))
                    Spacer()
                    Text(SizeFormat.string(library.queueSavedBytes))
                        .font(.headline.weight(.bold))
                        .foregroundColor(Theme.savings)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("Layar dijaga tetap menyala agar kompresi tidak terputus. Jika kamu pindah aplikasi terlalu lama, iOS akan menjeda antrean secara otomatis.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.55))
                    .multilineTextAlignment(.center)

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        library.togglePauseQueue()
                    } label: {
                        HStack {
                            Image(systemName: library.isQueuePaused ? "play.fill" : "pause.fill")
                            Text(library.isQueuePaused ? "Lanjut" : "Pause")
                        }
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: Capsule())
                    }

                    Button {
                        library.cancelQueue()
                        dismiss()
                    } label: {
                        Text("Batal")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.danger, in: Capsule())
                    }
                }
            }
            .padding(18)
        }
    }

    private func statBox(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title2.weight(.bold))
                .foregroundColor(color)
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct PermissionView: View {
    @EnvironmentObject private var library: LibraryStore

    private var isDenied: Bool {
        library.authStatus == .denied || library.authStatus == .restricted
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.16))
                    .frame(width: 112, height: 112)
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundColor(Theme.accent)
            }

            VStack(spacing: 10) {
                Text("RuangKu")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundColor(.white)

                Text("Kelola penyimpanan foto & video langsung di iPhone kamu. 100% lokal, tanpa iklan.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            VStack(alignment: .leading, spacing: 12) {
                featureRow(icon: "magnifyingglass", text: "Scan & urutkan dari ukuran terbesar")
                featureRow(icon: "lock.shield.fill", text: "Kompresi terjadi lokal di HP")
                featureRow(icon: "icloud.and.arrow.up.fill", text: "Backup rapi ke folder Google Drive")
            }
            .padding(18)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
            .padding(.horizontal, 24)

            Spacer()

            Button {
                if isDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                } else {
                    library.requestAccess()
                }
            } label: {
                Text(isDenied ? "Buka Pengaturan iPhone" : "Izinkan Akses Galeri")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(.horizontal, 24)

            if isDenied {
                Text("Aktifkan izin Foto (Full Access) di Settings → RuangKu → Photos.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Spacer().frame(height: 16)
        }
    }

    private func featureRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Theme.savings)
                .frame(width: 24)
            Text(text)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.88))
            Spacer()
        }
    }
}

struct ScanningBannerView: View {
    let text: String
    let current: Int
    let total: Int
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView()
                    .tint(Theme.accent)
                    .scaleEffect(0.8)
                Text(text)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                Spacer()
                Text("\(current) / \(total)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
            }
            ProgressView(value: min(max(progress, 0), 1))
                .tint(Theme.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.accent.opacity(0.35), lineWidth: 1)
        )
    }
}

struct CustomTabBar: View {
    @Binding var selectedTab: AppTab
    let pendingReviewCount: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AppTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 17, weight: .semibold))
                            if tab == .history && pendingReviewCount > 0 {
                                Circle()
                                    .fill(Theme.savings)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 6, y: -3)
                            }
                        }
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(active ? .white : .white.opacity(0.55))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        active ? Theme.accent.opacity(0.32) : Color.clear,
                        in: Capsule()
                    )
                }
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Theme.card.opacity(0.82), in: Capsule())
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }
}

struct UndoBatchSheet: View {
    let items: [MediaItem]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Baru Dihapus")
                        .font(.title3.weight(.bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.cardElevated, in: Circle())
                    }
                }

                Text("Aturan iOS tidak mengizinkan aplikasi luar mengembalikan file secara otomatis. Semua item ini tersimpan aman di album **Recently Deleted** di Apple Photos selama 30 hari.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.72))

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { item in
                            HStack {
                                Text(item.filename)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Spacer()
                                Text(SizeFormat.string(item.fileSize))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.white.opacity(0.65))
                            }
                            .padding(12)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }

                Button {
                    if let url = URL(string: "photos-redirect://") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Buka Apple Photos (Recently Deleted)")
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(Theme.accent, in: Capsule())
                }
            }
            .padding(18)
        }
    }
}
