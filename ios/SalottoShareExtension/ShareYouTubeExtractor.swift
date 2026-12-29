import Foundation
import UniformTypeIdentifiers

struct ExtractedYouTubeLink: Equatable, Sendable {
    let urlString: String
    let videoId: String

    var thumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")
    }
}

/// Estrae un link YouTube valido dagli `NSExtensionItem` condivisi da YouTube, Safari o altre app iOS.
enum ShareYouTubeExtractor {
    private static let allowedHosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com",
        "music.youtube.com", "youtu.be", "www.youtu.be"
    ]

    @MainActor
    static func extract(from extensionItems: [NSExtensionItem]) async -> ExtractedYouTubeLink? {
        for item in extensionItems {
            // 1) Controlla prima eventuale testo immediato nell'attributedContentText
            if let text = item.attributedContentText?.string,
               let found = extractFromFreeText(text)
            {
                return found
            }

            guard let attachments = item.attachments else { continue }
            for provider in attachments {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let text = await loadTextOrURL(from: provider, typeIdentifier: UTType.url.identifier),
                   let found = extractFromFreeText(text)
                {
                    return found
                }

                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let text = await loadTextOrURL(from: provider, typeIdentifier: UTType.plainText.identifier),
                   let found = extractFromFreeText(text)
                {
                    return found
                }
            }
        }
        return nil
    }

    static func extractFromFreeText(_ text: String) -> ExtractedYouTubeLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = parseYouTubeURL(trimmed) {
            return direct
        }

        // YouTube iOS / WhatsApp / Messaggi spesso condividono titolo + URL nel testo.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in detector.matches(in: trimmed, options: [], range: range) {
                if let url = match.url, let found = parseYouTubeURL(url.absoluteString) {
                    return found
                }
            }
        }

        // Fallback su token separati da spazi/a capo (es. "youtu.be/..." senza schema)
        for token in trimmed.components(separatedBy: .whitespacesAndNewlines) {
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]<>\"'.,;!?"))
            if let found = parseYouTubeURL(cleaned) {
                return found
            }
        }
        return nil
    }

    static func parseYouTubeURL(_ rawValue: String) -> ExtractedYouTubeLink? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 512 else { return nil }
        guard !containsDisallowedControlCharacters(trimmed) else { return nil }

        let lowered = trimmed.lowercased()
        let normalized: String
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            normalized = trimmed
        } else if lowered.hasPrefix("youtube.com/")
            || lowered.hasPrefix("www.youtube.com/")
            || lowered.hasPrefix("m.youtube.com/")
            || lowered.hasPrefix("music.youtube.com/")
            || lowered.hasPrefix("youtu.be/")
            || lowered.hasPrefix("www.youtu.be/")
        {
            normalized = "https://" + trimmed
        } else {
            return nil
        }

        guard let components = URLComponents(string: normalized),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              allowedHosts.contains(host),
              components.user == nil,
              components.password == nil
        else {
            return nil
        }

        var candidate = ""
        let pathParts = components.path.split(separator: "/").map(String.init)
        if host == "youtu.be" || host == "www.youtu.be" {
            candidate = pathParts.first ?? ""
        } else if let queryV = components.queryItems?.first(where: { $0.name == "v" })?.value {
            candidate = queryV
        } else if pathParts.count >= 2, ["shorts", "live", "embed", "v"].contains(pathParts[0]) {
            candidate = pathParts[1]
        }

        guard isValidVideoID(candidate) else { return nil }
        return ExtractedYouTubeLink(urlString: normalized, videoId: candidate)
    }

    private static func isValidVideoID(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 95
                || scalar.value == 45
        }
    }

    private static func containsDisallowedControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            if scalar.value == 0x2028 || scalar.value == 0x2029 { return true }
            return scalar.properties.generalCategory == .control
                || scalar.properties.generalCategory == .format
                || scalar.properties.generalCategory == .surrogate
                || scalar.properties.generalCategory == .privateUse
                || scalar.properties.generalCategory == .unassigned
        }
    }

    @MainActor
    private static func loadTextOrURL(from provider: NSItemProvider, typeIdentifier: String) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url.absoluteString)
                } else if let str = item as? String {
                    continuation.resume(returning: str)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: str)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
