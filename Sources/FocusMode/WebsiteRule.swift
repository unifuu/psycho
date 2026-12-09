import Foundation

/// Sanitizes the deliberately small website-rule surface that Psycho shares
/// with its opt-in browser companion. A rule is a domain, not a full URL, so
/// no paths, query strings, or browsing history are persisted.
enum WebsiteRule {
    static func normalizedDomains(_ domains: [String]) -> [String] {
        var seen = Set<String>()
        return domains.compactMap(normalizedDomain)
            .filter { seen.insert($0).inserted }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func normalizedDomain(_ value: String) -> String? {
        let domain = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard domain.utf8.count <= 253,
              labels.count >= 2,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
              }),
              domain.allSatisfy({ character in
                  character.isASCII && (character.isLetter || character.isNumber || character == "-" || character == ".")
              })
        else { return nil }

        return domain
    }

    static func webExtensionPattern(for domain: String) -> String {
        "*://*.\(domain)/*"
    }
}
