import Foundation

extension Luna {
    static let mask = "[…]"

    // Ordered: credentials go first, while the quotes that delimit them are still intact.
    private static let redactions: [NSRegularExpression] = {
        let japanese = #"(?:パスワード|暗証番号|秘密鍵|トークン|シークレット|APIキー|アクセスキー|認証情報)"#
        let key =
            #"(?:pass(?:word(?!less)|wd|phrase|code)|pwd|secret(?!ar)|token(?!i[sz])|credential|authorization|cookie|(?:api|access|account|private|signing|encryption|shared|master|ssh)[ _-]?key|session[ _-]?id|(?<![A-Za-z])(?:pass|otp)(?![A-Za-z])|_auth(?![A-Za-z])|\#(japanese))"#
        let name =
            #"(?<![A-Za-z0-9_.-])[A-Za-z0-9_.-]*\#(key)[A-Za-z0-9_.-]*(?:[ _-](?:key|token|id|value|code|string)(?![A-Za-z]))*"#
        // An unterminated quote extends to the end, because inputs may already be cut.
        let quoted =
            #"(?:(?<esc>\\+["'`])[\s\S]*?(?:(?<!\\)\k<esc>|\z)|(?:"(?:[^"\\]|\\[\s\S])*+"?|'(?:[^'\\]|\\[\s\S])*+'?|`[^`]*+`?|\\["'])+)"#
        // "password for staging", "token on the server"
        let qualifier = #"(?:\s+(?:for|on|of|in)\s+[^\r\n=:：＝|]{1,60}?)?"#
        let separator =
            #"[\\"'`*\]]*(?:\s*\([^)\r\n]{0,40}\))?\#(qualifier)\s*(?:=>|:=|[=:：＝|]|\s(?:is|was)(?:\s*[=:：＝]|\s))\s*"#
        // Quoted text, a YAML block, a list or object, otherwise the rest of the line.
        let value = #"(?:\#(quoted)|[|>][+-]?[ \t]*(?:\r?\n[ \t]+[^\r\n]*)+|[\[\{][^\]\}]*[^\r\n]*|[^\r\n]*)"#
        let patterns = [
            #"-----BEGIN [^-]*-----[\s\S]*?(?:-----END [^-]*-----|\z)"#,
            #"(?i)<[A-Za-z0-9_:.-]*\#(key)[^>]*>[\s\S]*?(?:</[^>]*>|\z)"#,
            #"(?i)\#(name)\#(separator)\#(value)"#,
            #"(?i)(?<![A-Za-z0-9-])--?[A-Za-z0-9-]*\#(key)[A-Za-z0-9-]*[\\"'`]*[\s,]+(?:\#(quoted)|\S+)"#,
            #"(?i)\#(name)\s+\#(quoted)"#,
            // "Change the password to …". Also hides harmless text, which is the safer mistake.
            #"(?i)\#(name)[\\"'`*]*\#(qualifier)\s+to\s+\#(value)"#,
            #"(?i)\#(japanese)\s*[はをが]\s*[「『]?[!-~][ -~]*"#,
            #"(?<!\S)(?:-u|--user)[\s=]+(?:\#(quoted)|\S+:\S+)"#,
            #"(?i)(?<![A-Za-z0-9])bearer[\s:=]+(?:\#(quoted)|\S+)"#,
            #"(?i)(?<![A-Za-z0-9])basic\s+(?=\S*[0-9=])[A-Za-z0-9+/=]{6,}"#,
            #"(?<![A-Za-z0-9])(?:sk[-_]|[pr]k_|gh[pousr]_|github_pat_|glpat-|xox[a-z]-|npm_|hf_|AKIA|ASIA|AIza|eyJ)[A-Za-z0-9._~+/=-]{4,}"#,
            #"[A-Za-z][A-Za-z0-9+.-]{0,20}://\S+"#,
            #"(?<![\w.%+-])[\w.%+-]+@[\w.-]*"#,
            #""(?:~|/(?:Users|home|private|var|tmp|Volumes|root))/[^"\r\n]*"?"#,
            #"'(?:~|/(?:Users|home|private|var|tmp|Volumes|root))/[^'\r\n]*'?"#,
            #"(?:(?<![A-Za-z0-9])~|/(?:Users|home|private|var|tmp|Volumes|root))/(?:\\.|\S)+"#,
            #"(?<![A-Za-z])[A-Za-z]:\\\S+"#,
            #"[A-Za-z0-9_\-+/=]{24,}"#,
        ]
        // A pattern that fails to compile must never turn into silently unmasked text.
        return patterns.map { try! NSRegularExpression(pattern: $0) }
    }()

    // Mask before shortening, and never keep a fragment of a token that a limit cut in two.
    // Pass cut when the caller's text may already end inside a token.
    static func clean(_ raw: String, cut: Bool = false) -> String {
        let bounded = raw.prefix(2000)
        var text = String(
            String.UnicodeScalarView(
                bounded.unicodeScalars.filter { scalar in
                    // Invisible characters could split a keyword or a token.
                    let category = scalar.properties.generalCategory
                    return category != .format && (category != .control || scalar.properties.isWhitespace)
                }))
        if cut || bounded.endIndex < raw.endIndex { text = droppingPartialToken(text) }
        for expression in redactions {
            text = expression.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: mask)
        }
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let limit = 320
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        if text[text.index(text.startIndex, offsetBy: limit)].isWhitespace { return head }
        return droppingPartialToken(head).trimmingCharacters(in: .whitespaces)
    }

    // Japanese has no spaces between words, so only the trailing ASCII run counts as a token.
    private static func droppingPartialToken(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let previous = text.index(before: end)
            let character = text[previous]
            if character.isWhitespace || !(character.isASCII || character == "…") { break }
            end = previous
        }
        return end == text.startIndex && !text.isEmpty ? mask : String(text[..<end])
    }

    // The log readers cut titles at 88 to 100 characters and requests at 400.
    static func masked(_ row: Session) -> (title: String, request: String) {
        (clean(row.title, cut: row.title.count >= 88), clean(row.request, cut: row.request.count >= 400))
    }

    static func toolNames(_ row: Session) -> String {
        row.recentTools.suffix(3).map { clean($0) }.joined(separator: ",")
    }

    // Everything about the tasks that leaves this Mac.
    static func payload(_ rows: [Session]) -> [[String: String]] {
        rows.enumerated().map { i, row in
            let text = masked(row)
            let tools = toolNames(row)
            return ["index": String(i), "title": text.title, "request": text.request, "tools": tools]
        }
    }
}
