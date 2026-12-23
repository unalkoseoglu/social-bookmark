import SwiftUI
import OSLog
import SwiftData
import UniformTypeIdentifiers

/// Yeni bookmark ekleme ekranı (Modal sheet olarak açılır)
struct AddBookmarkView: View {
    // MARK: - Properties

    @State private var viewModel: AddBookmarkViewModel
    @Binding var selectedTab: AppTab
    private let onSaved: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @State private var showingPaywall = false
    @State private var paywallReason: PaywallReason = .bookmarkLimit
    @FocusState private var focusedField: Field?
    
    // OCR Image States
    enum OCRSheet: Identifiable {
        case picker, crop
        var id: Int { self.hashValue }
    }
    @State private var activeOCRSheet: OCRSheet?
    @State private var ocrImage: UIImage?
    @State private var ocrExtractedText: String?
    @State private var isProcessingOCR = false
    
    // Bookmark Cover Image States
    enum CoverSheet: Identifiable {
        case picker, crop
        var id: Int { self.hashValue }
    }
    @State private var activeCoverSheet: CoverSheet?
    @State private var coverImage: UIImage?
    
    // Sheet states for pickers
    @State private var showingCategoryPicker = false
    @State private var showingSourcePicker = false
    @State private var showingFileImporter = false
    @State private var isTweetPreviewExpanded = false
    
    // MARK: - Computed Properties
    
    /// Form'da herhangi bir içerik var mı kontrol eder
    private var hasAnyContent: Bool {
        !viewModel.url.isEmpty ||
        !viewModel.title.isEmpty ||
        !viewModel.note.isEmpty ||
        viewModel.selectedFileData != nil ||
        viewModel.fetchedTweet != nil ||
        viewModel.fetchedRedditPost != nil ||
        viewModel.fetchedLinkedInContent != nil ||
        viewModel.fetchedMetadata != nil
    }
    
    // MARK: - Initialization
    
    init(viewModel: AddBookmarkViewModel, onSaved: (() -> Void)? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.onSaved = onSaved
        _selectedTab = .constant(.add)
    }
    
    // MARK: - Body
    
