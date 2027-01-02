import Photos
import SwiftUI
import UIKit

struct ScrollListView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @EnvironmentObject private var driveQueue: DriveUploadQueueManager
    @Binding var filter: MediaFilterState

    @AppStorage("ruangku_scroll_display_mode") private var displayMode: ScrollDisplayMode = .list
    @State private var sortOrder: SortOrder = .largest
    @State private var searchText: String = ""
    @State private var showFiltersSheet: Bool = false
    @State private var previewItem: MediaItem?
    @State private var isSelecting: Bool = false
    @State private var selectedIDs: Set<String> = []
    @State private var lastSelectedID: String?
    @State private var showDeleteConfirm: Bool = false
    @State private var isDeleting: Bool = false
    @State private var deleteError: String?
    @State private var showUndoSheet: Bool = false

    @State private var showDrivePicker: Bool = false
    @State private var duplicateConfirmData: (folder: DriveFolder, items: [MediaItem], dupCount: Int)?

    // Cache hasil filter & sortir agar tap centang di Grid/List mulus tanpa lag
    @State private var cachedDisplayed: [MediaItem] = []
    @State private var cachedHiddenCount: Int = 0
    @State private var cachedTotalBytes: Int64 = 0
    @State private var visibleIDs: Set<String> = []

    // Slide-to-Select khusus Grid 3 kolom
    @State private var cellFrames: [String: CGRect] = [:]
    @State private var isDragSelecting: Bool = false
    @State private var dragSelectStartID: String?
    @State private var dragSelectLastID: String?
    @State private var dragSelectShouldAdd: Bool = true
    @State private var dragSelectBaseSelection: Set<String> = []

    private let topAnchorID = "__RUANGKU_SCROLL_TOP__"
    private let bottomAnchorID = "__RUANGKU_SCROLL_BOTTOM__"

    var body: some View {
        let uploadedIDs = drive.uploadedLocalAssetIDs
        let chosen = cachedDisplayed.filter { selectedIDs.contains($0.id) }
        let chosenBytes = chosen.reduce(Int64(0)) { $0 + $1.fileSize }

        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                VStack(spacing: 10) {
                    // Header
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
                                cachedHiddenCount > 0
                                ? "\(cachedDisplayed.count) item · \(SizeFormat.string(cachedTotalBytes)) · \(cachedHiddenCount) disembunyikan"
                                : "\(cachedDisplayed.count) item · \(SizeFormat.string(cachedTotalBytes))"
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

                    // Search Bar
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
                    .padding(.vertical, 9)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 1))
                    .padding(.horizontal, 16)

                    // Action Row: Filters | Select | Select top | Mode List/Grid
                    HStack(spacing: 6) {
                        Button {
                            showFiltersSheet = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "line.3.horizontal.decrease")
                                Text(filter.activeFilterCount > 0 ? "\(filter.activeFilterCount)" : "Filter")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(filter.activeFilterCount > 0 ? Theme.accent : Theme.card, in: Capsule())
                            .overlay(Capsule().stroke(Theme.border, lineWidth: filter.activeFilterCount > 0 ? 0 : 1))
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isSelecting.toggle()
                                if !isSelecting {
                                    selectedIDs.removeAll()
                                    lastSelectedID = nil
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isSelecting ? "xmark.circle" : "checkmark.circle")
                                Text(isSelecting ? "Batal" : "Select")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(isSelecting ? Theme.cardElevated : Theme.card, in: Capsule())
                            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                        }

                        Menu {
                            Button("Pilih 10 teratas") { selectTop(10) }
                            Button("Pilih 50 teratas") { selectTop(50) }
                            Button("Pilih 100 teratas") { selectTop(100) }
                            Button("Pilih 500 teratas") { selectTop(500) }
                            Divider()
                            Button("Pilih semua (\(cachedDisplayed.count))") { selectTop(cachedDisplayed.count) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checklist")
                                Text("Top")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Theme.card, in: Capsule())
                            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                        }

                        Spacer()

                        // Toggle Mode Tampilan: List | Grid 2 | Grid 3 (posisi scroll tetap!)
                        HStack(spacing: 2) {
                            ForEach(ScrollDisplayMode.allCases) { mode in
                                let active = displayMode == mode
                                Button {
                                    switchDisplayMode(to: mode, proxy: proxy)
                                } label: {
                                    Image(systemName: mode.icon)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(active ? .white : .white.opacity(0.55))
                                        .frame(width: 30, height: 28)
                                        .background(active ? Theme.accent : Color.clear, in: Capsule())
                                }
                            }
                        }
                        .padding(3)
                        .background(Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                    }
                    .padding(.horizontal, 16)

                    // Sort Picker
                    Picker("Urutkan", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    // Media List / Grid
                    if cachedDisplayed.isEmpty {
                        Spacer()
                        Text(library.isScanning ? "Sedang memindai galeri..." : "Tidak ada item yang cocok.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.6))
                        Spacer()
                    } else {
                        ScrollView {
                            Color.clear
                                .frame(height: 1)
                                .id(topAnchorID)

                            if displayMode == .list {
                                LazyVStack(spacing: 10) {
                                    ForEach(cachedDisplayed) { item in
                                        listCell(item: item, uploadedIDs: uploadedIDs)
                                    }
                                }
                                .padding(.horizontal, 16)
                            } else {
                                let colCount = displayMode == .grid2 ? 2 : 3
                                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: colCount)
                                LazyVGrid(columns: columns, spacing: 8) {
                                    ForEach(cachedDisplayed) { item in
                                        gridCell(item: item, uploadedIDs: uploadedIDs, isTwoColumn: colCount == 2)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .coordinateSpace(name: "ruangkuGridSpace")
                                .simultaneousGesture(
                                    dragSelectGesture,
                                    including: (isSelecting && displayMode == .grid3) ? .all : .none
                                )
                            }

                            Color.clear
                                .frame(height: isSelecting && !selectedIDs.isEmpty ? 98 : 24)
                                .id(bottomAnchorID)
                        }
                        .scrollDisabled(isDragSelecting)
                    }
                }

                // Floating Quick Scroll Up/Down + Multi-Select Bar
                VStack(alignment: .trailing, spacing: 10) {
                    if !cachedDisplayed.isEmpty {
                        HStack(spacing: 2) {
                            Button {
                                proxy.scrollTo(topAnchorID, anchor: .top)
                            } label: {
                                Image(systemName: "arrow.up.to.line")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 36, height: 34)
                            }
                            Divider()
                                .background(Theme.border)
                                .frame(height: 18)
                            Button {
                                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
                            } label: {
                                Image(systemName: "arrow.down.to.line")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 36, height: 34)
                            }
                        }
                        .padding(.horizontal, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .background(Theme.cardElevated.opacity(0.9), in: Capsule())
                        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
                        .padding(.trailing, 16)
                    }

                    if isSelecting && !selectedIDs.isEmpty {
                        multiSelectActionBar(chosen: chosen, chosenBytes: chosenBytes)
                    }
                }
            }
        }
        .onAppear {
            recomputeDisplayed()
        }
        .onChange(of: library.items) { _, _ in recomputeDisplayed() }
        .onChange(of: filter) { _, _ in recomputeDisplayed() }
        .onChange(of: sortOrder) { _, _ in recomputeDisplayed() }
        .onChange(of: searchText) { _, _ in recomputeDisplayed() }
        .onChange(of: library.settings.hideCompressedInLists) { _, _ in recomputeDisplayed() }
        .onChange(of: library.history.count) { _, _ in recomputeDisplayed() }
        .sheet(isPresented: $showFiltersSheet) {
            FiltersSheetView(filter: $filter)
                .environmentObject(library)
                .environmentObject(drive)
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
                        lastSelectedID = nil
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

    // MARK: - Cells & Context Menu

    @ViewBuilder
    private func listCell(item: MediaItem, uploadedIDs: Set<String>) -> some View {
        let isChosen = selectedIDs.contains(item.id)
        Button {
            handleItemTap(item)
        } label: {
            MediaRowCard(
                item: item,
                settings: library.settings,
                isSelecting: isSelecting,
                isSelected: isChosen,
                isInDrive: uploadedIDs.contains(item.id)
            )
        }
        .buttonStyle(.plain)
        .id(item.id)
        .onAppear { visibleIDs.insert(item.id) }
        .onDisappear { visibleIDs.remove(item.id) }
        .contextMenu {
            itemContextMenu(for: item)
        }
    }

    @ViewBuilder
    private func gridCell(item: MediaItem, uploadedIDs: Set<String>, isTwoColumn: Bool) -> some View {
        let isChosen = selectedIDs.contains(item.id)
        let inDrive = uploadedIDs.contains(item.id)

        Button {
            handleItemTap(item)
        } label: {
            GridMediaCard(
                item: item,
                isSelecting: isSelecting,
                isSelected: isChosen,
                isInDrive: inDrive,
                isTwoColumn: isTwoColumn,
                onPeek: {
                    previewItem = item
                }
            )
        }
        .buttonStyle(.plain)
        .id(item.id)
        .onGeometryChange(for: CGRect.self) { geo in
            geo.frame(in: .named("ruangkuGridSpace"))
        } action: { newFrame in
            if displayMode == .grid3 {
                cellFrames[item.id] = newFrame
            }
        }
        .onAppear { visibleIDs.insert(item.id) }
        .onDisappear {
            visibleIDs.remove(item.id)
            cellFrames.removeValue(forKey: item.id)
        }
        .contextMenu {
            itemContextMenu(for: item)
        }
    }

    @ViewBuilder
    private func itemContextMenu(for item: MediaItem) -> some View {
        Button {
            previewItem = item
        } label: {
            Label("Intip Preview", systemImage: "eye")
        }

        if isSelecting, let anchorID = lastSelectedID, anchorID != item.id {
            let count = rangeCount(from: anchorID, to: item.id)
            if count > 1 {
                Button {
                    selectRange(from: anchorID, to: item.id)
                } label: {
                    Label("Pilih sampai sini (\(count) item)", systemImage: "checklist")
                }
            }
        } else if !isSelecting {
            Button {
                isSelecting = true
                selectedIDs.insert(item.id)
                lastSelectedID = item.id
            } label: {
                Label("Pilih Banyak dari Sini", systemImage: "checkmark.circle")
            }
        }
    }

    private func multiSelectActionBar(chosen: [MediaItem], chosenBytes: Int64) -> some View {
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
                lastSelectedID = nil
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

    // MARK: - Actions & Helpers

    private func handleItemTap(_ item: MediaItem) {
        guard !isDragSelecting else { return }
        if isSelecting {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
                if lastSelectedID == item.id {
                    lastSelectedID = nil
                }
            } else {
                selectedIDs.insert(item.id)
                lastSelectedID = item.id
            }
        } else {
            previewItem = item
        }
    }

    private func switchDisplayMode(to newMode: ScrollDisplayMode, proxy: ScrollViewProxy) {
        guard displayMode != newMode else { return }
        let anchor = cachedDisplayed.first(where: { visibleIDs.contains($0.id) })?.id
        displayMode = newMode
        if newMode != .grid3 {
            cellFrames.removeAll()
        }
        if let anchor = anchor {
            DispatchQueue.main.async {
                proxy.scrollTo(anchor, anchor: .top)
            }
        }
    }

    private func selectTop(_ count: Int) {
        isSelecting = true
        let slice = cachedDisplayed.prefix(count)
        selectedIDs = Set(slice.map { $0.id })
        lastSelectedID = slice.last?.id
    }

    private func rangeCount(from anchorID: String, to targetID: String) -> Int {
        guard let i1 = cachedDisplayed.firstIndex(where: { $0.id == anchorID }),
              let i2 = cachedDisplayed.firstIndex(where: { $0.id == targetID }) else { return 0 }
        return abs(i2 - i1) + 1
    }

    private func selectRange(from anchorID: String, to targetID: String) {
        guard let i1 = cachedDisplayed.firstIndex(where: { $0.id == anchorID }),
              let i2 = cachedDisplayed.firstIndex(where: { $0.id == targetID }) else { return }
        let low = min(i1, i2)
        let high = max(i1, i2)
        isSelecting = true
        for idx in low...high {
            selectedIDs.insert(cachedDisplayed[idx].id)
        }
        lastSelectedID = targetID
    }

    private var dragSelectGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("ruangkuGridSpace"))
            .onChanged { value in
                guard isSelecting && displayMode == .grid3 else { return }
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)

                if !isDragSelecting {
                    // Hanya aktif jika gerakan awal dominan horizontal (scroll atas/bawah tetap normal)
                    guard dx > 12 && dx > dy * 1.15,
                          let startID = nearestGridItemID(to: value.startLocation) else {
                        return
                    }
                    isDragSelecting = true
                    dragSelectStartID = startID
                    dragSelectLastID = startID
                    dragSelectBaseSelection = selectedIDs
                    dragSelectShouldAdd = !selectedIDs.contains(startID)
                    UISelectionFeedbackGenerator().selectionChanged()
                }

                guard let startID = dragSelectStartID,
                      let currentID = nearestGridItemID(to: value.location) else { return }

                if currentID != dragSelectLastID {
                    dragSelectLastID = currentID
                    UISelectionFeedbackGenerator().selectionChanged()
                }

                guard let i1 = cachedDisplayed.firstIndex(where: { $0.id == startID }),
                      let i2 = cachedDisplayed.firstIndex(where: { $0.id == currentID }) else { return }

                let low = min(i1, i2)
                let high = max(i1, i2)
                var updated = dragSelectBaseSelection
                for idx in low...high {
                    let id = cachedDisplayed[idx].id
                    if dragSelectShouldAdd {
                        updated.insert(id)
                    } else {
                        updated.remove(id)
                    }
                }
                selectedIDs = updated
                lastSelectedID = currentID
            }
            .onEnded { _ in
                isDragSelecting = false
                dragSelectStartID = nil
                dragSelectLastID = nil
                dragSelectBaseSelection.removeAll()
            }
    }

    private func nearestGridItemID(to point: CGPoint) -> String? {
        if let hit = cellFrames.first(where: { $0.value.contains(point) })?.key {
            return hit
        }
        return cellFrames
            .map { (id: $0.key, dist: hypot($0.value.midX - point.x, $0.value.midY - point.y)) }
            .min(by: { $0.dist < $1.dist })
            .flatMap { $0.dist < 100 ? $0.id : nil }
    }

    private func recomputeDisplayed() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let uploadedIDs = drive.uploadedLocalAssetIDs
        var visible: [MediaItem] = []
        var hiddenCount = 0
        var totalBytes: Int64 = 0

        for item in library.items {
            guard item.matches(filter, uploadedIDs: uploadedIDs) else { continue }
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
            totalBytes += item.fileSize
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

        cachedDisplayed = visible
        cachedHiddenCount = hiddenCount
        cachedTotalBytes = totalBytes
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
        lastSelectedID = nil
        isSelecting = false
    }
}

