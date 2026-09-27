import Foundation

/// Turns ROM file names like `Final Fantasy IX (Europe) (Disc 1).chd` into a clean title, disc number and tags.
enum TitleParser {
    struct Parsed: Equatable, Sendable {
        var title: String
        var discNumber: Int?
        var tags: [String]
    }

    private static let bracketedDisc = try! NSRegularExpression(
        pattern: #"[\(\[]\s*(?:disc|disk|cd)\s*([0-9]+)(?:\s*of\s*[0-9]+)?\s*[\)\]]"#,
        options: [.caseInsensitive]
    )
    private static let looseDisc = try! NSRegularExpression(
        pattern: #"(?:^|[\s_\-\.])(?:disc|disk|cd)[\s_]*([0-9]+)(?:\s*of\s*[0-9]+)?(?=$|[\s_\-\.\(\[])"#,
        options: [.caseInsensitive]
    )
    private static let bracketGroup = try! NSRegularExpression(pattern: #"[\(\[]([^\)\]]*)[\)\]]"#)
    private static let trailingArticle = try! NSRegularExpression(
        pattern: #"^(.+?),\s*(The|A|An)(\s*(?:[-:]\s*.*)?)$"#,
        options: [.caseInsensitive]
    )

    static func parse(fileName: String) -> Parsed {
        var base = (fileName as NSString).deletingPathExtension
        if base.isEmpty { base = fileName }

        var discNumber: Int?
        if let match = firstMatch(bracketedDisc, in: base) {
            discNumber = Int(substring(base, match.range(at: 1)))
            base = replacing(match.range, in: base, with: " ")
        } else if let match = firstMatch(looseDisc, in: base) {
            discNumber = Int(substring(base, match.range(at: 1)))
            base = replacing(match.range, in: base, with: " ")
        }

        let nsBase = base as NSString
        let tags = bracketGroup.matches(in: base, range: NSRange(location: 0, length: nsBase.length)).map {
            nsBase.substring(with: $0.range(at: 1)).trimmed
        }.filter { !$0.isEmpty }

        var title = bracketGroup.stringByReplacingMatches(
            in: base,
            range: NSRange(location: 0, length: nsBase.length),
            withTemplate: " "
        )
        title = title.replacingOccurrences(of: "_", with: " ")
        title = title.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " -_.,"))
        title = movingTrailingArticle(title)

        if title.isEmpty {
            title = (fileName as NSString).deletingPathExtension
        }
        return Parsed(title: title, discNumber: discNumber, tags: tags)
    }

    /// "Legend of Zelda, The - Link's Awakening" → "The Legend of Zelda - Link's Awakening"
    static func movingTrailingArticle(_ title: String) -> String {
        guard let match = firstMatch(trailingArticle, in: title) else { return title }
        let name = substring(title, match.range(at: 1))
        let article = substring(title, match.range(at: 2))
        let rest = match.range(at: 3).location == NSNotFound ? "" : substring(title, match.range(at: 3))
        return "\(article) \(name)\(rest)".trimmed
    }

    static func gameKey(for title: String) -> String {
        Slug.make(title)
    }

    private static func firstMatch(_ regex: NSRegularExpression, in value: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length))
    }

    private static func substring(_ value: String, _ range: NSRange) -> String {
        guard range.location != NSNotFound else { return "" }
        return (value as NSString).substring(with: range)
    }

    private static func replacing(_ range: NSRange, in value: String, with replacement: String) -> String {
        (value as NSString).replacingCharacters(in: range, with: replacement)
    }
}
