import AppKit
import BobClipCore
import SwiftUI

/// SwiftUI view for BobClip's Software Update dialog.
public struct SoftwareUpdateView: View {
    @ObservedObject private var viewModel: SoftwareUpdateViewModel
    @ObservedObject private var l10n = LocalizationStore.shared

    public init(viewModel: SoftwareUpdateViewModel) {
        self.viewModel = viewModel
    }

    private var appIconImage: NSImage {
        if let named = NSImage(named: "AppIcon") ?? NSImage(named: "BobClip") {
            return named
        }
        if let icnsURL = Bundle.main.url(forResource: "BobClip", withExtension: "icns")
            ?? Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let fileImage = NSImage(contentsOf: icnsURL) {
            return fileImage
        }
        return NSApplication.shared.applicationIconImage
    }

    private var detailText: String {
        if viewModel.isDownloaded {
            return l10n.format(
                "update.detail_downloaded_format",
                viewModel.appName,
                viewModel.targetVersion,
                viewModel.appName
            )
        }
        return l10n.format(
            "update.detail_available_format",
            viewModel.appName,
            viewModel.targetVersion,
            viewModel.currentVersion,
            viewModel.appName
        )
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: appIconImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.format("update.headline_format", viewModel.appName))
                    .font(.system(size: 14, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)

                Text(detailText)
                    .font(.system(size: 12.5))
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(l10n.t("update.release_notes_label"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.top, 4)

                ReleaseNotesMarkdownView(
                    markdown: viewModel.releaseNotes,
                    onOpenURL: { url in
                        viewModel.openURL(url)
                    }
                )
                .frame(minHeight: 195, maxHeight: .infinity)

                Toggle(
                    l10n.t("update.auto_install_future"),
                    isOn: $viewModel.automaticallyInstallUpdates
                )
                .toggleStyle(.checkbox)
                .font(.system(size: 12.5))
                .padding(.top, 2)

                phaseStatusSection

                actionBar
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 24)
        .frame(minWidth: 520, idealWidth: 580, minHeight: 360, idealHeight: 400)
    }

    @ViewBuilder
    private var phaseStatusSection: some View {
        switch viewModel.phase {
        case .available:
            EmptyView()

        case .downloading(let downloadedBytes, let totalBytes):
            VStack(alignment: .leading, spacing: 4) {
                if let fraction = viewModel.downloadFractionCompleted {
                    ProgressView(value: fraction, total: 1.0)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
                Text(downloadStatusText(downloadedBytes: downloadedBytes, totalBytes: totalBytes))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .padding(.top, 2)

        case .verifying:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView()
                    .progressViewStyle(.linear)
                Text(l10n.t("update.progress.verifying"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .padding(.top, 2)

        case .installing:
            VStack(alignment: .leading, spacing: 4) {
                ProgressView()
                    .progressViewStyle(.linear)
                Text(l10n.t("update.progress.installing"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .padding(.top, 2)

        case .failed(let message):
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                    .font(.system(size: 12.5))
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if viewModel.releasePageURL != nil {
                    Button(l10n.t("update.button.open_release_page")) {
                        viewModel.openReleasePage()
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.orange.opacity(0.1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.orange.opacity(0.3), lineWidth: 1)
            )
            .padding(.top, 2)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button(l10n.t("update.button.skip_version")) {
                viewModel.triggerSkipVersion()
            }
            .disabled(!viewModel.canSkipVersion)

            Spacer()

            if viewModel.isDownloading {
                Button(l10n.t("common.cancel")) {
                    viewModel.triggerCancelDownload()
                }
                Button(l10n.t("update.button.install_and_relaunch")) {
                    viewModel.triggerInstallAndRelaunch()
                }
                .buttonStyle(.borderedProminent)
                .disabled(true)
            } else {
                Button(l10n.t("update.button.install_and_relaunch")) {
                    viewModel.triggerInstallAndRelaunch()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!viewModel.canInstallAndRelaunch)
            }
        }
    }

    private func downloadStatusText(downloadedBytes: Int64, totalBytes: Int64?) -> String {
        if let totalBytes, totalBytes > 0 {
            let downloadedString = ByteCountFormatter.string(
                fromByteCount: max(0, downloadedBytes),
                countStyle: .file
            )
            let totalString = ByteCountFormatter.string(
                fromByteCount: max(0, totalBytes),
                countStyle: .file
            )
            return l10n.format("update.progress.downloading_format", downloadedString, totalString)
        }
        return l10n.t("update.progress.downloading")
    }
}
