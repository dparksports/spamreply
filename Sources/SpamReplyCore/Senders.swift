import Foundation

// MARK: - RFC 8058 one-click unsubscribe

public protocol OneClickPosting: Sendable {
    /// POSTs `List-Unsubscribe=One-Click` to the endpoint. Returns the HTTP status.
    func post(oneClick url: URL, recipient: String?) async throws -> Int
}

public enum OneClickError: LocalizedError, Sendable {
    case badStatus(Int)
    case unsafeEndpoint(String)

    public var errorDescription: String? {
        switch self {
        case .badStatus(let status): return "One-click unsubscribe failed: server returned HTTP \(status)."
        case .unsafeEndpoint(let reason): return "One-click unsubscribe blocked: \(reason)."
        }
    }
}

/// Cancels redirects to unsafe destinations and caps redirect depth.
final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private var count = 0
    private let maxRedirects = 5

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        count += 1
        if count > maxRedirects || NetworkSafety.validate(request.url) != nil {
            completionHandler(nil) // abort the redirect
        } else {
            completionHandler(request)
        }
    }
}

public struct OneClickUnsubscriber: OneClickPosting {
    private let session: URLSession
    private let redirectGuard = RedirectGuard()

    /// Ephemeral, cookie-free session: spammer endpoints must never receive
    /// ambient cookies, and we keep no cookie jar of our own.
    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: redirectGuard, delegateQueue: nil)
    }

    public func post(oneClick url: URL, recipient: String?) async throws -> Int {
        // The endpoint came from untrusted email content — validate hard.
        if let issue = NetworkSafety.validate(url) {
            throw OneClickError.unsafeEndpoint(issue.description)
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("SpamReply/1.0 (RFC 8058 one-click unsubscribe)", forHTTPHeaderField: "User-Agent")
        if let recipient, !recipient.isEmpty {
            // Optional per RFC 8058 §4: identifies the recipient being unsubscribed.
            request.setValue(recipient, forHTTPHeaderField: "Recipient")
        }
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)

        let ( _, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OneClickError.badStatus(-1)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OneClickError.badStatus(http.statusCode)
        }
        return http.statusCode
    }
}

// MARK: - Mail.app send bridge

public protocol MailSending: Sendable {
    /// Composes and sends via Apple Mail. `to` may contain comma-separated addresses.
    func send(to: String, subject: String, body: String) async throws
}

public enum MailBridgeError: LocalizedError, Sendable {
    case osascriptFailed(String)
    case mailUnavailable

    public var errorDescription: String? {
        switch self {
        case .osascriptFailed(let stderr): return "Mail could not send the message: \(stderr)"
        case .mailUnavailable: return "Apple Mail is not available on this Mac."
        }
    }
}

/// Sends through the user's already-configured Mail.app accounts via osascript.
/// Message content travels in environment variables, never interpolated into
/// the script text, so attacker-controlled subjects/bodies can't inject AppleScript.
public struct MailBridge: MailSending {

    static let script = """
    on run
        set msgSubject to system attribute "SR_SUBJECT"
        set msgContent to system attribute "SR_CONTENT"
        set msgToRaw to system attribute "SR_TO"
        set AppleScript's text item delimiters to ","
        set recipientItems to text items of msgToRaw
        set AppleScript's text item delimiters to {""}
        tell application "Mail"
            set newMessage to make new outgoing message with properties {subject:msgSubject, content:msgContent, visible:false}
            repeat with r in recipientItems
                set recipientAddress to contents of r
                if length of recipientAddress > 0 then
                    tell newMessage
                        make new to recipient at end of to recipients with properties {address:recipientAddress}
                    end tell
                end if
            end repeat
            send newMessage
        end tell
    end run
    """

    public init() {}

    public static var isMailInstalled: Bool {
        FileManager.default.fileExists(atPath: "/System/Applications/Mail.app")
            || FileManager.default.fileExists(atPath: "/Applications/Mail.app")
    }

    public func send(to: String, subject: String, body: String) async throws {
        guard Self.isMailInstalled else { throw MailBridgeError.mailUnavailable }
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try Self.runScript(to: to, subject: subject, body: body)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func runScript(to: String, subject: String, body: String) throws {
        // Recipients are passed comma-separated without spaces.
        let recipients = to
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ",")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-"] // read script from stdin

        var environment = ProcessInfo.processInfo.environment
        environment["SR_TO"] = recipients
        environment["SR_SUBJECT"] = subject
        environment["SR_CONTENT"] = body
        process.environment = environment

        let stdin = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardError = stderr

        try process.run()
        stdin.fileHandleForWriting.write(Data(script.utf8))
        stdin.fileHandleForWriting.closeFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            let message = String(decoding: errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw MailBridgeError.osascriptFailed(message.isEmpty ? "exit code \(process.terminationStatus)" : message)
        }
    }
}
