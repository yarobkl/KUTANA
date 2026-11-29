import Foundation

enum KutanaWritingPolicy {
    enum Mode: Equatable, Sendable { case listing, followUp }

    static func cleaned(_ text: String, maximum: Int) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...maximum).contains(text.count) ? text : nil
    }

    static func usesOnlyExistingNumbers(_ proposed: String, from input: String) -> Bool {
        func numbers(_ source: String) -> Set<String> {
            Set(source.split(whereSeparator: { !$0.isNumber }).map(String.init))
        }
        return numbers(proposed).isSubset(of: numbers(input))
    }
}
