import Foundation

public enum ReleaseNotesBlock: Equatable, Sendable {
    case heading(String), bullet(String), paragraph(String)
}

/// The small part of Markdown that release notes use. Release text comes from the network, so it is
/// bounded and nothing in it is clickable.
public enum ReleaseNotes {
    /// Text from this comment onward describes installation, not changes.
    static let installMarker = "<!-- install -->"
    private static let blockLimit = 200

    public static func blocks(_ markdown: String) -> [ReleaseNotesBlock] {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        if let marker = text.range(of: installMarker) { text = String(text[..<marker.lowerBound]) }
        text = text.replacingOccurrences(of: #"<!--[\s\S]*?(-->|$)"#, with: "", options: .regularExpression)

        var blocks: [ReleaseNotesBlock] = []
        var paragraph: [String] = []
        var fenced = false
        // A line indented under a list item continues that item until a blank line.
        var listOpen = false
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard blocks.count < blockLimit else { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flush()
                fenced.toggle()
                listOpen = false
            } else if trimmed.isEmpty {
                flush()
                listOpen = false
            } else if fenced {
                blocks.append(.paragraph(trimmed))
            } else if let marker = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                flush()
                blocks.append(.heading(String(trimmed[marker.upperBound...])))
                listOpen = false
            } else if let marker = trimmed.range(of: #"^([-*+]|\d{1,3}[.)])\s+"#, options: .regularExpression) {
                flush()
                blocks.append(.bullet(String(trimmed[marker.upperBound...])))
                listOpen = true
            } else if listOpen, line.first?.isWhitespace == true, case .bullet(let item) = blocks.last {
                blocks[blocks.count - 1] = .bullet(item + " " + trimmed)
            } else {
                paragraph.append(trimmed)
                listOpen = false
            }
        }
        flush()
        return Array(blocks.prefix(blockLimit))
    }

    /// Emphasis and code survive. Links and images keep their text and lose their destination.
    public static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        var result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        result.link = nil
        result.imageURL = nil
        return result
    }
}
