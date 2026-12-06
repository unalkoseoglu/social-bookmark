
import OSLog

extension Logger {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.app"
    
    /// Authentication related logs
    static let auth = Logger(subsystem: subsystem, category: "Auth")
    
    /// Keychain operations
    static let keychain = Logger(subsystem: subsystem, category: "Keychain")
    
    /// App lifecycle logs
    static let app = Logger(subsystem: subsystem, category: "App")
    
    /// Sync operations
    static let sync = Logger(subsystem: subsystem, category: "Sync")
    
    /// Network operations
    static let network = Logger(subsystem: subsystem, category: "Network")
    
    /// Repository operations
    static let repository = Logger(subsystem: subsystem, category: "Repository")
    
    /// Share Extension logs
    static let share = Logger(subsystem: subsystem, category: "ShareExtension")

    // MARK: - String-based helpers
    // Accept any interpolated value (optionals, errors, enums) without
    // OSLog's interpolation restrictions. Strings are logged as private.

    /// Debug-only message; compiled out of release builds.
    func logDebug(_ message: @autoclosure () -> String) {
        #if DEBUG
        let text = message()
        self.debug("\(text, privacy: .private)")
        #endif
    }

    func logWarning(_ message: @autoclosure () -> String) {
        let text = message()
        self.warning("\(text, privacy: .private)")
    }

    func logError(_ message: @autoclosure () -> String) {
        let text = message()
        self.error("\(text, privacy: .private)")
    }
}
