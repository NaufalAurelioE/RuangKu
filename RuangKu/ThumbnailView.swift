import Photos
import SwiftUI
import UIKit

struct AssetThumbnailView: View {
    let assetID: String
    let isVideo: Bool
    let isLivePhoto: Bool

    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?

    private static let manager = PHCachingImageManager()

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.cardElevated)

            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: isVideo ? "video.fill" : "photo.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.white.opacity(0.28))
            }

            if isVideo {
                Circle()
                    .fill(Color.black.opacity(0.5))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .offset(x: 1)
                    )
            } else if isLivePhoto {
                VStack {
                    HStack {
                        Image(systemName: "livephoto")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.55), in: Circle())
                        Spacer()
                    }
                    Spacer()
                }
                .padding(4)
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear(perform: loadThumbnail)
        .onDisappear(perform: cancelRequest)
    }

    private func loadThumbnail() {
        guard image == nil else { return }
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = fetchResult.firstObject else { return }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false

        let id = Self.manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 180, height: 180),
            contentMode: .aspectFill,
            options: options
        ) { result, _ in
            guard let result = result else { return }
            DispatchQueue.main.async {
                self.image = result
            }
        }
        self.requestID = id
    }

    private func cancelRequest() {
        if let id = requestID {
            Self.manager.cancelImageRequest(id)
            requestID = nil
        }
    }
}
