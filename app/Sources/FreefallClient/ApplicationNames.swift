import AppKit
import Foundation
import FreefallCore

enum ApplicationNames {
    enum Match: Equatable { case identity, localized, channelStripped }

    private static let channelSuffixes = [
        "(beta)", "(alpha)", "(preview)", "(canary)", "(nightly)", "(dev)", "(insiders)"
    ]

    static func stripChannel(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while true {
            let lower = s.lowercased()
            guard let suffix = channelSuffixes.first(where: { lower.hasSuffix($0) }) else { break }
            s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    static func match(_ query: String, url: URL) -> Match? {
        func equal(_ candidate: String?) -> Bool {
            candidate?.caseInsensitiveCompare(query) == .orderedSame
        }
        let stem = url.deletingPathExtension().lastPathComponent
        if equal(url.lastPathComponent) || equal(stem) { return .identity }
        guard let bundle = Bundle(url: url) else { return nil }
        if equal(bundle.bundleIdentifier) { return .identity }
        let keys = ["CFBundleDisplayName", "CFBundleName"]
        if keys.contains(where: { equal(bundle.infoDictionary?[$0] as? String) }) { return .identity }
        for key in keys {
            for tag in bundle.localizations {
                let value: String?
                if #available(macOS 15.4, *), tag != "Base" {
                    value = bundle.localizedString(forKey: key, value: nil, table: "InfoPlist",
                                                   localizations: [Locale.Language(identifier: tag)])
                } else {
                    value = bundle.url(forResource: tag, withExtension: "lproj")
                        .flatMap { Bundle(url: $0) }?.localizedString(forKey: key, value: nil, table: "InfoPlist")
                }
                if value != key, equal(value) { return .localized }
            }
        }
        let strippedQuery = stripChannel(query)
        guard !strippedQuery.isEmpty else { return nil }
        if stripChannel(stem).caseInsensitiveCompare(strippedQuery) == .orderedSame {
            return .channelStripped
        }
        for key in keys {
            if let name = bundle.infoDictionary?[key] as? String,
               stripChannel(name).caseInsensitiveCompare(strippedQuery) == .orderedSame {
                return .channelStripped
            }
        }
        return nil
    }

    static func matches(_ query: String, url: URL) -> Bool { match(query, url: url) != nil }

    static func running(_ name: String) -> OpenTarget? {
        let query = name.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !query.contains("/"), !query.hasPrefix("~") else { return nil }
        let strippedQuery = stripChannel(query)
        var exact: [URL] = [], stripped: [URL] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let url = app.bundleURL else { continue }
            let loc = app.localizedName ?? ""
            let stem = url.deletingPathExtension().lastPathComponent
            if loc.caseInsensitiveCompare(query) == .orderedSame || stem.caseInsensitiveCompare(query) == .orderedSame {
                exact.append(url)
            } else if !strippedQuery.isEmpty && (
                stripChannel(loc).caseInsensitiveCompare(strippedQuery) == .orderedSame ||
                stripChannel(stem).caseInsensitiveCompare(strippedQuery) == .orderedSame
            ) {
                stripped.append(url)
            }
        }
        let hits = exact.isEmpty ? stripped : exact
        let unique = Array(Set(hits.map { $0.standardizedFileURL }))
        guard unique.count == 1, let url = unique.first else { return nil }
        return .app(path: url.path)
    }

    static func installed(_ name: String, directories: [String] = OpenTarget.appDirectories(
        home: FileManager.default.homeDirectoryForCurrentUser.path
    )) -> OpenTarget? {
        let fm = FileManager.default
        let query = name.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, !query.contains("/"), !query.hasPrefix("~") else { return nil }
        var identity: [URL] = [], localized: [URL] = [], channelStripped: [URL] = []
        for dir in directories {
            let urls = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? []
            for url in urls where url.pathExtension.lowercased() == "app" {
                switch match(query, url: url) {
                case .identity?: identity.append(url)
                case .localized?: localized.append(url)
                case .channelStripped?: channelStripped.append(url)
                case nil: break
                }
            }
        }
        let hits = !identity.isEmpty ? identity : (!localized.isEmpty ? localized : channelStripped)
        guard hits.count == 1, let url = hits.first else { return nil }
        return .app(path: url.path)
    }
}
