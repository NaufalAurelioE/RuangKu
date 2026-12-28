import SwiftUI

@main
struct RuangKuApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var drive = GoogleDriveService()
    @StateObject private var driveQueue = DriveUploadQueueManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(drive)
                .environmentObject(driveQueue)
                .preferredColorScheme(.dark)
        }
    }
}
