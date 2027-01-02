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
        Group {
            switch selectedTab {
            case .report:
                ReportView(onJumpToFilter: { newFilter in
                    scrollFilter = newFilter
                    selectedTab = .scroll
                })
            case .swipe:
                SwipeReviewView(filter: $scrollFilter)
            case .scroll:
                ScrollListView(filter: $scrollFilter)
            case .history:
                HistoryView()
            }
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

                Text("Layar dijaga tetap menyala agar upload file besar tidak terputus oleh iOS.")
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

// MARK: - Report View + Preset & Custom Settings

private enum CustomMediaTab: String, CaseIterable, Identifiable {
    case videos = "Videos"
    case photos = "Photos"
    case livePhotos = "Live Photos"
    var id: String { rawValue }
}

struct ReportView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    let onJumpToFilter: (MediaFilterState) -> Void

    @State private var customTab: CustomMediaTab = .videos
    @State private var showSettings: Bool = false

    var body: some View {
        let summary = library.summary

        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                HStack {
                    Text("Report")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        library.startScan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Theme.card, in: Circle())
                            .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                    }
                    .disabled(library.isScanning)

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Theme.accent)
                            .frame(width: 38, height: 38)
                            .background(Theme.card, in: Circle())
                            .overlay(Circle().stroke(Theme.accent.opacity(0.4), lineWidth: 1))
                    }
                }
                .padding(.top, 8)

                // Preset Selector
                HStack(spacing: 4) {
                    ForEach(CompressionPreset.allCases) { preset in
                        let active = library.settings.preset == preset
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                library.settings.preset = preset
                            }
                        } label: {
                            VStack(spacing: 1) {
                                Text(preset.title)
                                    .font(.caption.weight(.semibold))
                                if let sub = preset.subtitle {
                                    Text(sub)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(active ? Theme.savings : Theme.savings.opacity(0.8))
                                }
                            }
                            .foregroundColor(active ? .white : .white.opacity(0.7))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(active ? Theme.cardElevated : Color.clear, in: Capsule())
                        }
                    }
                }
                .padding(4)
                .background(Theme.card, in: Capsule())
                .overlay(Capsule().stroke(Theme.border, lineWidth: 1))

                if library.settings.preset == .custom {
                    customSettingsCard
                }

                // Hero Card with Arc Gauge
                VStack(spacing: 14) {
                    StorageArcGauge(summary: summary)
                        .frame(height: 155)
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 2) {
                                Text("Total Galeri Lokal")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.65))
                                Text(SizeFormat.string(summary.totalBytes))
                                    .font(.system(size: 32, weight: .bold))
                                    .foregroundColor(.white)
                                Text("\(summary.totalCount) item")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(Theme.savings)
                            }
                            .padding(.bottom, 6)
                        }

                    Divider().background(Theme.border)

                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Sisa Ruang iPhone")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.6))
                            Text(SizeFormat.string(library.deviceFreeBytes))
                                .font(.headline)
                                .foregroundColor(library.deviceFreeBytes < 5_000_000_000 ? Theme.danger : .white)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text("Kapasitas Total")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.6))
                            Text(SizeFormat.string(library.deviceTotalBytes))
                                .font(.headline)
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }

                    legendRow
                }
                .padding(18)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )

                // H.264 highlight card
                if summary.h264VideoCount > 0 {
                    Button {
                        var f = MediaFilterState()
                        f.category = .video
                        f.codec = .h264
                        onJumpToFilter(f)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(Theme.savings)
                                .frame(width: 42, height: 42)
                                .background(Theme.savings.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(summary.h264VideoCount) Video H.264 Siap Dikompres")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Text("\(SizeFormat.string(summary.h264VideoBytes)) · paling hemat ke HEVC")
                                    .font(.caption)
                                    .foregroundColor(Theme.savings)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white.opacity(0.4))
                        }
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Theme.savings.opacity(0.32), lineWidth: 1)
                        )
                    }
                }

                // Quick Jump Cards
                VStack(spacing: 10) {
                    Text("Kategori Cepat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        categoryCard(title: "Video", count: summary.videoCount, size: summary.videoBytes, color: Theme.videoColor, icon: "video.fill", target: .video)
                        categoryCard(title: "Foto Biasa", count: summary.regularPhotoCount, size: summary.regularPhotoBytes, color: Theme.photoColor, icon: "photo.fill", target: .photo)
                        categoryCard(title: "Live Photos", count: summary.livePhotoCount, size: summary.livePhotoBytes, color: Theme.liveColor, icon: "livephoto", target: .livePhoto)
                        categoryCard(title: "Screenshot", count: summary.screenshotCount, size: summary.screenshotBytes, color: Theme.screenshotColor, icon: "camera.viewfinder", target: .screenshot)
                    }
                }

                if let date = library.lastScanDate {
                    Text("RuangKu V1.2.1 · Scan lokal terakhir: \(DateFormatHelper.string(date))")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.45))
                        .padding(.top, 4)
                }

                Spacer().frame(height: 16)
            }
            .padding(.horizontal, 16)
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheetView()
                .environmentObject(library)
                .environmentObject(drive)
        }
    }

    private var customSettingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Custom settings")
                .font(.headline.weight(.bold))
                .foregroundColor(.white)

            Picker("Type", selection: $customTab) {
                ForEach(CustomMediaTab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)

            switch customTab {
            case .videos:
                menuRow(label: "Resolution", current: library.settings.videoResolution.title) {
                    ForEach(TargetVideoResolution.allCases) { opt in
                        Button(opt.title) { library.settings.videoResolution = opt }
                    }
                }
                menuRow(label: "Frame rate", current: library.settings.videoFrameRate.title) {
                    ForEach(TargetFrameRate.allCases) { opt in
                        Button(opt.title) { library.settings.videoFrameRate = opt }
                    }
                }
                menuRow(label: "Format", current: library.settings.videoCodec.title) {
                    ForEach(TargetVideoCodec.allCases) { opt in
                        Button(opt.title) { library.settings.videoCodec = opt }
                    }
                }
                menuRow(label: "Video quality", current: library.settings.videoQuality.title) {
                    ForEach(TargetQuality.allCases) { opt in
                        Button(opt.title) { library.settings.videoQuality = opt }
                    }
                }
                if library.settings.isAllVideoKeepOriginal {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(Theme.screenshotColor)
                        Text("Semua opsi video diset Keep original, jadi video tidak diubah & otomatis dilewati. Ubah Format ke HEVC atau Quality ke High supaya ukuran bisa turun.")
                            .font(.caption)
                            .foregroundColor(Theme.screenshotColor)
                    }
                    .padding(10)
                    .background(Theme.screenshotColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

            case .photos:
                menuRow(label: "Format", current: library.settings.photoCodec.title) {
                    ForEach(TargetPhotoCodec.allCases) { opt in
                        Button(opt.title) { library.settings.photoCodec = opt }
                    }
                }
                menuRow(label: "Photo quality", current: library.settings.photoQuality.title) {
                    ForEach(TargetQuality.allCases) { opt in
                        Button(opt.title) { library.settings.photoQuality = opt }
                    }
                }
                if library.settings.isAllPhotoKeepOriginal {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(Theme.screenshotColor)
                        Text("Semua opsi foto diset Keep original, jadi foto tidak diubah & otomatis dilewati. Ubah Format ke HEIC atau Quality ke High supaya ukuran bisa turun.")
                            .font(.caption)
                            .foregroundColor(Theme.screenshotColor)
                    }
                    .padding(10)
                    .background(Theme.screenshotColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

            case .livePhotos:
                HStack(spacing: 10) {
                    Image(systemName: "livephoto")
                        .font(.title3)
                        .foregroundColor(Theme.liveColor)
                    Text("Kompresi Live Photo disiapkan di V2 agar animasi geraknya tetap utuh. Untuk upload ke Google Drive, Live Photo sudah didukung 100% original (foto + klip 3 detiknya).")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Theme.accent.opacity(0.3), lineWidth: 1)
        )
    }

    private func menuRow<Content: View>(label: String, current: String, @ViewBuilder options: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption)
                .foregroundColor(.white.opacity(0.65))
            Menu {
                options()
            } label: {
                HStack {
                    Text(current)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white.opacity(0.65))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
            }
        }
    }

    private var legendRow: some View {
        HStack(spacing: 12) {
            legendDot(color: Theme.videoColor, label: "Video")
            legendDot(color: Theme.photoColor, label: "Foto")
            legendDot(color: Theme.liveColor, label: "Live")
            legendDot(color: Theme.screenshotColor, label: "SS")
        }
        .frame(maxWidth: .infinity)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.72))
        }
    }

    private func categoryCard(
        title: String,
        count: Int,
        size: Int64,
        color: Color,
        icon: String,
        target: MediaCategory
    ) -> some View {
        Button {
            var f = MediaFilterState()
            f.category = target
            onJumpToFilter(f)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(color)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white.opacity(0.35))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                Text(SizeFormat.string(size))
                    .font(.headline)
                    .foregroundColor(color)
                Text("\(count) item")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.6))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
        }
    }
}

