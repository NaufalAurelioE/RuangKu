import Photos
import SwiftUI
import UIKit

private enum SwipeAction {
    case keep
    case compress
    case delete
}

private struct SwipeUndoEntry {
    let item: MediaItem
    let action: SwipeAction
}

struct SwipeReviewView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @Binding var filter: MediaFilterState

    @State private var sortOrder: SortOrder = .largest
    @State private var skippedIDs: Set<String> = []
    @State private var undoStack: [SwipeUndoEntry] = []
    @State private var dragOffset: CGSize = .zero
    @State private var showFilters: Bool = false
    @State private var previewItem: MediaItem?
    @State private var pendingDeleteItem: MediaItem?
    @State private var showUndoDeletedSheet: Bool = false
    @State private var errorMessage: String?

    private var queue: [MediaItem] {
        let uploadedIDs = drive.uploadedLocalAssetIDs
            let filtered = library.items.filter {
                $0.matches(filter, uploadedIDs: uploadedIDs) &&
                !skippedIDs.contains($0.id) &&
                !library.isHiddenFromReviewLists($0.id)
            }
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

    private func isAllKeepOriginal(for item: MediaItem) -> Bool {
        item.isVideo ? library.settings.isAllVideoKeepOriginal : library.settings.isAllPhotoKeepOriginal
    }

    private func isCompressDisabled(for item: MediaItem) -> Bool {
        item.isLivePhoto || isAllKeepOriginal(for: item)
    }

    var body: some View {
        let list = queue
        let current = list.first

        VStack(spacing: 12) {
            // Header
            HStack(spacing: 10) {
                if !undoStack.isEmpty {
                    Button {
                        if let last = undoStack.popLast() {
                            skippedIDs.remove(last.item.id)
                            if last.action == .compress {
                                _ = library.removeFromQueue(id: last.item.id)
                            }
                            dragOffset = .zero
                        }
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
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if !library.recentlyDeletedBatch.isEmpty {
                    Button {
                        showUndoDeletedSheet = true
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(Theme.cardElevated, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Swipe")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(.white)
                    Text("\(list.count) tersisa")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.65))
                }

                Spacer()

                Menu {
                    ForEach(SortOrder.allCases) { order in
                        Button {
                            sortOrder = order
                            dragOffset = .zero
                        } label: {
                            HStack {
                                Text(order.title)
                                if sortOrder == order {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(sortOrder.title)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                    .contentShape(Capsule())
                }

                Button {
                    showFilters = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                        if filter.activeFilterCount > 0 {
                            Text("\(filter.activeFilterCount)")
                        }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(filter.activeFilterCount > 0 ? Theme.accent : Theme.card, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border, lineWidth: filter.activeFilterCount > 0 ? 0 : 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .background(Theme.background)
            .zIndex(100)

            // Swipe Card Stack
            if let item = current {
                ZStack {
                    if list.count > 1 {
                        SwipeCardView(item: list[1], settings: library.settings)
                            .id(list[1].id)
                            .scaleEffect(0.94)
                            .offset(y: 12)
                            .opacity(0.6)
                            .allowsHitTesting(false)
                    }

                    SwipeCardView(item: item, settings: library.settings)
                        .id(item.id)
                        .overlay(swipeBadgeOverlay(for: item).allowsHitTesting(false))
                        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .onTapGesture {
                            guard abs(dragOffset.width) < 8 && abs(dragOffset.height) < 8 else { return }
                            previewItem = item
                        }
                        .offset(dragOffset)
                        .rotationEffect(.degrees(Double(dragOffset.width / 22.0)))
                        .gesture(
                            DragGesture(minimumDistance: 10)
                                .onChanged { value in
                                    dragOffset = value.translation
                                }
                                .onEnded { value in
                                    handleDragEnd(value.translation, item: item)
                                }
                        )
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .contentShape(Rectangle())
                .zIndex(1)

                VStack(spacing: 10) {
                    Text("Geser Kiri: Hapus  ·  Atas: Kompres  ·  Kanan: Lewati")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.5))

                    let disabled = isCompressDisabled(for: item)
                    HStack(spacing: 16) {
                        actionCircleButton(
                            icon: "trash.fill",
                            label: "Hapus",
                            color: Theme.danger,
                            isDisabled: false
                        ) {
                            pendingDeleteItem = item
                        }

                        actionCircleButton(
                            icon: "arrow.down.right.and.arrow.up.left",
                            label: item.isLivePhoto ? "V2" : (isAllKeepOriginal(for: item) ? "Keep Orig" : "Kompres"),
                            color: disabled ? Theme.cardElevated : Theme.accent,
                            isDisabled: disabled
                        ) {
                            performAction(.compress, on: item)
                        }

                        actionCircleButton(
                            icon: "arrow.right",
                            label: "Lewati",
                            color: Theme.cardElevated,
                            isDisabled: false
                        ) {
                            performAction(.keep, on: item)
                        }
                    }
                    .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity)
                .background(Theme.background)
                .zIndex(100)
            } else {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 52))
                        .foregroundColor(Theme.savings)
                    Text("Semua sudah direview!")
                        .font(.title3.weight(.bold))
                        .foregroundColor(.white)
                    Text("Tidak ada item tersisa di filter ini.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.65))
                    if !skippedIDs.isEmpty {
                        Button {
                            skippedIDs.removeAll()
                            undoStack.removeAll()
                            dragOffset = .zero
                        } label: {
                            Text("Ulangi Review")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .background(Theme.accent, in: Capsule())
                        }
                        .padding(.top, 6)
                    }
                }
                Spacer()
            }
        }
        .sheet(isPresented: $showFilters) {
            FiltersSheetView(filter: $filter)
                .environmentObject(library)
        }
        .fullScreenCover(item: $previewItem) { item in
            MediaDetailView(item: item)
                .environmentObject(library)
        }
        .sheet(isPresented: $showUndoDeletedSheet) {
            UndoBatchSheet(items: library.recentlyDeletedBatch)
        }
        .alert(
            "Hapus item ini?",
            isPresented: Binding(
                get: { pendingDeleteItem != nil },
                set: { if !$0 { pendingDeleteItem = nil } }
            )
        ) {
            Button("Batal", role: .cancel) {
                pendingDeleteItem = nil
                withAnimation(.spring(response: 0.3)) { dragOffset = .zero }
            }
            Button("Hapus ke Recently Deleted", role: .destructive) {
                if let target = pendingDeleteItem {
                    pendingDeleteItem = nil
                    Task {
                        let res = await library.deleteItems([target])
                        if !res.success, let msg = res.errorMessage {
                            errorMessage = msg
                        }
                        withAnimation(.spring(response: 0.3)) { dragOffset = .zero }
                    }
                }
            }
        } message: {
            if let item = pendingDeleteItem {
                Text("\(item.filename) (\(SizeFormat.string(item.fileSize))) akan dipindahkan ke Recently Deleted.")
            }
        }
        .alert("Gagal", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func swipeBadgeOverlay(for item: MediaItem) -> some View {
        let dx = dragOffset.width
        let dy = dragOffset.height
        return ZStack {
            if dx < -45 && abs(dx) > abs(dy) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Theme.danger, lineWidth: 4)
                    .overlay(
                        Text("HAPUS")
                            .font(.title.weight(.black))
                            .foregroundColor(Theme.danger)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.65), in: Capsule())
                    )
            } else if dx > 45 && abs(dx) > abs(dy) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Theme.savings, lineWidth: 4)
                    .overlay(
                        Text("LEWATI")
                            .font(.title.weight(.black))
                            .foregroundColor(Theme.savings)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.65), in: Capsule())
                    )
            } else if dy < -55 && abs(dy) > abs(dx) {
                let badgeText = item.isLivePhoto ? "SKIP (V2)" : (isAllKeepOriginal(for: item) ? "KEEP ORIG" : "KOMPRES")
                let badgeColor = item.isLivePhoto ? Theme.liveColor : (isAllKeepOriginal(for: item) ? Theme.screenshotColor : Theme.accent)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(badgeColor, lineWidth: 4)
                    .overlay(
                        Text(badgeText)
                            .font(.title.weight(.black))
                            .foregroundColor(badgeColor)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.65), in: Capsule())
                    )
            }
        }
    }

    private func handleDragEnd(_ translation: CGSize, item: MediaItem) {
        let dx = translation.width
        let dy = translation.height
        if dx < -105 && abs(dx) > abs(dy) {
            pendingDeleteItem = item
            withAnimation(.spring(response: 0.28)) { dragOffset = .zero }
        } else if dx > 105 && abs(dx) > abs(dy) {
            withAnimation(.easeOut(duration: 0.18)) {
                dragOffset = CGSize(width: 480, height: 0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                performAction(.keep, on: item)
            }
        } else if dy < -105 && abs(dy) > abs(dx) {
            if isCompressDisabled(for: item) {
                withAnimation(.easeOut(duration: 0.18)) {
                    dragOffset = CGSize(width: 480, height: 0)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    performAction(.keep, on: item)
                }
            } else {
                withAnimation(.easeOut(duration: 0.18)) {
                    dragOffset = CGSize(width: 0, height: -520)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    performAction(.compress, on: item)
                }
            }
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                dragOffset = .zero
            }
        }
    }

    private func performAction(_ action: SwipeAction, on item: MediaItem) {
        switch action {
        case .keep:
            skippedIDs.insert(item.id)
            undoStack.append(SwipeUndoEntry(item: item, action: .keep))
        case .compress:
            if !isCompressDisabled(for: item) {
                library.enqueueCompression([item])
                skippedIDs.insert(item.id)
                undoStack.append(SwipeUndoEntry(item: item, action: .compress))
            } else {
                skippedIDs.insert(item.id)
                undoStack.append(SwipeUndoEntry(item: item, action: .keep))
            }
        case .delete:
            pendingDeleteItem = item
        }
        dragOffset = .zero
    }

    private func actionCircleButton(icon: String, label: String, color: Color, isDisabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white.opacity(isDisabled ? 0.45 : 1.0))
                    .frame(width: 60, height: 60)
                    .background(color, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white.opacity(isDisabled ? 0.4 : 0.75))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

