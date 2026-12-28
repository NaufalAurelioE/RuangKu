import Photos
import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var selectedTab: AppTab = .report
    @State private var scrollFilter: MediaCategory = .all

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
    }

    private var mainInterface: some View {
        Group {
            switch selectedTab {
            case .report:
                ReportView(onJumpToScroll: { category in
                    scrollFilter = category
                    selectedTab = .scroll
                })
            case .swipe:
                PlaceholderTabView(
                    icon: "rectangle.stack.fill",
                    title: "Swipe Review",
                    subtitle: "Akan hadir di Milestone 4: geser cepat untuk Hapus, Kompres, atau Lewati."
                )
            case .scroll:
                ScrollListView(selectedCategory: $scrollFilter)
            case .history:
                PlaceholderTabView(
                    icon: "clock.arrow.circlepath",
                    title: "History & Cek Kualitas",
                    subtitle: "Akan hadir di Milestone 4: riwayat penghematan dan perbandingan Asli vs Hasil Kompresi."
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if library.isScanning {
                    ScanningBannerView()
                        .padding(.horizontal, 16)
                }
                CustomTabBar(selectedTab: $selectedTab)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }
        }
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

                Text("Kelola penyimpanan foto & video langsung di iPhone kamu. 100% lokal, tanpa upload, tanpa iklan.")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            VStack(alignment: .leading, spacing: 12) {
                featureRow(icon: "magnifyingglass", text: "Scan & urutkan dari ukuran terbesar")
                featureRow(icon: "lock.shield.fill", text: "Semua proses terjadi lokal di HP")
                featureRow(icon: "checkmark.seal.fill", text: "Metadata foto & video tetap aman")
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
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView()
                    .tint(Theme.accent)
                    .scaleEffect(0.8)
                Text("Memindai galeri...")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                Spacer()
                Text("\(library.scannedCount) / \(library.totalToScan)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white.opacity(0.75))
            }
            ProgressView(value: library.scanProgress)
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

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AppTab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    selectedTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 17, weight: .semibold))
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

struct ReportView: View {
    @EnvironmentObject private var library: LibraryStore
    let onJumpToScroll: (MediaCategory) -> Void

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
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(Theme.card, in: Circle())
                            .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                    }
                    .disabled(library.isScanning)
                }
                .padding(.top, 8)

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
                                .foregroundColor(.white)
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

                // Quick Jump Cards
                VStack(spacing: 10) {
                    Text("Kategori Cepat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        categoryCard(
                            title: "Video",
                            count: summary.videoCount,
                            size: summary.videoBytes,
                            color: Theme.videoColor,
                            icon: "video.fill",
                            target: .video
                        )
                        categoryCard(
                            title: "Foto Biasa",
                            count: summary.regularPhotoCount,
                            size: summary.regularPhotoBytes,
                            color: Theme.photoColor,
                            icon: "photo.fill",
                            target: .photo
                        )
                        categoryCard(
                            title: "Live Photos",
                            count: summary.livePhotoCount,
                            size: summary.livePhotoBytes,
                            color: Theme.liveColor,
                            icon: "livephoto",
                            target: .livePhoto
                        )
                        categoryCard(
                            title: "Screenshot",
                            count: summary.screenshotCount,
                            size: summary.screenshotBytes,
                            color: Theme.screenshotColor,
                            icon: "camera.viewfinder",
                            target: .screenshot
                        )
                    }
                }

                if let date = library.lastScanDate {
                    Text("Milestone 1 · Scan lokal terakhir: \(DateFormatHelper.string(date))")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.45))
                        .padding(.top, 4)
                }

                Spacer().frame(height: 16)
            }
            .padding(.horizontal, 16)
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
            onJumpToScroll(target)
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
                .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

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

struct ScrollListView: View {
    @EnvironmentObject private var library: LibraryStore
    @Binding var selectedCategory: MediaCategory
    @State private var sortOrder: SortOrder = .largest
    @State private var searchText: String = ""

    private var filteredItems: [MediaItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = library.items.filter { item in
            guard item.matches(selectedCategory) else { return false }
            if query.isEmpty { return true }
            return item.filename.lowercased().contains(query)
                || item.formattedDate.lowercased().contains(query)
                || item.resolutionLabel.lowercased().contains(query)
        }
        switch sortOrder {
        case .largest:
            return filtered.sorted { $0.fileSize > $1.fileSize }
        case .smallest:
            return filtered.sorted { $0.fileSize < $1.fileSize }
        case .newest:
            return filtered.sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        case .oldest:
            return filtered.sorted { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
        }
    }

    var body: some View {
        let displayed = filteredItems
        let totalDisplayedBytes = displayed.reduce(Int64(0)) { $0 + $1.fileSize }

        VStack(spacing: 12) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scroll")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(.white)
                    Text("\(displayed.count) item · \(SizeFormat.string(totalDisplayedBytes))")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                }
                Spacer()
                Button {
                    library.startScan()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Theme.card, in: Circle())
                        .overlay(Circle().stroke(Theme.border, lineWidth: 1))
                }
                .disabled(library.isScanning)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            // Search bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.45))
                TextField("Cari nama file, tanggal, atau 4K...", text: $searchText)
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

            // Category chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MediaCategory.allCases) { category in
                        let active = selectedCategory == category
                        Button {
                            selectedCategory = category
                        } label: {
                            Text(category.title)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(active ? .white : .white.opacity(0.75))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(active ? Theme.accent : Theme.card, in: Capsule())
                                .overlay(Capsule().stroke(Theme.border, lineWidth: active ? 0 : 1))
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            // Sort Picker
            Picker("Urutkan", selection: $sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            // Items List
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
                            MediaRowCard(item: item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
        }
    }
}

struct MediaRowCard: View {
    let item: MediaItem

    var body: some View {
        HStack(spacing: 12) {
            AssetThumbnailView(
                assetID: item.id,
                isVideo: item.isVideo,
                isLivePhoto: item.isLivePhoto
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(item.filename)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(item.formattedDate)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.6))

                HStack(spacing: 6) {
                    infoPill(text: SizeFormat.string(item.fileSize), tint: Theme.accent.opacity(0.28), textColor: .white)
                    infoPill(text: item.resolutionLabel, tint: Color.white.opacity(0.08), textColor: .white.opacity(0.85))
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
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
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

struct PlaceholderTabView: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 46))
                .foregroundColor(Theme.accent.opacity(0.7))
            Text(title)
                .font(.title2.weight(.bold))
                .foregroundColor(.white)
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
        }
    }
}