struct StorageArcGauge: View {
    let summary: LibrarySummary

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let lineWidth: CGFloat = 18
            let radius = max(10, min(w / 2 - lineWidth, geo.size.height - lineWidth / 2))
            let center = CGPoint(x: w / 2, y: geo.size.height - 6)
            let total = max(Double(summary.totalBytes), 1)

            let segments: [(Double, Color)] = [
                (Double(summary.videoBytes) / total, Theme.videoColor),
                (Double(summary.regularPhotoBytes) / total, Theme.photoColor),
                (Double(summary.livePhotoBytes) / total, Theme.liveColor),
                (Double(summary.screenshotBytes) / total, Theme.screenshotColor)
            ]

            ZStack {
                Path { path in
                    path.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .degrees(180),
                        endAngle: .degrees(360),
                        clockwise: false
                    )
                }
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))

                ForEach(Array(buildArcs(segments: segments).enumerated()), id: \.offset) { _, arc in
                    Path { path in
                        path.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(arc.start),
                            endAngle: .degrees(arc.end),
                            clockwise: false
                        )
                    }
                    .stroke(arc.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                }
            }
        }
    }

    private func buildArcs(segments: [(Double, Color)]) -> [(start: Double, end: Double, color: Color)] {
        var result: [(Double, Double, Color)] = []
        var cursor = 180.0
        for (fraction, color) in segments {
            let sweep = fraction * 180.0
            if sweep >= 1.5 {
                result.append((cursor, cursor + sweep, color))
            }
            cursor += sweep
        }
        return result
    }
}

