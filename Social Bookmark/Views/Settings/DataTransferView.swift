import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct DataTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw DataTransferError.unreadableFile
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct DataTransferView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var homeViewModel: HomeViewModel

    @State private var exportDocument: DataTransferDocument?
    @State private var exportContentType: UTType = .json
    @State private var exportFilename = "social-bookmark-backup"
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var importPreview: DataImportPreview?
    @State private var isProcessing = false
    @State private var alert: DataTransferAlert?

    private var service: DataTransferService {
        DataTransferService(modelContext: modelContext)
    }

    var body: some View {
        List {
            Section {
                Button {
                    prepareJSONExport()
                } label: {
                    actionRow(
                        title: String(localized: "data_transfer.export_json.title"),
                        subtitle: String(localized: "data_transfer.export_json.subtitle"),
                        icon: "archivebox",
                        color: .blue
                    )
                }
                .disabled(isProcessing)

                Button {
                    prepareCSVExport()
                } label: {
                    actionRow(
                        title: String(localized: "data_transfer.export_csv.title"),
                        subtitle: String(localized: "data_transfer.export_csv.subtitle"),
                        icon: "tablecells",
                        color: .green
                    )
                }
                .disabled(isProcessing)
            } header: {
                Text(String(localized: "data_transfer.export.section"))
            } footer: {
                Text(String(localized: "data_transfer.export.footer"))
            }

            Section {
                Button {
                    showingImporter = true
                } label: {
                    actionRow(
                        title: String(localized: "data_transfer.import_json.title"),
                        subtitle: String(localized: "data_transfer.import_json.subtitle"),
                        icon: "square.and.arrow.down",
                        color: .orange
                    )
                }
                .disabled(isProcessing)
            } header: {
                Text(String(localized: "data_transfer.import.section"))
            } footer: {
                Text(String(localized: "data_transfer.import.footer"))
            }

            if isProcessing {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(String(localized: "data_transfer.processing"))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(String(localized: "data_transfer.title"))
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $showingExporter,
            document: exportDocument,
            contentType: exportContentType,
            defaultFilename: exportFilename
        ) { result in
            exportDocument = nil
            if case .failure(let error) = result {
                showError(error)
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImportSelection(result)
        }
        .sheet(item: $importPreview) { preview in
            ImportPreviewSheet(
                preview: preview,
                isImporting: isProcessing,
                onCancel: { importPreview = nil },
                onImport: { performImport(preview) }
            )
            .interactiveDismissDisabled(isProcessing)
        }
        .alert(item: $alert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text(String(localized: "common.ok")))
            )
        }
    }

    private func actionRow(title: String, subtitle: String, icon: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(color)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(.primary)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            Spacer()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func prepareJSONExport() {
        isProcessing = true
        Task { @MainActor in
            await Task.yield()
            defer { isProcessing = false }

            do {
                let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
                exportDocument = DataTransferDocument(data: try service.makeJSONBackup(appVersion: appVersion))
                exportContentType = .json
                exportFilename = "social-bookmark-backup-\(Self.filenameDate)"
                showingExporter = true
            } catch {
                showError(error)
            }
        }
    }

    private func prepareCSVExport() {
        isProcessing = true
        Task { @MainActor in
            await Task.yield()
            defer { isProcessing = false }

            do {
                exportDocument = DataTransferDocument(data: try service.makeCSVExport())
                exportContentType = .commaSeparatedText
                exportFilename = "social-bookmarks-\(Self.filenameDate)"
                showingExporter = true
            } catch {
                showError(error)
            }
        }
    }

    private func handleImportSelection(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result { showError(error) }
            return
        }

        isProcessing = true
        Task {
            defer { isProcessing = false }

            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try DataTransferService.loadImportData(from: url)
                }.value
                importPreview = try service.previewImport(data: data)
            } catch {
                showError(error)
            }
        }
    }

    private func performImport(_ preview: DataImportPreview) {
        isProcessing = true

        do {
            let result = try service.importBackup(data: preview.data)
            homeViewModel.loadData()
            importPreview = nil
            isProcessing = false
            alert = DataTransferAlert(
                title: String(localized: "data_transfer.import.success.title"),
                message: String(
                    format: String(localized: "data_transfer.import.success.message"),
                    result.importedBookmarks,
                    result.importedCategories,
                    result.skippedBookmarks
                )
            )

            Task {
                await SyncService.shared.performFullSync()
            }
        } catch {
            isProcessing = false
            showError(error)
        }
    }

    private func showError(_ error: Error) {
        alert = DataTransferAlert(
            title: String(localized: "data_transfer.error.title"),
            message: error.localizedDescription
        )
    }

    private static var filenameDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

private struct ImportPreviewSheet: View {
    let preview: DataImportPreview
    let isImporting: Bool
    let onCancel: () -> Void
    let onImport: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    previewRow(
                        String(localized: "data_transfer.preview.new_bookmarks"),
                        value: preview.newBookmarks,
                        icon: "bookmark.badge.plus"
                    )
                    previewRow(
                        String(localized: "data_transfer.preview.duplicates"),
                        value: preview.duplicateBookmarks,
                        icon: "doc.on.doc"
                    )
                    previewRow(
                        String(localized: "data_transfer.preview.new_categories"),
                        value: preview.newCategories,
                        icon: "folder.badge.plus"
                    )
                    previewRow(
                        String(localized: "data_transfer.preview.merged_categories"),
                        value: preview.mergedCategories,
                        icon: "arrow.triangle.merge"
                    )
                }

                if preview.inboxFallbacks > 0 {
                    Section {
                        Label {
                            Text(
                                String(
                                    format: String(localized: "data_transfer.preview.inbox_fallbacks"),
                                    preview.inboxFallbacks
                                )
                            )
                        } icon: {
                            Image(systemName: "tray.full")
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section {
                    Label(
                        String(localized: "data_transfer.preview.safety"),
                        systemImage: "checkmark.shield"
                    )
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(String(localized: "data_transfer.preview.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel"), action: onCancel)
                        .disabled(isImporting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "data_transfer.preview.import"), action: onImport)
                        .fontWeight(.semibold)
                        .disabled(isImporting || preview.newBookmarks + preview.newCategories == 0)
                }
            }
            .overlay {
                if isImporting {
                    ProgressView()
                        .controlSize(.large)
                        .padding(24)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func previewRow(_ title: String, value: Int, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text("\(value)")
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }
}

private struct DataTransferAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
