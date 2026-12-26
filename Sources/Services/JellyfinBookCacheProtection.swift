import Foundation

enum JellyfinBookCacheProtection {
    static let fileProtection: FileProtectionType = .completeUntilFirstUserAuthentication

    static func apply(to url: URL, fileManager: FileManager = .default) throws {
        try fileManager.setAttributes([.protectionKey: fileProtection], ofItemAtPath: url.path)
    }
}