// MARK: - Grid Card (Preview Penuh Tanpa Terpotong)

private struct GridMediaCard: View {
    let item: MediaItem
    let isSelecting: Bool
    let isSelected: Bool
    let isInDrive: Bool
    let isTwoColumn: Bool
    let onPeek: () -> Void

    var body: some View {
        ZStack {
            Theme.cardElevated

            GridAssetThumbnailView(
                assetID: item.id,
                targetDimension: isTwoColumn ? 480 : 320
            )
            .padding(2)

            // Overlay Top Row: Drive/Live badge (kiri) + Select checkmark (kanan)
            VStack {
                HStack(spacing: 4) {
                    if isInDrive {
                        Image(systemName: "checkmark.icloud.fill")
                            .font(.system(size: isTwoColumn ? 12 : 10, weight: .bold))
                            .foregroundColor(Theme.savings)
                            .padding(4)
                            .background(Color.black.opacity(0.62), in: Circle())
                    }
                    if item.isLivePhoto {
                        Image(systemName: "livephoto")
                            .font(.system(size: isTwoColumn ? 11 : 9, weight: .bold))
                            .foregroundColor(Theme.liveColor)
                            .padding(4)
                            .background(Color.black.opacity(0.62), in: Circle())
                    }
                    Spacer()
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: isTwoColumn ? 22 : 18, weight: .semibold))
                            .foregroundColor(isSelected ? Theme.accent : .white.opacity(0.85))
                            .background(Color.black.opacity(0.4), in: Circle())
                    }
                }
                .padding(6)

