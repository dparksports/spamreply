import Foundation

// Minimal test harness — no XCTest dependency.
// Exit code 0 = all green, 1 = failures (usable from CI or make-app.sh).

var passedCount = 0
var failureList: [String] = []
var currentSuite = ""

func suite(_ name: String) {
    currentSuite = name
    print("▸ \(name)")
}

func check(_ condition: Bool, _ label: String) {
    if condition {
        passedCount += 1
    } else {
        failureList.append("[\(currentSuite)] \(label)")
        print("  ✗ \(label)")
    }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual == expected {
        passedCount += 1
    } else {
        failureList.append("[\(currentSuite)] \(label) — got \(actual), expected \(expected)")
        print("  ✗ \(label) — got \(actual), expected \(expected)")
    }
}

@main
struct TestMain {
    static func main() async {
        await runParserTests()
        await runRecipientExtractionTests()
        await runClassifierTests()
        await runUserReportedSpamTests()
        await runMalwareHardeningTests()
        await runTemplateStoreQueueTests()

        print("\n\(passedCount) checks passed, \(failureList.count) failed")
        if !failureList.isEmpty {
            print("\nFAILURES:")
            failureList.forEach { print("  - \($0)") }
            exit(1)
        }
        exit(0)
    }
}
