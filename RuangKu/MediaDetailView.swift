import AVKit
import Photos
import SwiftUI
import UIKit

struct MediaDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let item: MediaItem

    @State private var fullImage: UIImage?
    @State private var player: AVPlayer?
    @State private var isLoading: Bool = true
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var showDeleteConfirm: Bool = false
    @State private var isDeleting: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Media Area
            VStack {
                if item.isVideo {
                    if let player = player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea(edges: .horizontal)
                    } else if isLoading {
                        Spacer()
                        ProgressView().tint(.white)
                        Spacer()
                    } else {
                        Spacer()
                        Text("Video tidak bisa dimuat secara lokal.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
                        Spacer()
                    }
                } else {
                    if let fullImage = fullImage {
                        Image(uiImage: fullImage)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(zoomScale)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        zoomScale = min(max(lastZoomScale * value, 1.0), 4.0)
                                    }
                                    .onEnded { _ in
                                        lastZoomScale = zoomScale
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(response: 0.28)) {
                                    if zoomScale > 1.05 {
                                        zoomScale = 1.0
                                        lastZoomScale = 1.0
                                    } else {
                                        zoomScale = 2.5
                                        lastZoomScale = 2.5
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isLoading {
                        Spacer()
                        ProgressView().tint(.white)
                        Spacer()
                    } else {
                        Spacer()
                        Text("Foto tidak bisa dimuat.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
                        Spacer()
                    }
                }
            }

            // Top Close Bar
            VStack {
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

                // Bottom Info Card
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.filename)
                            .font(.headline.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(item.formattedDateTime)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.68))
                    }

                    // Pill badges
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

                    HStack(spacing: 10) {
                        Button {
                            showDeleteConfirm = true
                        } label: {
                            HStack(spacing: 6) {
                                if isDeleting {
                                    ProgressView().tint(.white).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "trash.fill")
                                }
                                Text("Hapus")
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.danger, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(isDeleting)

                        Button {
                            player?.pause()
                            dismiss()
                        } label: {
                            Text("Kompres (MS3)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white.opacity(0.55))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(true)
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

    private func detailPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint, in: Capsule())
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
                        avPlayer.play()
                    }
                }
            }
        } else {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .none
            let target = CGSize(width: 1600, height: 1600)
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
