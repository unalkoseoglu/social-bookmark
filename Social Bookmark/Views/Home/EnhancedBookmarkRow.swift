//
//  EnhancedBookmarkRow.swift
//  Social Bookmark
//
//  AsyncImage ile native lazy loading
//  Main thread'i bloke etmez
//

import SwiftUI

struct EnhancedBookmarkRow: View {
    let bookmark: BookmarkDisplayModel
    
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var scaledThumbnailSize: CGFloat = 72
    
    private var thumbnailSize: CGFloat {
        if dynamicTypeSize.isAccessibilitySize {
            return 64
        }
        return min(scaledThumbnailSize, 96)
    }
    
    // MARK: - Body
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Thumbnail
            thumbnailView
            
            // Content
            VStack(alignment: .leading, spacing: 6) {
                // Title
                Text(bookmark.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                
                // Content
                Text(bookmark.contentPreview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(bookmark.isDomainPreview ? 1 : 2)
                    .truncationMode(bookmark.isDomainPreview ? .middle : .tail)
                
                // Meta info
                metaInfoView
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
    
    // MARK: - Meta Info
    
    private var hasSecondaryMeta: Bool {
        !bookmark.relativeDate.isEmpty || bookmark.isFavorite || ((bookmark.imageUrls?.count ?? 0) > 1)
    }
    
    @ViewBuilder
    private var metaInfoView: some View {
        if let categoryName = bookmark.categoryName {
            ViewThatFits(in: .horizontal) {
                // 1. Tek satır: kaynak • tarih • ★ [• görsel] … kategori kapsülü
                HStack(spacing: 6) {
                    metaPrimaryItems(fixedHorizontal: true)
                    Spacer(minLength: 6)
                    categoryCapsule(categoryName)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                
                // 2. Yer yetmezse: üstte meta öğeleri (gerekirse iki satıra bölünür), altta kategori kapsülü
                VStack(alignment: .leading, spacing: 4) {
                    metaPrimaryRow
                    categoryCapsule(categoryName)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            metaPrimaryRow
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    
    private var metaPrimaryRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                metaPrimaryItems(fixedHorizontal: true)
            }
            
            stackedMetaPrimaryItems
        }
    }
    
    @ViewBuilder
    private func metaPrimaryItems(fixedHorizontal: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: bookmark.source.systemIcon)
                .font(.caption2)
                .foregroundStyle(bookmark.source.color)
            
            if fixedHorizontal {
                Text(bookmark.source.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(bookmark.source.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        
        if !bookmark.relativeDate.isEmpty {
            metaSeparator(fixedHorizontal: fixedHorizontal)
            if fixedHorizontal {
                Text(bookmark.relativeDate)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(bookmark.relativeDate)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        
        if bookmark.isFavorite {
            metaSeparator(fixedHorizontal: fixedHorizontal)
            Image(systemName: "star.fill")
                .font(.caption2)
                .foregroundStyle(.yellow)
        }
        
        if let imageUrls = bookmark.imageUrls, imageUrls.count > 1 {
            metaSeparator(fixedHorizontal: fixedHorizontal)
            HStack(spacing: 2) {
                Image(systemName: "photo.stack")
                    .font(.caption2)
                if fixedHorizontal {
                    Text("\(imageUrls.count)")
                        .font(.caption2)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text("\(imageUrls.count)")
                        .font(.caption2)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.secondary)
        }
    }
    
    private var stackedMetaPrimaryItems: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: bookmark.source.systemIcon)
                    .font(.caption2)
                    .foregroundStyle(bookmark.source.color)
                Text(bookmark.source.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            
            if hasSecondaryMeta {
                HStack(spacing: 6) {
                    if !bookmark.relativeDate.isEmpty {
                        Text(bookmark.relativeDate)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.85)
                    }
                    
                    if bookmark.isFavorite {
                        if !bookmark.relativeDate.isEmpty {
                            metaSeparator(fixedHorizontal: false)
                        }
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                    }
                    
                    if let imageUrls = bookmark.imageUrls, imageUrls.count > 1 {
                        if !bookmark.relativeDate.isEmpty || bookmark.isFavorite {
                            metaSeparator(fixedHorizontal: false)
                        }
                        HStack(spacing: 2) {
                            Image(systemName: "photo.stack")
                                .font(.caption2)
                            Text("\(imageUrls.count)")
                                .font(.caption2)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func metaSeparator(fixedHorizontal: Bool) -> some View {
        if fixedHorizontal {
            Text("•")
                .font(.caption2)
                .foregroundStyle(.quaternary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        } else {
            Text("•")
                .font(.caption2)
                .foregroundStyle(.quaternary)
                .lineLimit(1)
        }
    }
    
    private func categoryCapsule(_ name: String) -> some View {
        Text(name)
            .font(.caption2)
            .fontWeight(.medium)
            .foregroundStyle(bookmark.categoryColor)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(bookmark.categoryColor.opacity(0.15))
            .clipShape(Capsule())
    }
    
    // MARK: - Thumbnail View
    
    @ViewBuilder
    private var thumbnailView: some View {
        BookmarkThumbnailView(
            imageData: bookmark.imageData,
            imageUrl: bookmark.imageUrls?.first,
            source: bookmark.source,
            size: thumbnailSize,
            cornerRadius: 12,
            onRemoteImageFailure: { failedURL in
                MissingImageRecoveryService.shared.scheduleRecoveryIfNeeded(bookmarkId: bookmark.id, failedURL: failedURL)
            }
        )
    }
}

/// HomeView ve Podcast Stüdyo satırlarında paylaşılan küçük önizleme/ikon bileşeni.
struct BookmarkThumbnailView: View {
    let imageData: Data?
    let imageUrl: String?
    let source: BookmarkSource
    let size: CGFloat
    var cornerRadius: CGFloat = 12
    var onRemoteImageFailure: ((String) -> Void)? = nil

    var body: some View {
        Group {
            if let imageData,
               let uiImage = UIImage(data: imageData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else if let imageUrl {
                CachedAsyncImage(url: imageUrl) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    ZStack {
                        Color(.systemGray6)
                        ProgressView()
                            .scaleEffect(0.6)
                    }
                } failure: {
                    fallbackIcon
                } onFailure: {
                    onRemoteImageFailure?(imageUrl)
                }
            } else {
                fallbackIcon
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Color(.systemGray5), lineWidth: 0.5)
        )
    }

    private var fallbackIcon: some View {
        ZStack {
            source.color.opacity(0.15)
            Image(systemName: source.systemIcon)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.42, height: size * 0.42)
                .foregroundStyle(source.color)
        }
    }
}

// MARK: - Preview

#Preview("With Image") {
    List {
        EnhancedBookmarkRow(
            bookmark: BookmarkDisplayModel(
                bookmark: Bookmark(
                    title: "SwiftUI ile Modern iOS Uygulama Geliştirme Rehberi",
                    url: "https://developer.apple.com/swiftui",
                    note: "Apple'ın modern UI framework'ü SwiftUI ile ilgili kapsamlı dokümantasyon.",
                    source: .article,
                    isRead: false,
                    tags: ["Swift", "iOS", "SwiftUI"]
                )
            )
        )
        
        EnhancedBookmarkRow(
            bookmark: BookmarkDisplayModel(
                bookmark: Bookmark(
                    title: "Kısa başlık",
                    url: nil,
                    note: "",
                    source: .twitter,
                    isRead: true,
                    tags: []
                )
            )
        )
    }
}