    var body: some View {
        NavigationStack {
            Form {
                basicInfoSection
                linkedinPreviewSection
                redditPreviewSection
                tweetPreviewSection
                detailsSection
                organizationSection
                tagsSection
                coverImageSection
                fileSection
                ocrSection
                
                if !viewModel.validationErrors.isEmpty {
                    validationErrorsSection
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(LanguageManager.shared.localized("addBookmark.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Spacer()
                        Button(LanguageManager.shared.localized("common.done")) {
                            hideKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
                
                toolbarContent
            }
            .onAppear {
                if viewModel.categories.isEmpty {
                    viewModel.loadCategories()
                }
            }
            // OCR Image Sheets
            .sheet(item: $activeOCRSheet) { sheet in
                switch sheet {
                case .picker:
                    ImagePickerView { image in
                        ocrImage = image
                        // Delay presentation of crop to avoid sheet collision
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            activeOCRSheet = .crop
                        }
                    }
                case .crop:
                    if let image = ocrImage {
                        ImageCropView(image: image) { croppedImage in
                            ocrImage = croppedImage
                            performOCR(on: croppedImage)
                        }
                    } else {
                        Color.black.onAppear { activeOCRSheet = nil }
                    }
                }
            }
            // Cover Image Sheets
            .sheet(item: $activeCoverSheet) { sheet in
                switch sheet {
                case .picker:
                    ImagePickerView { image in
                        coverImage = image
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            activeCoverSheet = .crop
                        }
                    }
                case .crop:
                    if let image = coverImage {
                        ImageCropView(image: image) { croppedImage in
                            coverImage = croppedImage
                        }
                    } else {
                        Color.black.onAppear { activeCoverSheet = nil }
                    }
                }
            }
            // Picker Sheets
            .sheet(isPresented: $showingCategoryPicker) {
                SelectionPickerSheet(
                    title: LanguageManager.shared.localized("addBookmark.field.category"),
                    items: buildCategoryItems(),
                    selectedId: viewModel.selectedCategoryId?.uuidString,
                    onSelect: { id in
                        viewModel.selectedCategoryId = id.flatMap { UUID(uuidString: $0) }
                    }
                )
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showingSourcePicker) {
                SelectionPickerSheet(
                    title: LanguageManager.shared.localized("addBookmark.field.source"),
                    items: buildSourceItems(),
                    selectedId: viewModel.selectedSource.rawValue,
                    onSelect: { id in
                        if let id = id, let source = BookmarkSource(rawValue: id) {
                            viewModel.selectedSource = source
                        }
                    }
                )
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView(reason: paywallReason)
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.pdf, .text, .plainText, .rtf],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        viewModel.selectedFileURL = url
                    }
                case .failure(let error):
                    Logger.app.logError("❌ [AddBookmarkView] File selection failed: \(error.localizedDescription)")
                }
            }
        }
    }
    
    // MARK: - Build Picker Items
    
    private func buildCategoryItems() -> [SelectionPickerItem] {
        var items: [SelectionPickerItem] = [
            SelectionPickerItem(
                id: nil,
                icon: "tray.fill",
                iconColor: .gray,
                title: LanguageManager.shared.localized("smart.inbox.title"),
                subtitle: LanguageManager.shared.localized("addBookmark.category.no_category_hint")
            )
        ]
        
        items += viewModel.categories.map { category in
            SelectionPickerItem(
                id: category.id.uuidString,
                icon: category.icon,
                iconColor: category.color,
                title: category.name,
                subtitle: nil
            )
        }
        
        return items
    }
    
    private func buildSourceItems() -> [SelectionPickerItem] {
        BookmarkSource.allCases.map { source in
            SelectionPickerItem(
                id: source.rawValue,
                source: source,
                iconColor: source.color,
                title: source.displayName,
                subtitle: source.sourceDescription
            )
        }
    }
    
    // MARK: - Hide Keyboard
    
    private func hideKeyboard() {
        focusedField = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    
    // MARK: - Sections
    
    private var basicInfoSection: some View {
        Section(LanguageManager.shared.localized("addBookmark.section.basic")) {
            TextField(LanguageManager.shared.localized("addBookmark.field.title"), text: $viewModel.title, axis: .vertical)
                .lineLimit(2...4)
                .focused($focusedField, equals: .title)
            
            HStack {
                TextField(LanguageManager.shared.localized("addBookmark.field.url"), text: $viewModel.url)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .url)
                
                Button {
                    pasteFromClipboard()
                } label: {
                    Image(systemName: "list.bullet.clipboard.fill")
                        .font(.title2)
                        .foregroundStyle(.primary)
                }.padding(4)

                if viewModel.isLinkedInURL(viewModel.url) {
                    SourceIconView(source: .linkedin, size: 22)
                        .transition(.scale.combined(with: .opacity))
                }

                if viewModel.isRedditURL(viewModel.url) {
                    SourceIconView(source: .reddit, size: 22)
                        .transition(.scale.combined(with: .opacity))
                }

                if TwitterService.shared.isTwitterURL(viewModel.url) {
                    SourceIconView(source: .twitter, size: 22)
                        .transition(.scale.combined(with: .opacity))
                }
                
                if viewModel.isLoadingMetadata {
                    ProgressView()
                        .progressViewStyle(.circular)
                } else if !viewModel.url.isEmpty && viewModel.isURLValid {
                    Button(action: {
                        Task { await viewModel.fetchMetadata() }
                    }) {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.primary)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.url)
            
            // Clear butonu - içerik varsa göster
            if hasAnyContent {
                Button(role: .destructive) {
                    clearAllContent()
                } label: {
                    HStack {
                        Image(systemName: "trash")
                        Text(LanguageManager.shared.localized("addBookmark.clearAll"))
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                }
            }
            
            if !viewModel.url.isEmpty && !viewModel.isURLValid {
                Label(LanguageManager.shared.localized("addBookmark.error.invalid_url"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
            
            if let linkedInContent = viewModel.fetchedLinkedInContent {
                Label(
                    LanguageManager.shared.localized("addBookmark.status.linkedin_fetched"),
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.cyan)
                .font(.caption)
                .accessibilityLabel(linkedInContent.title)
            } else if let redditPost = viewModel.fetchedRedditPost {
                Label(
                    LanguageManager.shared.localized("addBookmark.status.reddit_fetched"),
                    systemImage: "checkmark.circle.fill"
                )
                .foregroundStyle(.orange)
                .font(.caption)
                .accessibilityLabel(redditPost.title)
            } else if let tweet = viewModel.fetchedTweet {
                HStack(spacing: 6) {
                    Label(
                        LanguageManager.shared.localized(
                            tweet.isArticle
                                ? "addBookmark.status.article_fetched"
                                : "addBookmark.status.post_fetched"
                        ),
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(.secondary)

                    if viewModel.tweetImagesData.count > 0 {
                        Text(LanguageManager.shared.localized("addBookmark.status.images_count %lld", Int64(viewModel.tweetImagesData.count)))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            } else if let metadata = viewModel.fetchedMetadata, metadata.hasTitle {
                Label(LanguageManager.shared.localized("addBookmark.status.page_filled"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
        }
    }

    @ViewBuilder
    private var linkedinPreviewSection: some View {
        if let content = viewModel.fetchedLinkedInContent {
            Section {
                LinkedInPreviewView(post: content, imageData: viewModel.linkedInImageData)
            } header: {
                Label(LanguageManager.shared.localized("addBookmark.preview.linkedin"), systemImage: "link")
                    .foregroundStyle(.cyan)
            }
        }
    }

    @ViewBuilder
    private var redditPreviewSection: some View {
        if let post = viewModel.fetchedRedditPost {
            Section {
                RedditPreviewView(post: post, imagesData: viewModel.redditImagesData)
            } header: {
                Label(LanguageManager.shared.localized("addBookmark.preview.reddit"), systemImage: "bubble.left.and.bubble.right.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var tweetPreviewSection: some View {
        if let tweet = viewModel.fetchedTweet {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    // Başlık
                    HStack(spacing: 8) {
                        SourceIconView(source: .twitter, size: 20)
                        Text(
                            LanguageManager.shared.localized(
                                tweet.isArticle
                                    ? "addBookmark.preview.article"
                                    : "addBookmark.preview.post"
                            )
                        )
                        .font(.headline)
                        .foregroundStyle(.primary)
                        Spacer()
                        
                        // Görsel sayısı badge
                        if viewModel.tweetImagesData.count > 1 {
                            Text(LanguageManager.shared.localized("addBookmark.preview.images %lld", Int64(viewModel.tweetImagesData.count)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(Capsule())
                        }
                        
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    
                    Divider()
                    
                    // Yazar bilgisi
                    HStack(spacing: 12) {
                        if let avatarURL = tweet.authorAvatarURL {
                            AsyncImage(url: avatarURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().aspectRatio(contentMode: .fill)
                                default:
                                    avatarPlaceholder(for: tweet)
                                }
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())
                        } else {
                            avatarPlaceholder(for: tweet)
                        }
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tweet.authorName)
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            Text("@\(tweet.authorUsername)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer(minLength: 0)
                    }
                    
                    // Gönderi / makale metni
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tweet.text)
                            .font(.body)
                            .lineLimit(isTweetPreviewExpanded ? nil : 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if shouldShowPreviewExpandToggle(for: tweet) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isTweetPreviewExpanded.toggle()
                                }
                            } label: {
                                Text(
                                    LanguageManager.shared.localized(
                                        isTweetPreviewExpanded
                                            ? "addBookmark.preview.show_less"
                                            : "addBookmark.preview.read_more"
                                    )
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    
                    // ÇOKLU GÖRSEL GALERİ
                    if !viewModel.tweetImagesData.isEmpty {
                        tweetImagesGallery
                            .frame(maxWidth: .infinity)
                    } else if tweet.hasMedia {
                        // Görseller yükleniyor
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.gray.opacity(0.1))
                            .frame(maxWidth: .infinity)
                            .frame(height: 100)
                            .overlay {
                                VStack(spacing: 8) {
                                    ProgressView()
                                    Text(LanguageManager.shared.localized("addBookmark.loading.images %lld", Int64(tweet.mediaURLs.count)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                    }
                    
                    // İstatistikler
                    HStack(spacing: 20) {
                        Label(formatCount(tweet.likeCount), systemImage: "heart")
                        Label(formatCount(tweet.retweetCount), systemImage: "arrow.2.squarepath")
                        Label(formatCount(tweet.replyCount), systemImage: "bubble.right")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    
                    if let date = tweet.createdAt {
                        HStack {
                            Image(systemName: "calendar")
                            Text(date, style: .relative)
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .onChange(of: tweet.id) { _, _ in
                isTweetPreviewExpanded = false
            }
        }
    }

    private func shouldShowPreviewExpandToggle(for tweet: TwitterService.Tweet) -> Bool {
        tweet.isArticle ||
        tweet.text.count > 280 ||
        tweet.text.split(whereSeparator: \.isNewline).count > 6
    }

    private func galleryImageCell(
        _ image: UIImage,
        height: CGFloat,
        cornerRadius: CGFloat = 8,
        overflowCount: Int? = nil
    ) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipped()
            .overlay {
                if let overflowCount {
                    Color.black.opacity(0.5)
                    Text("+\(overflowCount)")
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
    
    @ViewBuilder
    private var tweetImagesGallery: some View {
        let images = viewModel.tweetImages
        
        if images.count == 1 {
            galleryImageCell(images[0], height: 200, cornerRadius: 12)
        } else if images.count == 2 {
            HStack(spacing: 4) {
                galleryImageCell(images[0], height: 150)
                galleryImageCell(images[1], height: 150)
            }
            .frame(maxWidth: .infinity)
        } else if images.count == 3 {
            HStack(spacing: 4) {
                galleryImageCell(images[0], height: 200)
                
                VStack(spacing: 4) {
                    galleryImageCell(images[1], height: 98)
                    galleryImageCell(images[2], height: 98)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
        } else if images.count >= 4 {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    galleryImageCell(images[0], height: 100)
                    galleryImageCell(images[1], height: 100)
                }
                HStack(spacing: 4) {
                    galleryImageCell(images[2], height: 100)
                    galleryImageCell(
                        images[3],
                        height: 100,
                        overflowCount: images.count > 4 ? images.count - 4 : nil
                    )
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
    
    private func avatarPlaceholder(for tweet: TwitterService.Tweet) -> some View {
        Circle()
            .fill(Color(.tertiarySystemFill))
            .frame(width: 44, height: 44)
            .overlay {
                Text(String(tweet.authorName.prefix(1)).uppercased())
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
    }
    
    private func formatCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000)
        } else if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        }
        return "\(count)"
    }
    
    private var detailsSection: some View {
        Section(LanguageManager.shared.localized("addBookmark.section.notes")) {
            TextField(LanguageManager.shared.localized("addBookmark.field.notes"), text: $viewModel.note, axis: .vertical)
                .autocapitalization(.none)
                .autocorrectionDisabled()
                .lineLimit(3...10)
                .focused($focusedField, equals: .note)
        }
    }
    
    // MARK: - Organization Section
    
    private var organizationSection: some View {
        Section(LanguageManager.shared.localized("addBookmark.section.organization")) {
            // Kategori Seçici
            SelectionRowButton(
                icon: viewModel.selectedCategoryId.flatMap { id in
                    viewModel.categories.first { $0.id == id }?.icon
                } ?? "folder.fill",
                iconColor: viewModel.selectedCategoryId.flatMap { id in
                    viewModel.categories.first { $0.id == id }?.color
                } ?? .gray,
                label: LanguageManager.shared.localized("addBookmark.field.category"),
                value: viewModel.selectedCategoryId.flatMap { id in
                    viewModel.categories.first { $0.id == id }?.name
                } ?? LanguageManager.shared.localized("smart.inbox.title")
            ) {
                showingCategoryPicker = true
            }
            
            // Kaynak Seçici
            SelectionRowButton(
                source: viewModel.selectedSource,
                iconColor: viewModel.selectedSource.color,
                label: LanguageManager.shared.localized("addBookmark.field.source"),
                value: viewModel.selectedSource.displayName
            ) {
                showingSourcePicker = true
            }
        }
    }
    
    private var tagsSection: some View {
        Section {
            TextField(LanguageManager.shared.localized("addBookmark.tags.placeholder"), text: $viewModel.tagsInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .tags)
        } header: {
            Text(LanguageManager.shared.localized("addBookmark.section.tags"))
        } footer: {
            Text(LanguageManager.shared.localized("addBookmark.tags.hint"))
        }
    }
    
    // MARK: - Cover Image Section (Bookmark Kapak Görseli)
    
    private var coverImageSection: some View {
        Section {
            if let image = coverImage {
                VStack(spacing: 12) {
                    // Görsel önizleme
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 160)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color(.separator), lineWidth: 1)
                        )
                    
                    // Aksiyonlar
                    HStack(spacing: 16) {
                        Button {
                            activeCoverSheet = .crop
                        } label: {
                            Label(LanguageManager.shared.localized("addBookmark.coverImage.edit"), systemImage: "crop")
                                .font(.subheadline)
                        }
                        
                        Spacer()
                        
                        Button {
                            activeCoverSheet = .picker
                        } label: {
                            Label(LanguageManager.shared.localized("addBookmark.coverImage.change"), systemImage: "arrow.triangle.2.circlepath.camera")
                                .font(.subheadline)
                        }
                        
                        Spacer()
                        
                        Button(role: .destructive) {
                            withAnimation {
                                coverImage = nil
                            }
                        } label: {
                            Label(LanguageManager.shared.localized("addBookmark.coverImage.remove"), systemImage: "trash")
                                .font(.subheadline)
                        }
                    }
                }
                .padding(.vertical, 4)
            } else {
                // Görsel ekleme butonu
                Button {
                    activeCoverSheet = .picker
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "photo.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(
                                LinearGradient(
                                    colors: [.blue, .purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LanguageManager.shared.localized("addBookmark.coverImage.add"))
                                .font(.body)
                                .fontWeight(.medium)
                                .foregroundStyle(.primary)
                            
                            Text(LanguageManager.shared.localized("addBookmark.coverImage.hint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.blue)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Label(LanguageManager.shared.localized("addBookmark.section.coverImage"), systemImage: "photo.on.rectangle")
        } footer: {
            if coverImage == nil {
                Text(LanguageManager.shared.localized("addBookmark.coverImage.footer"))
            }
        }
    }
    
    // MARK: - File Section (Doküman Seçme)
    
    private var fileSection: some View {
        Section {
            if let fileName = viewModel.fileName {
                VStack(spacing: 12) {
                    HStack(spacing: 14) {
                        Image(systemName: viewModel.fileExtension == "pdf" ? "doc.richtext.fill" : "doc.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fileName)
                                .font(.body)
                                .fontWeight(.medium)
                                .lineLimit(1)
                            
                            if let fileSize = viewModel.fileSize {
                                Text(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        
                        Spacer()
                        
                        if viewModel.isProcessingFile {
                            ProgressView()
                        } else {
                            Button(role: .destructive) {
                                withAnimation {
                                    viewModel.selectedFileURL = nil
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    
                    if viewModel.fileExtension == "pdf" && !viewModel.isProcessingFile {
                        Text(LanguageManager.shared.localized("addBookmark.file.pdf_processed"))
                            .font(.caption2)
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
            } else {
                Button {
                    if UsageLimitService.shared.isFeatureAllowed(.documents) {
                        showingFileImporter = true
                    } else {
                        paywallReason = .document
                        showingPaywall = true
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "doc.badge.plus")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(
                                LinearGradient(
                                    colors: [Color.emerald, .teal],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LanguageManager.shared.localized("addBookmark.file.add"))
                                .font(.body)
                                .fontWeight(.medium)
                                .foregroundStyle(.primary)
                            
                            Text(LanguageManager.shared.localized("addBookmark.file.hint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.emerald)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Label(LanguageManager.shared.localized("addBookmark.section.file"), systemImage: "doc.on.doc")
        } footer: {
            if viewModel.fileName == nil {
                Text(LanguageManager.shared.localized("addBookmark.file.footer"))
            }
        }
    }
    
    // MARK: - OCR Section (Metin Çıkarma)
    
    private var ocrSection: some View {
        Section {
            if let image = ocrImage {
                VStack(spacing: 12) {
                    // Görsel önizleme
                    HStack(spacing: 12) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 80, height: 80)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        
                        VStack(alignment: .leading, spacing: 4) {
                            if isProcessingOCR {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                    Text(LanguageManager.shared.localized("addBookmark.ocr.processing"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Label(LanguageManager.shared.localized("addBookmark.ocr.completed"), systemImage: "checkmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.green)
                                
                                Text(LanguageManager.shared.localized("addBookmark.ocr.completedHint"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        
                        Spacer()
                    }
                    
                    // Aksiyonlar
                    HStack(spacing: 16) {
                        Button {
                            activeOCRSheet = .crop
                        } label: {
                            Label(LanguageManager.shared.localized("addBookmark.ocr.recrop"), systemImage: "crop")
                                .font(.subheadline)
                        }
                        
                        Spacer()
                        
                        Button(role: .destructive) {
                            withAnimation {
                                ocrImage = nil
                            }
                        } label: {
                            Label(LanguageManager.shared.localized("addBookmark.ocr.remove"), systemImage: "trash")
                                .font(.subheadline)
                        }
                    }
                }
                .padding(.vertical, 4)
            } else {
                // OCR ekleme butonu
                Button {
                    if UsageLimitService.shared.isFeatureAllowed(.ocr) {
                        activeOCRSheet = .picker
                    } else {
                        paywallReason = .ocr
                        showingPaywall = true
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "doc.text.viewfinder")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(
                                LinearGradient(
                                    colors: [.orange, .red],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(LanguageManager.shared.localized("addBookmark.ocr.add"))
                                .font(.body)
                                .fontWeight(.medium)
                                .foregroundStyle(.primary)
                            
                            Text(LanguageManager.shared.localized("addBookmark.ocr.hint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.orange)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Label(LanguageManager.shared.localized("addBookmark.section.ocr"), systemImage: "text.viewfinder")
        } footer: {
            if ocrImage == nil {
                Text(LanguageManager.shared.localized("addBookmark.ocr.footer"))
            }
        }
    }
    
    private var validationErrorsSection: some View {
        Section {
            ForEach(viewModel.validationErrors, id: \.self) { error in
                Label(error, systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.subheadline)
            }
        } header: {
            Text(LanguageManager.shared.localized("addBookmark.errors")).foregroundStyle(.red)
        }
    }
    
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                onSaved?()
            } label: {
                Image(systemName: "chevron.left")
                    .fontWeight(.semibold)
                    .font(.body)
            }
        }
        
        ToolbarItem(placement: .confirmationAction) {
            Button(LanguageManager.shared.localized("common.save")) { saveBookmark() }
                .disabled(!viewModel.isValid || viewModel.isSaving)
                .fontWeight(.semibold)
        }
    }
    
    // MARK: - Actions
    
    private func saveBookmark() {
        // PRO Kontrolü - Bookmark Sınırı
        if !UsageLimitService.shared.canAddBookmark(context: modelContext) {
            paywallReason = .bookmarkLimit
            showingPaywall = true
            return
        }
        
        // Cover image öncelikli, yoksa tweet/platform görseli
        let coverImageData = coverImage?.jpegData(compressionQuality: 0.8)
        let finalImageData = coverImageData ?? viewModel.tweetImagesData.first
        
        Task {
            if await viewModel.saveBookmark(withImage: finalImageData, extractedText: ocrExtractedText) {
                onSaved?()
                dismiss()
            }
        }
    }
    
    private func performOCR(on image: UIImage) {
        isProcessingOCR = true
        
        Task {
            do {
                let result = try await OCRService.shared.recognizeText(from: image)
                
                await MainActor.run {
                    // Akıllı başlık önerisini kullan
                    if viewModel.title.isEmpty, let suggested = result.suggestedTitle {
                        viewModel.title = suggested
                    }
                    
                    // Temizlenmiş metni notlara ekle ve gerçek OCR metnini sakla
                    if !result.cleanText.isEmpty {
                        if let existingOCR = ocrExtractedText, !existingOCR.isEmpty {
                            ocrExtractedText = existingOCR + "\n\n---\n\n" + result.cleanText
                        } else {
                            ocrExtractedText = result.cleanText
                        }
                    }
                    if viewModel.note.isEmpty {
                        viewModel.note = result.cleanText
                    } else {
                        // Var olan notun sonuna ekle
                        viewModel.note += "\n\n---\n\n" + result.cleanText
                    }
                    
                    isProcessingOCR = false
                }
            } catch {
                await MainActor.run {
                    Logger.app.logError("❌ OCR Error: \(error.localizedDescription)")
                    isProcessingOCR = false
                }
            }
        }
    }
    
    private func pasteFromClipboard() {
        if let pastedString = UIPasteboard.general.string {
            viewModel.url = pastedString
        }
    }
    
    private func clearAllContent() {
        withAnimation(.easeInOut(duration: 0.2)) {
            viewModel.clearAll()
            ocrExtractedText = nil
            isTweetPreviewExpanded = false
        }
    }
    
    enum Field: Hashable {
        case title, url, note, tags
    }
}

// MARK: - Selection Picker Item

struct SelectionPickerItem: Identifiable {
    let id: String?
    var icon: String?
    var emoji: String?
    var source: BookmarkSource?
    let iconColor: Color
    let title: String
    let subtitle: String?
    
    init(id: String?, icon: String, iconColor: Color, title: String, subtitle: String?) {
        self.id = id
        self.icon = icon
        self.emoji = nil
        self.source = nil
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
    }
    
    init(id: String?, emoji: String, iconColor: Color, title: String, subtitle: String?) {
        self.id = id
        self.icon = nil
        self.emoji = emoji
        self.source = nil
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
    }

    init(id: String?, source: BookmarkSource, iconColor: Color, title: String, subtitle: String?) {
        self.id = id
        self.icon = nil
        self.emoji = nil
        self.source = source
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
    }
}

// MARK: - Selection Picker Sheet (Ortak Tasarım)

struct SelectionPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    
    let title: String
    let items: [SelectionPickerItem]
    let selectedId: String?
    let onSelect: (String?) -> Void
    
    var body: some View {
        NavigationStack {
            List {
                ForEach(items) { item in
                    Button {
                        onSelect(item.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            // İkon, Logo veya Emoji
                            if let source = item.source {
                                SourceIconView(source: source, size: 36)
                                    .frame(width: 40, height: 40)
                            } else {
                                Group {
                                    if let icon = item.icon {
                                        Image(systemName: icon)
                                            .font(.body)
                                            .foregroundStyle(.white)
                                    } else if let emoji = item.emoji {
                                        Text(emoji)
                                            .font(.title3)
                                    }
                                }
                                .frame(width: 40, height: 40)
                                .background(item.icon != nil ? item.iconColor : item.iconColor.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            
                            // Başlık ve Alt başlık
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.body)
                                    .fontWeight(.medium)
                                    .foregroundStyle(.primary)
                                
                                if let subtitle = item.subtitle {
                                    Text(subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            
                            Spacer()
                            
                            // Seçim işareti
                            if selectedId == item.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.blue)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LanguageManager.shared.localized("common.done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - Selection Row Button (Tekrar Kullanılabilir)

struct SelectionRowButton: View {
    var icon: String?
    var emoji: String?
    var source: BookmarkSource?
    let iconColor: Color
    let label: String
    let value: String
    let action: () -> Void
    
    init(icon: String, iconColor: Color, label: String, value: String, action: @escaping () -> Void) {
        self.icon = icon
        self.emoji = nil
        self.source = nil
        self.iconColor = iconColor
        self.label = label
        self.value = value
        self.action = action
    }
    
    init(emoji: String, iconColor: Color, label: String, value: String, action: @escaping () -> Void) {
        self.icon = nil
        self.emoji = emoji
        self.source = nil
        self.iconColor = iconColor
        self.label = label
        self.value = value
        self.action = action
    }

    init(source: BookmarkSource, iconColor: Color, label: String, value: String, action: @escaping () -> Void) {
        self.icon = nil
        self.emoji = nil
        self.source = source
        self.iconColor = iconColor
        self.label = label
        self.value = value
        self.action = action
    }
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                // İkon
                if let source = source {
                    SourceIconView(source: source, size: 32)
                } else {
                    Group {
                        if let icon = icon {
                            Image(systemName: icon)
                                .font(.body)
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(iconColor)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else if let emoji = emoji {
                            Text(emoji)
                                .font(.title3)
                                .frame(width: 32, height: 32)
                                .background(iconColor.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                
                // Label ve Değer
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    
                    Text(value)
                        .font(.body)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)
                }
                
                Spacer()
                
                // Chevron
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - BookmarkSource Extension

extension BookmarkSource {
    var sourceDescription: String? {
        switch self {
        case .twitter: return LanguageManager.shared.localized("source.twitter.description")
        case .reddit: return LanguageManager.shared.localized("source.reddit.description")
        case .linkedin: return LanguageManager.shared.localized("source.linkedin.description")
        case .medium: return LanguageManager.shared.localized("source.medium.description")
        case .youtube: return LanguageManager.shared.localized("source.youtube.description")
        case .instagram: return LanguageManager.shared.localized("source.instagram.description")
        case .github: return LanguageManager.shared.localized("source.github.description")
        case .article: return LanguageManager.shared.localized("source.article.description")
        case .document: return LanguageManager.shared.localized("source.document.description")
        case .manual: return LanguageManager.shared.localized("source.manual.description")
        case .other: return nil
        }
    }
}

#Preview {
    AddBookmarkView(
        viewModel: AddBookmarkViewModel(
            repository: PreviewMockRepository.shared,
            categoryRepository: PreviewMockCategoryRepository.shared
        )
    )
}
