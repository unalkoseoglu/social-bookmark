import XCTest

final class SessionStoreSingletonTests: XCTestCase {
    private var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Social BookmarkTests
            .deletingLastPathComponent() // repo root
    }

    func testNoDirectSessionStoreInitializationOutsidePreviews() throws {
        let appSourcesURL = repoRootURL.appendingPathComponent("Social Bookmark")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: appSourcesURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Could not enumerate \(appSourcesURL.path)")
            return
        }

        var violations: [String] = []
        var scannedFileCount = 0

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "swift" else { continue }
            scannedFileCount += 1

            let content = try String(contentsOf: fileURL, encoding: .utf8)
            let relativePath = fileURL.path.replacingOccurrences(of: repoRootURL.path + "/", with: "")
            let matches = findDisallowedSessionStoreInits(in: content, relativePath: relativePath)
            violations.append(contentsOf: matches)
        }

        XCTAssertGreaterThan(scannedFileCount, 0, "Expected to scan Swift source files under Social Bookmark/")
        XCTAssertTrue(
            violations.isEmpty,
            "Found disallowed SessionStore() initialization outside previews:\n" + violations.joined(separator: "\n")
        )
    }

    func testMainTabViewUsesInjectedOrSharedSessionStore() throws {
        let mainTabURL = repoRootURL
            .appendingPathComponent("Social Bookmark")
            .appendingPathComponent("Views")
            .appendingPathComponent("Common")
            .appendingPathComponent("MainTabView.swift")

        let content = try String(contentsOf: mainTabURL, encoding: .utf8)
        let matches = findDisallowedSessionStoreInits(
            in: content,
            relativePath: "Social Bookmark/Views/Common/MainTabView.swift"
        )
        XCTAssertTrue(matches.isEmpty, "MainTabView.swift must not instantiate SessionStore(): \(matches)")

        for structName in ["MainTabView", "MainTabViewiOS18", "MainTabViewLegacy"] {
            XCTAssertTrue(
                content.contains("struct \(structName): View"),
                "Expected \(structName) in MainTabView.swift"
            )
        }

        let envObjectCount = content.components(separatedBy: "@EnvironmentObject private var sessionStore: SessionStore").count - 1
        XCTAssertEqual(
            envObjectCount,
            3,
            "All three MainTabView variants should use @EnvironmentObject private var sessionStore: SessionStore"
        )
    }

    private func findDisallowedSessionStoreInits(in source: String, relativePath: String) -> [String] {
        let lines = source.components(separatedBy: .newlines)
        var results: [String] = []
        var inPreviewBlock = false
        var waitingForPreviewBrace = false
        var previewBraceDepth = 0

        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }

            // Strip trailing line comment for matching and brace counting
            let code = stripLineComment(from: rawLine)
            let codeTrimmed = code.trimmingCharacters(in: .whitespaces)

            if !inPreviewBlock && !waitingForPreviewBrace {
                if codeTrimmed.hasPrefix("#Preview") || codeTrimmed.contains("PreviewProvider") {
                    let openCount = code.filter { $0 == "{" }.count
                    let closeCount = code.filter { $0 == "}" }.count
                    if openCount > 0 {
                        let depth = openCount - closeCount
                        if depth > 0 {
                            inPreviewBlock = true
                            previewBraceDepth = depth
                        }
                    } else {
                        waitingForPreviewBrace = true
                    }
                    continue
                }
            } else if waitingForPreviewBrace {
                let openCount = code.filter { $0 == "{" }.count
                let closeCount = code.filter { $0 == "}" }.count
                if openCount > 0 {
                    waitingForPreviewBrace = false
                    let depth = openCount - closeCount
                    if depth > 0 {
                        inPreviewBlock = true
                        previewBraceDepth = depth
                    }
                }
                continue
            } else if inPreviewBlock {
                let openCount = code.filter { $0 == "{" }.count
                let closeCount = code.filter { $0 == "}" }.count
                previewBraceDepth += openCount - closeCount
                if previewBraceDepth <= 0 {
                    inPreviewBlock = false
                    previewBraceDepth = 0
                }
                continue
            }

            guard code.contains("SessionStore()") else { continue }

            // Allow the singleton definition itself in SessionStore.swift
            if relativePath == "Social Bookmark/Core/Auth/SessionStore.swift"
                && codeTrimmed == "static let shared = SessionStore()" {
                continue
            }

            results.append("\(relativePath):\(index + 1): \(trimmed)")
        }

        return results
    }

    private func stripLineComment(from line: String) -> String {
        var inString = false
        var previous: Character?
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\"" && previous != "\\" {
                inString.toggle()
            } else if !inString && c == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                return String(chars[0..<i])
            }
            previous = c
            i += 1
        }
        return line
    }
}
