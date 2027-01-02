import SwiftUI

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
                    Text("RuangKu V1.3 · Scan lokal terakhir: \(DateFormatHelper.string(date))")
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
