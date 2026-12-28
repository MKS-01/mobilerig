import CryptoKit
import Foundation

/// Google's terms for the Android tools, as those tools read them. The app shows them to a person and writes down what was
/// accepted; the server checks that before it downloads anything.
public enum GoogleTerms {
    /// The spaces and lines as Android's own tools join them before they hash the text.
    public static func tidy(_ text: String) -> String {
        [("(?<=\\s)[ \\t]*", ""), ("(?<!\\n)\\n(?!\\n)", " "), (" +", " ")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// SHA-1 of the tidied text, which the tools look for once it is accepted.
    public static func hash(_ tidied: String) -> String {
        Insecure.SHA1.hash(data: Data(tidied.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