// MARK: - Scroll List View (Multi-Select Compress, Delete, & Drive Upload)

struct ScrollListView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager
    @Binding var filter: MediaFilterState

    @State private var sortOrder: SortOrder = .largest
    @State private var searchText: String = ""
    @State private var showFiltersSheet: Bool = false
    @State private var previewItem: MediaItem?
    @State private var isSelecting: Bool = false
    @State private var selectedIDs: Set<String> = []
    @State private var showDeleteConfirm: Bool = false
    @State private var isDeleting: Bool = false
    @State private var deleteError: String?
    @State private var showUndoSheet: Bool = false

    @State private var showDrivePicker: Bool = false
    @State private var duplicateConfirmData: (folder: DriveFolder, items: [MediaItem], dupCount: Int)?

    private var computedResult: (visible: [MediaItem], hiddenCount: Int) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var visible: [MediaItem] = []
        var hiddenCount = 0

        for item in library.items {
            guard item.matches(filter) else { continue }
            if !query.isEmpty {
                let matchesQuery = item.filename.lowercased().contains(query)
                    || item.formattedDate.lowercased().contains(query)
                    || item.resolutionLabel.lowercased().contains(query)
                    || (item.codec?.lowercased().contains(query) ?? false)
                if !matchesQuery { continue }
            }
            if library.isHiddenFromReviewLists(item.id) {
                hiddenCount += 1
                continue
            }
            visible.append(item)
        }

        switch sortOrder {
        case .largest:
            visible.sort { $0.fileSize > $1.fileSize }
        case .smallest:
            visible.sort { $0.fileSize < $1.fileSize }
        case .newest:
            visible.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        case .oldest:
            visible.sort { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
        }
        return (visible, hiddenCount)
    }

    var body: some View {
        let res = computedResult
        let displayed = res.visible
        let hiddenCount = res.hiddenCount
        let totalDisplayedBytes = displayed.reduce(Int64(0)) { $0 + $1.fileSize }
        let chosen = library.items.filter { selectedIDs.contains($0.id) }
        let chosenBytes = chosen.reduce(Int64(0)) { $0 + $1.fileSize }

        ZStack(alignment: .bottom) {
            VStack(spacing: 11) {
                HStack(spacing: 10) {
                    if !library.recentlyDeletedBatch.isEmpty {
                        Button {
                            showUndoSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("Undo")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Theme.cardElevated, in: Capsule())
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scroll")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(.white)
                        Text(
                            hiddenCount > 0
                            ? "\(displayed.count) item · \(SizeFormat.string(totalDisplayedBytes)) · \(hiddenCount) disembunyikan"
                            : "\(displayed.count) item · \(SizeFormat.string(totalDisplayedBytes))"
                        )
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        library.startScan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Theme.card, in: Circle())
                            .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                    }
                    .disabled(library.isScanning)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.white.opacity(0.45))
                    TextField("Cari nama file, tanggal, H.264, 4K...", text: $searchText)
                        .foregroundColor(.white)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.white.opacity(0.45))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 1))
                .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    Button {
                        showFiltersSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal.decrease")
                            Text(filter.activeFilterCount > 0 ? "Filters (\(filter.activeFilterCount))" : "Filters")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(filter.activeFilterCount > 0 ? Theme.accent : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: filter.activeFilterCount > 0 ? 0 : 1))
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isSelecting.toggle()
                            if !isSelecting {
                                selectedIDs.removeAll()
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isSelecting ? "xmark.circle" : "checkmark.circle")
                            Text(isSelecting ? "Batal" : "Select")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(isSelecting ? Theme.cardElevated : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                    }

                    Menu {
                        Button("Pilih 10 teratas") { selectTop(10, from: displayed) }
                        Button("Pilih 50 teratas") { selectTop(50, from: displayed) }
                        Button("Pilih 100 teratas") { selectTop(100, from: displayed) }
                        Button("Pilih 500 teratas") { selectTop(500, from: displayed) }
                        Divider()
                        Button("Pilih semua (\(displayed.count))") { selectTop(displayed.count, from: displayed) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checklist")
                            Text("Select top")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                    }

                    Spacer()
                }
                .padding(.horizontal, 16)

                Picker("Urutkan", selection: $sortOrder) {
                    ForEach(SortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if displayed.isEmpty {
                    Spacer()
                    Text(library.isScanning ? "Sedang memindai galeri..." : "Tidak ada item yang cocok.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.6))
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(displayed) { item in
                                let isChosen = selectedIDs.contains(item.id)
                                Button {
                                    if isSelecting {
                                        if isChosen {
                                            selectedIDs.remove(item.id)
                                        } else {
                                            selectedIDs.insert(item.id)
                                        }
                                    } else {
                                        previewItem = item
                                    }
                                } label: {
                                    MediaRowCard(
                                        item: item,
                                        settings: library.settings,
                                        isSelecting: isSelecting,
                                        isSelected: isChosen
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, isSelecting && !selectedIDs.isEmpty ? 94 : 18)
                    }
                }
            }

            if isSelecting && !selectedIDs.isEmpty {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(chosen.count) dipilih")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                        Text(SizeFormat.string(chosenBytes))
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.75))
                    }
                    Spacer()

                    Button {
                        showDrivePicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "icloud.and.arrow.up.fill")
                            Text("Drive")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .background(Theme.savings.opacity(0.85), in: Capsule())
                    }

                    Button {
                        library.enqueueCompression(chosen)
                        selectedIDs.removeAll()
                        isSelecting = false
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                            Text("Kompres")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .background(Theme.accent, in: Capsule())
                    }

                    Button {
                        showDeleteConfirm = true
                    } label: {
                        HStack(spacing: 4) {
                            if isDeleting {
                                ProgressView().tint(.white).scaleEffect(0.75)
                            } else {
                                Image(systemName: "trash.fill")
                            }
                            Text("Hapus")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .background(Theme.danger, in: Capsule())
                    }
                    .disabled(isDeleting)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
        .sheet(isPresented: $showFiltersSheet) {
            FiltersSheetView(filter: $filter)
                .environmentObject(library)
        }
        .sheet(isPresented: $showDrivePicker) {
            DriveFolderPickerView(
                itemCount: chosen.count,
                totalBytes: chosenBytes,
                isCompressedCopy: false
            ) { folder in
                let dupCount = chosen.filter {
                    drive.alreadyUploaded(localAssetID: $0.id, folderID: folder.id)
                }.count
                if dupCount > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        duplicateConfirmData = (folder, chosen, dupCount)
                    }
                } else {
                    enqueueDriveBatch(items: chosen, to: folder)
                }
            }
            .environmentObject(drive)
        }
        .fullScreenCover(item: $previewItem) { item in
            MediaDetailView(item: item)
                .environmentObject(library)
                .environmentObject(drive)
                .environmentObject(driveQueue)
        }
        .sheet(isPresented: $showUndoSheet) {
            UndoBatchSheet(items: library.recentlyDeletedBatch)
        }
        .alert(
            "Ada File yang Sudah Di-upload",
            isPresented: Binding(
                get: { duplicateConfirmData != nil },
                set: { if !$0 { duplicateConfirmData = nil } }
            )
        ) {
            Button("Batal", role: .cancel) { duplicateConfirmData = nil }
            Button("Lewati yang Sudah Ada") {
                if let data = duplicateConfirmData {
                    duplicateConfirmData = nil
                    let fresh = data.items.filter { !drive.alreadyUploaded(localAssetID: $0.id, folderID: data.folder.id) }
                    if !fresh.isEmpty {
                        enqueueDriveBatch(items: fresh, to: data.folder)
                    }
                }
            }
            Button("Tetap Upload Semua") {
                if let data = duplicateConfirmData {
                    duplicateConfirmData = nil
                    enqueueDriveBatch(items: data.items, to: data.folder)
                }
            }
        } message: {
            if let data = duplicateConfirmData {
                Text("\(data.dupCount) dari \(data.items.count) file sudah pernah di-upload ke folder \"\(data.folder.name)\".")
            }
        }
        .alert("Hapus \(chosen.count) item?", isPresented: $showDeleteConfirm) {
            Button("Batal", role: .cancel) {}
            Button("Hapus ke Recently Deleted", role: .destructive) {
                Task {
                    isDeleting = true
                    let result = await library.deleteItems(chosen)
                    isDeleting = false
                    if result.success {
                        drive.markLocalDeleted(forAssetIDs: Set(chosen.map { $0.id }))
                        selectedIDs.removeAll()
                        isSelecting = false
                    } else if let err = result.errorMessage {
                        deleteError = err
                    }
                }
            }
        } message: {
            Text("Total \(SizeFormat.string(chosenBytes)) akan dipindahkan ke Recently Deleted (masih aman 30 hari di Apple Photos).")
        }
        .alert("Gagal Menghapus", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func selectTop(_ count: Int, from displayed: [MediaItem]) {
        isSelecting = true
        selectedIDs = Set(displayed.prefix(count).map { $0.id })
    }

    private func enqueueDriveBatch(items: [MediaItem], to folder: DriveFolder) {
        let targets = items.map {
            DriveUploadTarget(
                localAssetID: $0.id,
                filename: $0.filename,
                expectedSizeBytes: $0.fileSize,
                isVideo: $0.isVideo,
                isLivePhoto: $0.isLivePhoto,
                isCompressedCopy: false
            )
        }
        driveQueue.enqueue(
            targets: targets,
            folder: folder,
            driveService: drive
        ) { deletedIDs in
            library.markAssetsDeletedExternally(deletedIDs)
        }
        selectedIDs.removeAll()
        isSelecting = false
    }
}

