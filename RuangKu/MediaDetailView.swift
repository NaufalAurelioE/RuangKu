import AVFoundation
import CoreMedia
import Photos
import SwiftUI
import UIKit

struct MediaDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager
    @Environment(\.dismiss) private var dismiss
    let item: MediaItem

    @State private var fullImage: UIImage?
    @State private var player: AVPlayer?
    @State private var isPlaying: Bool = false
    @State private var isMuted: Bool = false
    @State private var currentTime: Double = 0
    @State private var totalDuration: Double = 0
    @State private var isDraggingSlider: Bool = false
    @State private var isLoading: Bool = true
    @State private var showDeleteConfirm: Bool = false
    @State private var isDeleting: Bool = false
    @State private var errorMessage: String?

    @State private var showDrivePicker: Bool = false
    @State private var duplicateFolderCandidate: DriveFolder?

    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    private var targetCodecLabel: String {
        item.isVideo
            ? library.settings.resolvedVideoCodec(for: item).title
            : library.settings.resolvedPhotoCodec(for: item).title
    }

    private var isAllKeepOriginal: Bool {
        item.isVideo
            ? library.settings.isAllVideoKeepOriginal
            : library.settings.isAllPhotoKeepOriginal
    }

    private var compressDisabled: Bool {
        item.isLivePhoto || isAllKeepOriginal
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Group {
                if item.isVideo {
                    if let player = player {
                        ZoomableVideoView(player: player)
                            .ignoresSafeArea()
                    } else if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text("Video tidak bisa dimuat secara lokal.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
                    }
                } else {
                    if let fullImage = fullImage {
                        ZoomableImageView(image: fullImage)
                            .ignoresSafeArea()
                    } else if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text("Foto tidak bisa dimuat.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
            }

            VStack(spacing: 0) {
                HStack {
                    Button {
                        player?.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.6), in: Circle())
                    }
                    Spacer()
                    if item.isVideo && player != nil {
                        Button {
                            isMuted.toggle()
                            player?.isMuted = isMuted
                        } label: {
                            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .background(Color.black.opacity(0.6), in: Circle())
                        }
                    }
                    if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Theme.danger)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.6), in: Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                Spacer()

                VStack(alignment: .leading, spacing: 10) {
                    if item.isVideo, let player = player {
                        HStack(spacing: 10) {
                            Button {
                                if isPlaying {
                                    player.pause()
                                    isPlaying = false
                                } else {
                                    if totalDuration > 0 && currentTime >= totalDuration - 0.1 {
                                        player.seek(to: .zero)
                                    }
                                    player.play()
                                    isPlaying = true
                                }
                            } label: {
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Theme.accent, in: Circle())
                            }

                            Text(formatClock(currentTime))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.white.opacity(0.85))
                                .frame(width: 38, alignment: .trailing)

                            Slider(
                                value: Binding(
                                    get: { currentTime },
                                    set: { newVal in
                                        currentTime = newVal
                                        if !isDraggingSlider {
                                            player.seek(to: CMTime(seconds: newVal, preferredTimescale: 600))
                                        }
                                    }
                                ),
                                in: 0...max(totalDuration, 0.1),
                                onEditingChanged: { editing in
                                    isDraggingSlider = editing
                                    if !editing {
                                        player.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600))
                                    }
                                }
                            )
                            .tint(Theme.accent)

                            Text(formatClock(totalDuration))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.white.opacity(0.7))
                                .frame(width: 38, alignment: .leading)
                        }
                        .padding(.bottom, 2)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.filename)
                            .font(.headline.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(item.formattedDateTime)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.68))
                    }

                    ChipFlowLayout(spacing: 6) {
                        detailPill(SizeFormat.string(item.fileSize), tint: Theme.accent.opacity(0.32))
                        detailPill(item.resolutionLabel, tint: Color.white.opacity(0.12))
                        if let fps = item.formattedFPS {
                            detailPill(fps, tint: Color.white.opacity(0.12))
                        }
                        if let codec = item.codec {
                            detailPill(codec, tint: codec == "H.264" ? Theme.screenshotColor.opacity(0.28) : Color.white.opacity(0.12))
                        }
                        if let duration = item.formattedDuration {
                            detailPill(duration, tint: Color.white.opacity(0.12))
                        }
                        if item.isLivePhoto {
                            detailPill("Live Photo · Kompres di V2", tint: Theme.liveColor.opacity(0.28))
                        }
                    }

                    if !item.isLivePhoto {
                        if isAllKeepOriginal {
                            Text("Semua opsi diset Keep original — tidak ada yang diubah.")
                                .font(.caption)
                                .foregroundColor(Theme.screenshotColor)
                        } else if let est = item.estimatedSavingsBytes(using: library.settings) {
                            if est > 0 {
                                Text("Estimasi hemat: ~\(SizeFormat.string(est)) (ke \(targetCodecLabel))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(Theme.savings)
                            } else {
                                Text("Perkiraan sudah optimal dengan preset saat ini.")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.55))
                            }
                        }
                    }

                    let albumNames = library.albumNames(for: item)
                    if !albumNames.isEmpty {
                        Text("Album: \(albumNames.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                            .lineLimit(2)
                    }

                    if let errorMessage = errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(Theme.danger)
                    }

                    HStack(spacing: 8) {
                        Button {
                            showDeleteConfirm = true
                        } label: {
                            HStack(spacing: 5) {
                                if isDeleting {
                                    ProgressView().tint(.white).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "trash.fill")
                                }
                                Text("Hapus")
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(isDeleting)

                        Button {
                            player?.pause()
                            library.enqueueCompression([item])
                            dismiss()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                Text(item.isLivePhoto ? "Skip V2" : (isAllKeepOriginal ? "Orig" : "Kompres"))
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(
                                compressDisabled ? Theme.cardElevated : Theme.accent,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                        }
                        .disabled(compressDisabled)

                        Button {
                            player?.pause()
                            showDrivePicker = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "icloud.and.arrow.up.fill")
                                Text("Drive")
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.savings.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding(16)
                .background(Theme.card.opacity(0.95), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .onAppear(perform: loadMedia)
        .onDisappear {
            player?.pause()
            player = nil
        }
        .onReceive(timer) { _ in
            guard let player = player, !isDraggingSlider else { return }
            let t = CMTimeGetSeconds(player.currentTime())
            if t.isFinite { currentTime = max(0, t) }
            if let dur = player.currentItem?.duration {
                let d = CMTimeGetSeconds(dur)
                if d.isFinite && d > 0 { totalDuration = d }
            }
            isPlaying = player.timeControlStatus == .playing
        }
        .sheet(isPresented: $showDrivePicker) {
            DriveFolderPickerView(
                itemCount: 1,
                totalBytes: item.fileSize,
                isCompressedCopy: false
            ) { folder in
                if drive.alreadyUploaded(localAssetID: item.id, folderID: folder.id) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        duplicateFolderCandidate = folder
                    }
                } else {
                    startDriveUpload(to: folder)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        dismiss()
                    }
                }
            }
            .environmentObject(drive)
        }
        .alert(
            "Sudah Pernah Di-upload",
            isPresented: Binding(
                get: { duplicateFolderCandidate != nil },
                set: { if !$0 { duplicateFolderCandidate = nil } }
            )
        ) {
            Button("Batal", role: .cancel) {
                duplicateFolderCandidate = nil
            }
            Button("Tetap Upload") {
                if let folder = duplicateFolderCandidate {
                    duplicateFolderCandidate = nil
                    startDriveUpload(to: folder)
                    dismiss()
                }
            }
        } message: {
            Text("\(item.filename) sudah pernah di-upload ke folder \"\(duplicateFolderCandidate?.name ?? "")\". Tetap upload salinan baru?")
        }
        .alert("Hapus item ini?", isPresented: $showDeleteConfirm) {
            Button("Batal", role: .cancel) {}
            Button("Hapus ke Recently Deleted", role: .destructive) {
                Task {
                    isDeleting = true
                    let result = await library.deleteItems([item])
                    isDeleting = false
                    if result.success {
                        player?.pause()
                        dismiss()
                    } else if let msg = result.errorMessage {
                        errorMessage = msg
                    }
                }
            }
        } message: {
            Text("\(item.filename) (\(SizeFormat.string(item.fileSize))) akan dipindahkan ke Recently Deleted di Apple Photos (aman selama 30 hari).")
        }
    }

    private func startDriveUpload(to folder: DriveFolder) {
        let target = DriveUploadTarget(
            localAssetID: item.id,
            filename: item.filename,
            expectedSizeBytes: item.fileSize,
            isVideo: item.isVideo,
            isLivePhoto: item.isLivePhoto,
            isCompressedCopy: false
        )
        driveQueue.enqueue(
            targets: [target],
            folder: folder,
            driveService: drive
        ) { deletedIDs in
            library.markAssetsDeletedExternally(deletedIDs)
        }
    }

    private func detailPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint, in: Capsule())
    }

    private func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func loadMedia() {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil)
        guard let asset = fetch.firstObject else {
            isLoading = false
            return
        }

        if item.isVideo {
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { playerItem, _ in
                DispatchQueue.main.async {
                    self.isLoading = false
                    if let playerItem = playerItem {
                        let avPlayer = AVPlayer(playerItem: playerItem)
                        self.player = avPlayer
                        self.totalDuration = item.duration
                        avPlayer.play()
                        self.isPlaying = true
                    }
                }
            }
        } else {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .none
            let target = CGSize(width: 2400, height: 2400)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: target,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                DispatchQueue.main.async {
                    self.isLoading = false
                    if let image = image {
                        self.fullImage = image
                    }
                }
            }
        }
    }
}
