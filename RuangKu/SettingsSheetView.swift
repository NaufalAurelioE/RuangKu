import SwiftUI
import UIKit

struct SettingsSheetView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var drive: GoogleDriveService
    @Environment(\.dismiss) private var dismiss

    @State private var showResetConfirm: Bool = false
    @State private var showResetDriveConfirm: Bool = false
    @State private var driveAuthError: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Text("Settings")
                        .font(.title3.weight(.bold))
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
                    VStack(spacing: 14) {
                        // Google Drive Section
                        googleDriveCard

                        // File Asli Toggle (Kompresi)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Setelah Kompresi Selesai")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)

                            Toggle(isOn: $library.settings.autoDeleteOriginal) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Otomatis pindah asli ke Recently Deleted")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.white)
                                    Text(
                                        library.settings.autoDeleteOriginal
                                        ? "Aktif: file asli otomatis dipindah setelah hasil baru terverifikasi aman (30 hari di Recently Deleted)."
                                        : "Nonaktif (Disarankan awal): file asli & hasil kompresi disimpan berdampingan supaya bisa kamu cek pakai mata dulu."
                                    )
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.65))
                                }
                            }
                            .tint(Theme.accent)

                            Divider().background(Theme.border)

                            Toggle(isOn: $library.settings.hideCompressedInLists) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Sembunyikan hasil kompres & Cek Mata")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.white)
                                    Text("Menjaga daftar Scroll & Swipe tetap bersih agar file yang sudah dikompres tidak terkompres ulang secara tidak sengaja.")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.65))
                                }
                            }
                            .tint(Theme.savings)
                        }
                        .padding(16)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))

                        // Min Savings %
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Batas Minimal Penghematan")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(library.settings.minSavingsPercent)%")
                                    .font(.headline.monospacedDigit())
                                    .foregroundColor(Theme.savings)
                            }
                            Slider(
                                value: Binding(
                                    get: { Double(library.settings.minSavingsPercent) },
                                    set: { library.settings.minSavingsPercent = Int($0.rounded()) }
                                ),
                                in: 5...50,
                                step: 1
                            )
                            .tint(Theme.savings)
                            Text("Jika hasil kompresi hematnya kurang dari \(library.settings.minSavingsPercent)%, file otomatis dilewati dan file asli dibiarkan utuh.")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.65))
                        }
                        .padding(16)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))

                        // Safety Free Space Buffer
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Buffer Aman Ruang Kosong")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text(String(format: "+%.1f GB", library.settings.safetyBufferGB))
                                    .font(.headline.monospacedDigit())
                                    .foregroundColor(Theme.accent)
                            }
                            Slider(value: $library.settings.safetyBufferGB, in: 0.5...3.0, step: 0.5)
                                .tint(Theme.accent)
                            Text("Sisa ruang iPhone saat ini: \(SizeFormat.string(library.deviceFreeBytes)). File akan dilewati jika ruang kosong kurang dari (ukuran file + buffer).")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.65))
                        }
                        .padding(16)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))

                        // Manajemen Data
                        VStack(spacing: 10) {
                            Button {
                                library.startScan()
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "arrow.clockwise")
                                    Text("Scan Ulang Penuh Galeri")
                                    Spacer()
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(14)
                                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }

                            Button {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "lock.shield")
                                    Text("Izin Akses Photos di iPhone")
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption)
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(14)
                                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }

                            Button {
                                showResetConfirm = true
                            } label: {
                                HStack {
                                    Image(systemName: "trash")
                                    Text("Reset Riwayat Kompresi")
                                    Spacer()
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(Theme.danger)
                                .padding(14)
                                .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.border, lineWidth: 1))
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
        }
        .alert("Reset riwayat kompresi?", isPresented: $showResetConfirm) {
            Button("Batal", role: .cancel) {}
            Button("Reset", role: .destructive) {
                library.clearHistory()
            }
        } message: {
            Text("Catatan penghematan di tab History akan dikosongkan. Foto & video di galeri tidak ikut terhapus.")
        }
        .alert("Reset riwayat upload Drive?", isPresented: $showResetDriveConfirm) {
            Button("Batal", role: .cancel) {}
            Button("Reset", role: .destructive) {
                drive.clearUploadHistory()
            }
        } message: {
            Text("Daftar riwayat upload di RuangKu dikosongkan. File yang sudah ada di Google Drive kamu tidak terhapus.")
        }
    }

    private var googleDriveCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "icloud.and.arrow.up.fill")
                    .foregroundColor(Theme.accent)
                Text("Google Drive")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)
                Spacer()
                if drive.isSignedIn {
                    Text("Terhubung")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(Theme.savings)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.savings.opacity(0.18), in: Capsule())
                }
            }

            if drive.isSignedIn {
                if let info = drive.storageInfo {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.email)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        if let free = info.freeBytes, let limit = info.limitBytes {
                            Text("Sisa kuota Drive: \(SizeFormat.string(free)) dari \(SizeFormat.string(limit))")
                                .font(.caption)
                                .foregroundColor(Theme.savings)
                        } else {
                            Text("Terpakai: \(SizeFormat.string(info.usageBytes))")
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.65))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Toggle(isOn: $drive.settings.deleteAfterUpload) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Pindah asli ke Recently Deleted setelah upload")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                        Text("Hanya memindahkan file asli di iPhone setelah Google Drive mengonfirmasi ukuran file sama persis byte-per-byte.")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
                .tint(Theme.screenshotColor)

                HStack(spacing: 8) {
                    Button {
                        showResetDriveConfirm = true
                    } label: {
                        Text("Reset Riwayat")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Theme.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        drive.signOut()
                    } label: {
                        Text("Keluar Akun")
                            .font(.caption.weight(.bold))
                            .foregroundColor(Theme.danger)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Theme.danger.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            } else {
                Text("Login ke akun Google untuk membuat folder rapi dan mencadangkan foto/video 100% original (izin aman drive.file).")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.68))

                if let err = driveAuthError {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(Theme.danger)
                }

                Button {
                    Task {
                        driveAuthError = nil
                        do {
                            try await drive.signIn()
                        } catch {
                            driveAuthError = error.localizedDescription
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if drive.isAuthenticating {
                            ProgressView().tint(.white).scaleEffect(0.8)
                        } else {
                            Image(systemName: "person.badge.key.fill")
                        }
                        Text(drive.isAuthenticating ? "Menghubungkan..." : "Hubungkan Google Drive")
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(drive.isAuthenticating)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.accent.opacity(0.3), lineWidth: 1))
    }
}