private struct SwipeCardView: View {
    let item: MediaItem
    let settings: CompressionSettings

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                SwipeCardImageView(assetID: item.id, isVideo: item.isVideo)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .allowsHitTesting(false)

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.85)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 6) {
                    Text(item.filename)
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(item.formattedDate)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.78))
                        if let est = item.estimatedSavingsBytes(using: settings), est > 0 {
                            Text("· Hemat ~\(SizeFormat.string(est))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Theme.savings)
                        }
                    }

                    ChipFlowLayout(spacing: 5) {
                        badge(SizeFormat.string(item.fileSize), tint: Theme.accent.opacity(0.42))
                        badge(item.resolutionLabel, tint: Color.white.opacity(0.18))
                        if let fps = item.formattedFPS {
                            badge(fps, tint: Color.white.opacity(0.18))
                        }
                        if let codec = item.codec {
                            badge(codec, tint: codec == "H.264" ? Theme.screenshotColor.opacity(0.4) : Color.white.opacity(0.18))
                        }
                        if let duration = item.formattedDuration {
                            badge(duration, tint: Color.white.opacity(0.18))
                        }
                        if item.isLivePhoto {
                            badge("Live (V2)", tint: Theme.liveColor.opacity(0.4))
                        }
                    }
                }
                .padding(18)
                .allowsHitTesting(false)

                if item.isVideo {
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill").font(.caption2)
                                Text("Tap untuk putar").font(.caption2.weight(.semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.55), in: Capsule())
                        }
                        Spacer()
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint, in: Capsule())
    }
}

private struct SwipeCardImageView: View {
    let assetID: String
    let isVideo: Bool

    @State private var image: UIImage?
    private static let manager = PHCachingImageManager()

    var body: some View {
        ZStack {
            Theme.cardElevated
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .allowsHitTesting(false)
            } else {
                ProgressView().tint(.white.opacity(0.5))
            }
        }
        .clipped()
        .onAppear(perform: load)
        .onChange(of: assetID) { _, _ in
            image = nil
            load()
        }
    }

    private func load() {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = fetched.firstObject else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        Self.manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 900, height: 1200),
            contentMode: .aspectFill,
            options: options
        ) { result, _ in
            guard let result = result else { return }
            DispatchQueue.main.async {
                self.image = result
            }
        }
    }
}
