import UIKit
import XCTest

/// Kodda kullanılan her çeviri anahtarının 7 dilde de bulunduğunu ve biçim
/// yer tutucularının (`%@`, `%lld`) İngilizce metinle eşleştiğini denetler.
/// Kaynak dosyaları okuduğu için yalnız simülatörde çalışır.
final class LocalizationCompletenessTests: XCTestCase {
    private static let languages = ["en", "tr", "ar", "de", "ko", "zh-Hans", "zh-Hant"]

    /// Çeviri anahtarı biçiminde olup çeviri olmayan, `return` ile dönen sabitler.
    private static let nonLocalizedLiterals: Set<String> = []

    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("Social Bookmark").path),
            "Kaynak dosyalar bu cihazdan okunamıyor"
        )
    }

    func testEveryKeyUsedInAppExistsInAllLanguages() throws {
        let tables = try loadTables(directory: "Social Bookmark", table: "Localizable")
        let source = try readSource(directories: ["Social Bookmark"])
        let known = Set(tables.values.flatMap(\.keys))

        // Bir dilde bile tanımlı olan ve kodda geçen anahtarlar.
        var used = Set(matches(#""((?:[^"\\\n]|\\.)*)""#, in: source)).intersection(known)

        // Hiçbir dilde tanımlı olmasa bile çeviri çağrısına doğrudan verilen anahtarlar.
        let key = #""([a-zA-Z_]+(?:\.[a-zA-Z0-9_]+)+(?: %(?:@|lld))*)""#
        used.formUnion(matches(#"\b(?:localized\w*|NSLocalizedString|LocalizedStringKey)\(\s*"# + key, in: source))
        used.formUnion(matches(#"String\(\s*localized:\s*"# + key, in: source))
        used.formUnion(matches(#"\bText\(\s*"# + key, in: source).filter { isKeyLike($0, known: known) })

        // Anahtar döndüren `switch` dalları (örn. AuthService, AppLanguage).
        used.formUnion(matches(#"\breturn\s+"# + key, in: source).filter { isKeyLike($0, known: known) })

        XCTAssertGreaterThan(used.count, 500, "Kaynak taraması beklenenden az anahtar buldu")
        assertComplete(keys: used, tables: tables)
    }

    /// `"smart.\(rawValue).title"` gibi çalışma anında kurulan anahtarları da kapsar.
    func testEveryEnglishKeyExistsInAllLanguages() throws {
        let tables = try loadTables(directory: "Social Bookmark", table: "Localizable")
        assertComplete(keys: Set(try XCTUnwrap(tables["en"]).keys), tables: tables)
    }

    func testEveryKeyUsedInExtensionsExistsInAllLanguages() throws {
        let tables = try loadTables(directory: "BookmarkShareExtension", table: "ShareExtension")
        let source = try readSource(directories: ["BookmarkShareExtension", "BookmarkActionExtension"])
        let used = Set(matches(#""(extension\.[a-zA-Z0-9_.]+)""#, in: source))

        XCTAssertFalse(used.isEmpty)
        assertComplete(keys: used, tables: tables)
    }

    func testPlaceholdersMatchEnglish() throws {
        for (directory, table) in [("Social Bookmark", "Localizable"), ("BookmarkShareExtension", "ShareExtension")] {
            let tables = try loadTables(directory: directory, table: table)
            let english = try XCTUnwrap(tables["en"])

            for language in Self.languages where language != "en" {
                for (key, value) in tables[language] ?? [:] {
                    guard let reference = english[key] else { continue }
                    XCTAssertEqual(
                        placeholders(in: value), placeholders(in: reference),
                        "\(language)/\(table): \(key) yer tutucuları İngilizce ile eşleşmiyor"
                    )
                }
            }
        }
    }

    func testPlaceholderParserHandlesReorderingAndPercentSigns() {
        XCTAssertEqual(placeholders(in: "%2$@ · %1$lld"), placeholders(in: "%lld · %@"))
        XCTAssertNotEqual(placeholders(in: "%@ %lld"), placeholders(in: "%lld %@"))
        XCTAssertNotEqual(placeholders(in: "%lld"), placeholders(in: "%lld %@"))
        XCTAssertEqual(placeholders(in: "%%%lld"), placeholders(in: "%lld%%"))
    }

    // MARK: - Helpers

    private func assertComplete(
        keys: Set<String>,
        tables: [String: [String: String]],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for language in Self.languages {
            let missing = keys
                .filter { (tables[language]?[$0] ?? "").isEmpty }
                .sorted()
            XCTAssertTrue(
                missing.isEmpty,
                "\(language) dilinde eksik anahtarlar: \(missing.joined(separator: ", "))",
                file: file,
                line: line
            )
        }
    }

    /// Ad alanı bilinen ve SF Symbol adı olmayan sabitler çeviri anahtarı sayılır.
    private func isKeyLike(_ literal: String, known: Set<String>) -> Bool {
        guard !known.contains(literal) else { return true }
        let namespace = literal.prefix { $0 != "." } + "."
        return known.contains { $0.hasPrefix(namespace) }
            && UIImage(systemName: literal) == nil
            && !literal.hasSuffix(".com")
            && !Self.nonLocalizedLiterals.contains(literal)
    }

    /// Argüman sırasına göre biçim türleri; `%1$@` gibi konumlu olanlar yerine oturtulur.
    private func placeholders(in format: String) -> [Int: String] {
        let regex = try! NSRegularExpression(pattern: #"%(?:%|(?:(\d+)\$)?[-+0# ]*\d*(?:\.\d+)?((?:ll|l)?[diuf]|@))"#)
        let text = format as NSString
        var next = 1
        var result: [Int: String] = [:]
        for match in regex.matches(in: format, range: NSRange(location: 0, length: text.length)) {
            guard match.range(at: 2).location != NSNotFound else { continue } // "%%"
            let position: Int
            if match.range(at: 1).location != NSNotFound {
                position = Int(text.substring(with: match.range(at: 1))) ?? 0
            } else {
                position = next
                next += 1
            }
            result[position] = text.substring(with: match.range(at: 2))
        }
        return result
    }

    private func matches(_ pattern: String, in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern)
        let source = text as NSString
        return regex
            .matches(in: text, range: NSRange(location: 0, length: source.length))
            .map { source.substring(with: $0.range(at: 1)) }
    }

    private func loadTables(directory: String, table: String) throws -> [String: [String: String]] {
        var tables: [String: [String: String]] = [:]
        for language in Self.languages {
            let url = projectRoot.appendingPathComponent("\(directory)/\(language).lproj/\(table).strings")
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            tables[language] = try XCTUnwrap(plist as? [String: String], "\(url.path) okunamadı")
        }
        return tables
    }

    private func readSource(directories: [String]) throws -> String {
        var source = ""
        for directory in directories {
            let root = projectRoot.appendingPathComponent(directory)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in files where url.pathExtension == "swift" {
                source += try String(contentsOf: url, encoding: .utf8) + "\n"
            }
        }
        return source
    }
}
