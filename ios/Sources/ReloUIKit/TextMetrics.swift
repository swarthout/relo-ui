#if canImport(UIKit)
import UIKit
import CoreFoundation

/// CSS min-content is the widest segment between native Unicode line breaks,
/// rather than the width of the whole paragraph. Preserve attributed fonts.
@MainActor func minContentWidth(_ label: UILabel) -> CGFloat {
    let attributed = label.attributedText ?? NSAttributedString(
        string: label.text ?? "", attributes: [.font: label.font ?? UIFont.systemFont(ofSize: 17)])
    let text = attributed.string as NSString
    let tokenizer = CFStringTokenizerCreate(nil, text as CFString,
        CFRange(location: 0, length: text.length), CFOptionFlags(kCFStringTokenizerUnitLineBreak), nil)
    var whitespace = CharacterSet.whitespacesAndNewlines
    // Nonbreaking spaces remain part of an unbreakable text segment.
    whitespace.remove(charactersIn: "\u{00a0}\u{2007}\u{202f}")
    var widest: CGFloat = 0
    while CFStringTokenizerAdvanceToNextToken(tokenizer).rawValue != 0 {
        let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
        let range = NSRange(location: token.location, length: token.length)
        let segment = text.substring(with: range)
        let trimmed = segment.trimmingCharacters(in: whitespace)
        guard !trimmed.isEmpty else { continue }
        let local = (segment as NSString).range(of: trimmed)
        let content = NSRange(location: range.location + local.location, length: local.length)
        widest = max(widest, attributed.attributedSubstring(from: content).size().width)
    }
    return widest
}
#endif
