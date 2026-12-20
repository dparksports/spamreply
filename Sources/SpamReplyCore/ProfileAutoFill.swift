import Foundation

/// Decides which address from a parsed message should become the consumer
/// identifier in CCPA letters. `EmailParser` produces ranked, filtered
/// `recipientCandidates`; this type compares them against the stored profile
/// using normalized mailbox identity.
public enum ProfileAutoFill {

    /// Returns the suggested recipient address, or nil when the current
    /// profile email is already the same mailbox (or nothing was detected).
    public static func suggestedRecipient(parsed: ParsedEmail, current: String) -> String? {
        guard let candidate = parsed.recipientCandidates.first else { return nil }
        if HeaderParser.normalize(candidate) == HeaderParser.normalize(current) {
            return nil
        }
        return candidate
    }
}
