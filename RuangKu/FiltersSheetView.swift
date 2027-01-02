import SwiftUI

struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

struct FiltersSheetView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @Binding var filter: MediaFilterState
    @Environment(\.dismiss) private var dismiss

    @State private var draft: MediaFilterState = MediaFilterState()

    private var uploadedIDs: Set<String> {
        drive.uploadedLocalAssetIDs
    }

    private var matchingItems: [MediaItem] {
        let ids = uploadedIDs
        return library.items.filter { $0.matches(draft, uploadedIDs: ids) }
    }

    private var matchingBytes: Int64 {
        matchingItems.reduce(0) { $0 + $1.fileSize }
    }

    var body: some View {
        let ids = uploadedIDs

        ZStack(alignment: .bottom) {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Button {
                        draft.reset()
                    } label: {
                        Text("Reset")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Theme.cardElevated, in: Capsule())
                    }

                    Spacer()

                    Text("Filters")
                        .font(.headline.weight(.bold))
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
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 12)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        // Status Google Drive
                        section(title: "Status Google Drive") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(DriveStatusFilter.allCases) { df in
                                    let count: Int = {
                                        switch df {
                                        case .any: return library.items.count
                                        case .inDrive: return library.items.filter { ids.contains($0.id) }.count
                                        case .notInDrive: return library.items.filter { !ids.contains($0.id) }.count
                                        }
                                    }()
                                    filterChip(
                                        title: df.title,
                                        count: count,
                                        active: draft.driveStatus == df
                                    ) {
                                        draft.driveStatus = df
                                    }
                                }
                            }
                        }

                        // Media type
                        section(title: "Media type") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(MediaCategory.allCases) { cat in
                                    let count = library.items.filter { $0.matchesCategory(cat) }.count
                                    filterChip(
                                        title: cat.title,
                                        count: count,
                                        active: draft.category == cat
                                    ) {
                                        draft.category = cat
                                    }
                                }
                            }
                        }

                        // Format / Codec
                        section(title: "Format / Codec") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(CodecFilter.allCases) { c in
                                    let count = c == .any
                                        ? library.items.count
                                        : library.items.filter { $0.matchesCodec(c) }.count
                                    filterChip(
                                        title: c.title,
                                        count: count,
                                        active: draft.codec == c
                                    ) {
                                        draft.codec = c
                                    }
                                }
                            }
                        }

                        // Size at least
                        section(title: "Size at least") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(MinSizeFilter.allCases) { s in
                                    filterChip(
                                        title: s.title,
                                        count: nil,
                                        active: draft.minSize == s
                                    ) {
                                        draft.minSize = s
                                    }
                                }
                            }
                        }

                        // Video length
                        section(title: "Video length") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(VideoLengthFilter.allCases) { len in
                                    let count = len == .any
                                        ? library.items.count
                                        : library.items.filter { $0.isVideo && $0.duration >= len.rawValue }.count
                                    filterChip(
                                        title: len.title,
                                        count: count,
                                        active: draft.videoLength == len
                                    ) {
                                        draft.videoLength = len
                                    }
                                }
                            }
                        }

                        // Video resolution
                        section(title: "Video resolution") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(VideoResolutionFilter.allCases) { res in
                                    let count = res == .any
                                        ? library.items.count
                                        : library.items.filter { $0.matchesVideoResolution(res) }.count
                                    filterChip(
                                        title: res.title,
                                        count: count,
                                        active: draft.videoResolution == res
                                    ) {
                                        draft.videoResolution = res
                                    }
                                }
                            }
                        }

                        // Image resolution
                        section(title: "Image resolution") {
                            ChipFlowLayout(spacing: 8) {
                                ForEach(ImageResolutionFilter.allCases) { imgRes in
                                    let count = imgRes == .any
                                        ? library.items.count
                                        : library.items.filter { $0.matchesImageResolution(imgRes) }.count
                                    filterChip(
                                        title: imgRes.title,
                                        count: count,
                                        active: draft.imageResolution == imgRes
                                    ) {
                                        draft.imageResolution = imgRes
                                    }
                                }
                            }
                        }

                        // Albums
                        if !library.albums.isEmpty {
                            section(title: "Album") {
                                ChipFlowLayout(spacing: 8) {
                                    filterChip(
                                        title: "Semua Album",
                                        count: nil,
                                        active: draft.albumID == nil
                                    ) {
                                        draft.albumID = nil
                                    }
                                    ForEach(library.albums) { album in
                                        filterChip(
                                            title: album.title,
                                            count: album.count,
                                            active: draft.albumID == album.id
                                        ) {
                                            draft.albumID = album.id
                                        }
                                    }
                                }
                            }
                        }

                        Spacer().frame(height: 92)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
            }

            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Theme.background.opacity(0), Theme.background],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 24)

                Button {
                    filter = draft
                    dismiss()
                } label: {
                    Text("Show \(matchingItems.count) items · \(SizeFormat.string(matchingBytes))")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.accent, in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .background(Theme.background)
            }
        }
        .onAppear {
            draft = filter
        }
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white.opacity(0.65))
            content()
        }
    }

    private func filterChip(title: String, count: Int?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let count = count {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .opacity(active ? 0.9 : 0.55)
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(active ? Theme.accent : Theme.card, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(active ? Color.clear : Theme.border, lineWidth: 1)
            )
        }
    }
}
