import Foundation

private struct DomainRuleSource: Decodable {
    let version: Int
    let modeName: String?
    let domains: [String]
}

private struct ChromiumRule: Encodable {
    struct Action: Encodable {
        let type = "block"
    }

    struct Condition: Encodable {
        let urlFilter: String
        let resourceTypes = ["main_frame", "sub_frame"]
    }

    let id: Int
    let priority = 1
    let action = Action()
    let condition: Condition
}

private struct SafariRule: Encodable {
    struct Trigger: Encodable {
        let urlFilter: String

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
        }
    }

    struct Action: Encodable {
        let type = "block"
    }

    let trigger: Trigger
    let action = Action()
}

private enum GeneratorError: LocalizedError {
    case usage
    case invalidDomain(String)
    case unsupportedSourceVersion(Int)

    var errorDescription: String? {
        switch self {
        case .usage:
            return "Usage: generate_rules.swift --input domains.json --chromium chromium-rules.json --safari ContentBlocker.json"
        case .invalidDomain(let domain):
            return "Invalid domain: \(domain). Use a bare hostname with at least one dot."
        case .unsupportedSourceVersion(let version):
            return "Unsupported domain source version: \(version)."
        }
    }
}

private func value(after flag: String, from arguments: [String]) -> String? {
    guard let flagIndex = arguments.firstIndex(of: flag), arguments.indices.contains(flagIndex + 1) else {
        return nil
    }
    return arguments[flagIndex + 1]
}

private func normalizedDomain(_ rawDomain: String) throws -> String {
    let domain = rawDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let allowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
    guard domain.count <= 253,
          domain.contains("."),
          !domain.hasPrefix("."),
          !domain.hasSuffix("."),
          !domain.contains(".."),
          domain.unicodeScalars.allSatisfy(allowedCharacters.contains)
    else {
        throw GeneratorError.invalidDomain(rawDomain)
    }

    let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.allSatisfy({ label in
        !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
    }) else {
        throw GeneratorError.invalidDomain(rawDomain)
    }
    return domain
}

private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(value)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard let inputPath = value(after: "--input", from: arguments),
          let chromiumPath = value(after: "--chromium", from: arguments),
          let safariPath = value(after: "--safari", from: arguments)
    else {
        throw GeneratorError.usage
    }

    let sourceData = try Data(contentsOf: URL(fileURLWithPath: inputPath))
    let source = try JSONDecoder().decode(DomainRuleSource.self, from: sourceData)
    guard source.version == 1 else {
        throw GeneratorError.unsupportedSourceVersion(source.version)
    }

    let domains = try Array(Set(source.domains.map(normalizedDomain))).sorted()
    let chromiumRules = domains.enumerated().map { index, domain in
        ChromiumRule(id: index + 1, condition: .init(urlFilter: "||\(domain)^"))
    }
    let safariRules = domains.map { domain in
        let escapedDomain = NSRegularExpression.escapedPattern(for: domain)
        return SafariRule(trigger: .init(urlFilter: "^[^:]+://([^/]+\\.)?\(escapedDomain)([/:]|$)"))
    }

    try writeJSON(chromiumRules, to: URL(fileURLWithPath: chromiumPath))
    try writeJSON(safariRules, to: URL(fileURLWithPath: safariPath))
    print("Generated \(domains.count) local browser blocking rules.")
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\\n".utf8))
    exit(1)
}