// MARK: - History View (Kompresi + Upload Hasil Kompresi + Riwayat Google Drive)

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

                if !deletableInfo.assetIDs.isEmpty {
                    HStack(spacing: 8) {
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

                        Spacer()
                    }
                    .padding(.horizontal, 16)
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

struct MediaRowCard: View {
    let item: MediaItem
    let settings: CompressionSettings
    let isSelecting: Bool
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundColor(isSelected ? Theme.accent : .white.opacity(0.35))
            }

            AssetThumbnailView(
                assetID: item.id,
                isVideo: item.isVideo,
                isLivePhoto: item.isLivePhoto
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(item.filename)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(item.formattedDate)
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.6))
                    if let est = item.estimatedSavingsBytes(using: settings), est > 0 {
                        Text("· Hemat ~\(SizeFormat.string(est))")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Theme.savings)
                            .lineLimit(1)
                    }
                }

                ChipFlowLayout(spacing: 5) {
                    infoPill(text: SizeFormat.string(item.fileSize), tint: Theme.accent.opacity(0.28), textColor: .white)
                    infoPill(text: item.resolutionLabel, tint: Color.white.opacity(0.08), textColor: .white.opacity(0.85))
                    if let fps = item.formattedFPS {
                        infoPill(text: fps, tint: Color.white.opacity(0.08), textColor: .white.opacity(0.85))
                    }
                    if let codec = item.codec {
                        infoPill(
                            text: codec,
                            tint: codec == "H.264" ? Theme.screenshotColor.opacity(0.24) : Color.white.opacity(0.08),
                            textColor: codec == "H.264" ? Theme.screenshotColor : .white.opacity(0.85)
                        )
                    }
                    if let duration = item.formattedDuration {
                        infoPill(text: duration, tint: Color.white.opacity(0.08), textColor: .white.opacity(0.85))
                    }
                    if item.isLivePhoto {
                        infoPill(text: "Live", tint: Theme.liveColor.opacity(0.25), textColor: Theme.liveColor)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .background(isSelected ? Theme.accent.opacity(0.14) : Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? Theme.accent.opacity(0.6) : Theme.border, lineWidth: 1)
        )
    }

    private func infoPill(text: String, tint: Color, textColor: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(textColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint, in: Capsule())
    }
}
