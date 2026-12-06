//
//  PreviewMockCategoryRepository.swift
//  Social Bookmark
//
//  Created by Ünal Köseoğlu on 14.12.2025.
//


import Foundation
import OSLog

/// Preview ve test için mock category repository
final class PreviewMockCategoryRepository: CategoryRepositoryProtocol {
    static let shared = PreviewMockCategoryRepository()
    
    private init() {
        createDefaultsIfNeeded()
    }
    
    private var categories: [Category] = []
    
    func fetchAll() -> [Category] {
        categories.sorted { $0.order < $1.order }
    }
    
    func fetch(by id: UUID) -> Category? {
        categories.first { $0.id == id }
    }
    
    func create(_ category: Category) throws {
        category.order = categories.count
        categories.append(category)
        Logger.repository.logDebug("✅ Mock: Created category - \(category.name)")
    }
    
    func update(_ category: Category) {
        Logger.repository.logDebug("✅ Mock: Updated category - \(category.name)")
    }
    
    func delete(_ category: Category) {
        categories.removeAll { $0.id == category.id }
        Logger.repository.logDebug("✅ Mock: Deleted category - \(category.name)")
    }
    
    func bookmarkCount(for categoryId: UUID) -> Int {
        // Mock için rastgele sayı
        Int.random(in: 0...15)
    }
    
    var count: Int {
        categories.count
    }
    
    func createDefaultsIfNeeded() {
        guard categories.isEmpty else { return }
        categories = Category.createDefaults()
        Logger.repository.logDebug("✅ Mock: Created \(categories.count) default categories")
    }
}