                Spacer()

                // Bottom Row: Ukuran + Durasi (kiri) + Tombol Intip mini (kanan di Grid 2 saat Select)
                HStack(alignment: .bottom, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let duration = item.formattedDuration {
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill").font(.system(size: 8))
                                Text(duration)
                            }
                            .font(.system(size: isTwoColumn ? 10 : 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.68), in: Capsule())
                        }
                        Text(SizeFormat.string(item.fileSize))
                            .font(.system(size: isTwoColumn ? 10 : 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.82), in: Capsule())
                    }

                    Spacer()

                    if isTwoColumn && isSelecting {
                        Button(action: onPeek) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(6)
                                .background(Color.black.opacity(0.68), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
        }
        .aspectRatio(isTwoColumn ? 0.82 : 0.92, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? Theme.accent : Theme.border, lineWidth: isSelected ? 2.5 : 1)
        )
    }
}

private struct GridAssetThumbnailView: View {
    let assetID: String
    let targetDimension: CGFloat

    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?

    private static let manager = PHCachingImageManager()

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(.white.opacity(0.35))
                    .scaleEffect(0.75)
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: cancel)
    }

    private func load() {
        guard image == nil else { return }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = fetch.firstObject else { return }

        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = false

        requestID = Self.manager.requestImage(
            for: asset,
            targetSize: CGSize(width: targetDimension, height: targetDimension),
            contentMode: .aspectFit,
            options: opts
        ) { result, _ in
            guard let result = result else { return }
            DispatchQueue.main.async {
                self.image = result
            }
        }
    }

    private func cancel() {
        if let id = requestID {
            Self.manager.cancelImageRequest(id)
            requestID = nil
        }
    }
}

// MARK: - List Row Card

struct MediaRowCard: View {
    let item: MediaItem
    let settings: CompressionSettings
    let isSelecting: Bool
    let isSelected: Bool
    let isInDrive: Bool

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
                HStack(spacing: 5) {
                    Text(item.filename)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if isInDrive {
                        Image(systemName: "checkmark.icloud.fill")
                            .font(.caption)
                            .foregroundColor(Theme.savings)
                    }
                }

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
