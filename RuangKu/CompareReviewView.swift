import AVFoundation
import CoreMedia
import Photos
import SwiftUI
import UIKit

private enum CompareMode: String, CaseIterable, Identifiable {
    case original = "Asli"
    case split = "Berdampingan"
    case compressed = "Kompres"
    var id: String { rawValue }
}

struct CompareReviewView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let record: CompressionRecord

    @State private var mode: CompareMode = .split
    @State private var originalImage: UIImage?
    @State private var compressedImage: UIImage?
    @State private var originalPlayer: AVPlayer?
    @State private var compressedPlayer: AVPlayer?
    @State private var isLoadingOriginal: Bool = true
    @State private var isLoadingCompressed: Bool = true
    @State private var originalMissing: Bool = false
    @State private var compressedMissing: Bool = false
    @State private var isPlaying: Bool = false
    @State private var currentTime: Double = 0
    @State private var totalDuration: Double = 0
    @State private var isDraggingSlider: Bool = false
    @State private var isBusy: Bool = false
    @State private var errorMessage: String?

    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Bar
                HStack {
                    Button {
                        stopPlayers()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 38, height: 38)
                            .background(Color.white.opacity(0.14), in: Circle())
                    }

                    Spacer()

                    Text("Cek Kualitas")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)

                    Spacer()
                    Spacer().frame(width: 38)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                // Compare Mode Picker
                Picker("Mode", selection: $mode) {
                    ForEach(CompareMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                // Media Comparison Area
                Group {
                    if record.isVideo {
                        videoCompareArea
                    } else {
                        photoCompareArea
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom Decision Panel
                VStack(alignment: .leading, spacing: 10) {
                    if record.isVideo && (originalPlayer != nil || compressedPlayer != nil) {
                        HStack(spacing: 10) {
                            Button(action: togglePlay) {
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Theme.accent, in: Circle())
                            }
                            Text(formatClock(currentTime))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.white.opacity(0.85))
                                .frame(width: 36, alignment: .trailing)
                            Slider(
                                value: Binding(
                                    get: { currentTime },
                                    set: { val in
                                        currentTime = val
                                        if !isDraggingSlider { seekBoth(to: val) }
                                    }
                                ),
                                in: 0...max(totalDuration, 0.1),
                                onEditingChanged: { editing in
                                    isDraggingSlider = editing
                                    if !editing { seekBoth(to: currentTime) }
                                }
                            )
                            .tint(Theme.accent)
                            Text(formatClock(totalDuration))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.white.opacity(0.7))
                                .frame(width: 36, alignment: .leading)
                        }
                    }

                    Text(record.filename)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    if let comp = record.compressedBytes {
                        HStack(spacing: 8) {
                            statBadge("Asli: \(SizeFormat.string(record.originalBytes))", color: .white.opacity(0.18))
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.55))
                            statBadge("Baru: \(SizeFormat.string(comp))", color: Theme.savings.opacity(0.28), textColor: Theme.savings)
                            Spacer()
                            Text("-\(record.savedPercent)%")
                                .font(.subheadline.weight(.black))
                                .foregroundColor(Theme.savings)
                        }
                    }

                    if originalMissing || compressedMissing {
                        Text(missingWarningText)
                            .font(.caption)
                            .foregroundColor(Theme.screenshotColor)
                    }

                    if let err = errorMessage {
                        Text(err).font(.caption).foregroundColor(Theme.danger)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task {
                                isBusy = true
                                let res = await library.rejectCompressedRecord(record)
                                isBusy = false
                                if res.success {
                                    stopPlayers()
                                    dismiss()
                                } else {
                                    errorMessage = res.errorMessage
                                }
                            }
                        } label: {
                            Text(compressedMissing ? "Tutup & Lewati" : "Buang Kompres")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Theme.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(isBusy)

                        Button {
                            Task {
                                isBusy = true
                                let res = await library.approveCompressedRecord(record)
                                isBusy = false
                                if res.success {
                                    stopPlayers()
                                    dismiss()
                                } else {
                                    errorMessage = res.errorMessage
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if isBusy { ProgressView().tint(.white).scaleEffect(0.8) }
                                Text(originalMissing ? "Tandai Selesai" : "Hapus Asli")
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.savings, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(isBusy)
                    }
                }
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.border, lineWidth: 1))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .onAppear(perform: loadBoth)
        .onDisappear(perform: stopPlayers)
        .onChange(of: mode) { _, _ in
            syncActivePlayers()
        }
        .onReceive(timer) { _ in
            guard !isDraggingSlider, isPlaying else { return }
            let leader = mode == .compressed
                ? (compressedPlayer ?? originalPlayer)
                : (originalPlayer ?? compressedPlayer)
            guard let p = leader else { return }
            let t = CMTimeGetSeconds(p.currentTime())
            if t.isFinite { currentTime = max(0, t) }
            if totalDuration > 0 && currentTime >= totalDuration - 0.12 {
                isPlaying = false
                originalPlayer?.pause()
                compressedPlayer?.pause()
            }
        }
    }

    private var missingWarningText: String {
        if originalMissing && compressedMissing {
            return "File asli dan hasil kompres sudah tidak ditemukan di Apple Photos."
        } else if originalMissing {
            return "File asli sudah tidak ada (kemungkinan sudah dihapus manual)."
        } else {
            return "File hasil kompres sudah tidak ada di Apple Photos."
        }
    }

    private var photoCompareArea: some View {
        Group {
            switch mode {
            case .original:
                photoSlot(image: originalImage, isLoading: isLoadingOriginal, isMissing: originalMissing, label: "File asli tidak ditemukan")
            case .compressed:
                photoSlot(image: compressedImage, isLoading: isLoadingCompressed, isMissing: compressedMissing, label: "File kompres tidak ditemukan")
            case .split:
                HStack(spacing: 2) {
                    VStack(spacing: 4) {
                        Text("ASLI")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.white.opacity(0.75))
                        photoSlot(image: originalImage, isLoading: isLoadingOriginal, isMissing: originalMissing, label: "Asli hilang")
                    }
                    Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1)
                    VStack(spacing: 4) {
                        Text("KOMPRES")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(Theme.savings)
                        photoSlot(image: compressedImage, isLoading: isLoadingCompressed, isMissing: compressedMissing, label: "Kompres hilang")
                    }
                }
            }
        }
    }

    private func photoSlot(image: UIImage?, isLoading: Bool, isMissing: Bool, label: String) -> some View {
        Group {
            if let img = image {
                ZoomableImageView(image: img)
            } else if isMissing {
                missingPlaceholder(label)
            } else if isLoading {
                VStack { Spacer(); ProgressView().tint(.white); Spacer() }
            } else {
                missingPlaceholder(label)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var videoCompareArea: some View {
        Group {
            switch mode {
            case .original:
                videoSlot(player: originalPlayer, isLoading: isLoadingOriginal, isMissing: originalMissing, label: "Video asli tidak ditemukan")
            case .compressed:
                videoSlot(player: compressedPlayer, isLoading: isLoadingCompressed, isMissing: compressedMissing, label: "Video kompres tidak ditemukan")
            case .split:
                VStack(spacing: 6) {
                    ZStack(alignment: .topLeading) {
                        videoSlot(player: originalPlayer, isLoading: isLoadingOriginal, isMissing: originalMissing, label: "Video asli hilang")
                        labelPill("ASLI", color: Color.black.opacity(0.65), textColor: .white)
                    }
                    ZStack(alignment: .topLeading) {
                        videoSlot(player: compressedPlayer, isLoading: isLoadingCompressed, isMissing: compressedMissing, label: "Video kompres hilang")
                        labelPill("KOMPRES", color: Color.black.opacity(0.65), textColor: Theme.savings)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }

    private func videoSlot(player: AVPlayer?, isLoading: Bool, isMissing: Bool, label: String) -> some View {
        Group {
            if let p = player {
                ZoomableVideoView(player: p)
            } else if isMissing {
                missingPlaceholder(label)
            } else if isLoading {
                VStack { Spacer(); ProgressView().tint(.white); Spacer() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.04))
            } else {
                missingPlaceholder(label)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func missingPlaceholder(_ text: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundColor(Theme.screenshotColor)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundColor(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.04))
    }

    private func labelPill(_ text: String, color: Color, textColor: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.black))
            .foregroundColor(textColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color, in: Capsule())
            .padding(8)
    }

    private func statBadge(_ text: String, color: Color, textColor: Color = .white) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundColor(textColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color, in: Capsule())
    }

    private func formatClock(_ s: Double) -> String {
        let total = max(0, Int(s.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func loadBoth() {
        if record.isVideo {
            loadVideo(id: record.originalID) { p in
                isLoadingOriginal = false
                if let p = p {
                    originalPlayer = p
                    p.isMuted = (mode == .compressed)
                    readDuration(from: p)
                } else {
                    originalMissing = true
                }
            }
            if let newID = record.newID {
                loadVideo(id: newID) { p in
                    isLoadingCompressed = false
                    if let p = p {
                        compressedPlayer = p
                        p.isMuted = (mode != .compressed)
                        if totalDuration <= 0 { readDuration(from: p) }
                    } else {
                        compressedMissing = true
                    }
                }
            } else {
                isLoadingCompressed = false
                compressedMissing = true
            }
        } else {
            loadPhoto(id: record.originalID) { img in
                isLoadingOriginal = false
                if let img = img {
                    originalImage = img
                } else {
                    originalMissing = true
                }
            }
            if let newID = record.newID {
                loadPhoto(id: newID) { img in
                    isLoadingCompressed = false
                    if let img = img {
                        compressedImage = img
                    } else {
                        compressedMissing = true
                    }
                }
            } else {
                isLoadingCompressed = false
                compressedMissing = true
            }
        }
    }

    private func readDuration(from player: AVPlayer) {
        guard let asset = player.currentItem?.asset else { return }
        Task {
            if let dur = try? await asset.load(.duration) {
                let d = CMTimeGetSeconds(dur)
                if d.isFinite && d > 0 {
                    await MainActor.run {
                        self.totalDuration = d
                    }
                }
            }
        }
    }

    private func loadPhoto(id: String, done: @escaping (UIImage?) -> Void) {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetched.firstObject else {
            done(nil)
            return
        }
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = false
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .none
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 2200, height: 2200),
            contentMode: .aspectFit,
            options: opts
        ) { img, _ in
            DispatchQueue.main.async { done(img) }
        }
    }

    private func loadVideo(id: String, done: @escaping (AVPlayer?) -> Void) {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetched.firstObject else {
            done(nil)
            return
        }
        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = false
        opts.deliveryMode = .highQualityFormat
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: opts) { item, _ in
            DispatchQueue.main.async {
                if let item = item {
                    done(AVPlayer(playerItem: item))
                } else {
                    done(nil)
                }
            }
        }
    }

    private func togglePlay() {
        isPlaying.toggle()
        if isPlaying {
            if totalDuration > 0 && currentTime >= totalDuration - 0.12 {
                seekBoth(to: 0)
                currentTime = 0
            }
            syncActivePlayers()
        } else {
            originalPlayer?.pause()
            compressedPlayer?.pause()
        }
    }

    private func syncActivePlayers() {
        let targetTime = CMTime(seconds: currentTime, preferredTimescale: 600)
        originalPlayer?.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        compressedPlayer?.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero)
        if originalPlayer != nil && compressedPlayer != nil {
            originalPlayer?.isMuted = (mode == .compressed)
            compressedPlayer?.isMuted = (mode != .compressed)
        } else {
            originalPlayer?.isMuted = false
            compressedPlayer?.isMuted = false
        }
        if isPlaying {
            originalPlayer?.play()
            compressedPlayer?.play()
        }
    }

    private func seekBoth(to seconds: Double) {
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        originalPlayer?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        compressedPlayer?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func stopPlayers() {
        isPlaying = false
        originalPlayer?.pause()
        compressedPlayer?.pause()
        originalPlayer = nil
        compressedPlayer = nil
    }
}
