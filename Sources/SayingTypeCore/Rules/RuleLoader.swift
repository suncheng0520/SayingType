import Foundation
import Yams

/// Reads `rules/*.yaml`.
public enum RuleLoader {

    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(URL, underlying: String)
        case malformed(URL, detail: String)
        case duplicateIdentifier(URL, id: String)

        public var description: String {
            switch self {
            case .unreadable(let url, _), .malformed(let url, _), .duplicateIdentifier(let url, _):
                "\(url.lastPathComponent): \(detail)"
            }
        }

        /// What is wrong, without the file's name.
        public var detail: String {
            switch self {
            case .unreadable(_, let underlying):
                "it cannot be read: \(underlying)"
            case .malformed(_, let detail):
                "it is not a valid rule file: \(detail)"
            case .duplicateIdentifier(_, let id):
                "it defines the rule id \"\(id)\" twice"
            }
        }
    }

    public static func load(contentsOf url: URL) throws -> RuleSet {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw LoadError.unreadable(url, underlying: error.localizedDescription)
        }
        return try load(yaml: text, from: url)
    }

    public static func load(yaml: String, from url: URL) throws -> RuleSet {
        let set: RuleSet
        do {
            set = try YAMLDecoder().decode(RuleSet.self, from: yaml)
        } catch {
            throw LoadError.malformed(url, detail: "\(error)")
        }
        var seen = Set<String>()
        for rule in set.rules where !seen.insert(rule.id).inserted {
            throw LoadError.duplicateIdentifier(url, id: rule.id)
        }
        for rule in set.rules {
            if let fault = fault(in: rule) {
                throw LoadError.malformed(url, detail: "rule \"\(rule.id)\": \(fault)")
            }
        }
        return set
    }

    /// What is wrong with a rule that decoded, or nil.
    ///
    /// Found here and not when the rule first runs, because each of these is silent or
    /// worse by then. A pattern that does not compile throws on every sentence, which the
    /// app can only call a failed recognition. A reference to a group the pattern does not
    /// have is replaced with nothing, so the rule deletes the text it was meant to keep.
    /// And `\1`, which is how most other tools write a reference, is read here as the
    /// digit 1.
    ///
    /// A `translate` has its own: a key of two characters is never met in a text read one
    /// character at a time, so the rule would do nothing and say nothing. So has a rule that
    /// runs before the dictionary: a condition on a dictionary term is never true there.
    public static func fault(in rule: Rule) -> String? {
        if rule.beforeDictionary, let conditions = rule.when,
            conditions.betweenSameCategorySpans != nil
                || [conditions.left, conditions.right].contains(where: {
                    $0?.category != nil || $0?.anyCategory != nil
                })
        {
            return "it runs before the dictionary and asks about a dictionary term, "
                + "and there are none yet"
        }
        if let whole = rule.when?.unlessWholeText,
            (try? NSRegularExpression(pattern: whole)) == nil
        {
            return "its unlessWholeText is not a regular expression that can be read: \(whole)"
        }
        if let table = rule.translate {
            if !rule.replace.isEmpty {
                return "it has both a replace and a translate; a rule says one or the other"
            }
            if table.isEmpty { return "its translate is empty" }
            if let key = table.keys.sorted().first(where: { $0.count != 1 }) {
                return "its translate has the key \"\(key)\"; each key is one character"
            }
        }
        let literal = rule.match.literal ?? ""
        guard literal.isEmpty else { return nil }
        guard let pattern = rule.match.regex, !pattern.isEmpty else {
            return "it has neither a literal nor a regex to look for"
        }
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return "its pattern is not a regular expression that can be read: \(pattern)"
        }
        // The rest is about the template, which a rule with a `translate` does not have.
        guard rule.translate == nil else { return nil }
        let template = Array(rule.replace)
        var index = 0
        while index < template.count {
            let character = template[index]
            let next = index + 1 < template.count ? template[index + 1] : nil
            if character == "\\" {
                if let next, next.isASCII, next.isNumber {
                    return "its replacement has \\\(next); a group is written $\(next)"
                }
                index += 2
                continue
            }
            if character == "$", let next, next.isASCII, let group = next.wholeNumberValue,
                group > regex.numberOfCaptureGroups
            {
                return "its replacement names group \(group) and the pattern has "
                    + "\(regex.numberOfCaptureGroups)"
            }
            index += 1
        }
        return nil
    }

    /// Loads every file of a person's own rules folder, in name order, a later file over an
    /// earlier one.
    ///
    /// A file that cannot be used is left out and reported, and the others are still read:
    /// see `PersonalFileProblem`. A folder that does not exist is not a problem. Most
    /// people will not have one.
    public static func loadPersonal(in directory: URL) -> (
        rules: RuleSet, problems: [PersonalFileProblem]
    ) {
        var rules = RuleSet()
        var problems: [PersonalFileProblem] = []
        for file in personalFiles(in: directory) {
            do {
                rules = rules.merged(with: try load(contentsOf: file))
            } catch let error as LoadError {
                problems.append(
                    PersonalFileProblem(file: file.lastPathComponent, detail: error.detail))
            } catch {
                problems.append(
                    PersonalFileProblem(file: file.lastPathComponent, detail: "\(error)"))
            }
        }
        return (rules, problems)
    }

    /// The files of a person's own rules folder, in the order they are read.
    public static func personalFiles(in directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))
            ?? [])
            .filter { $0.pathExtension == "yaml" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Loads `default.yaml` and then the named profile on top of it. `default.yaml` always
    /// applies; the profile layers over it and may switch individual rules off.
    public static func load(profile: String, in directory: URL) throws -> RuleSet {
        var set = try load(contentsOf: directory.appendingPathComponent("default.yaml"))
        guard profile != "default" else { return set }
        let profileURL =
            directory
            .appendingPathComponent(profile)
            .appendingPathExtension("yaml")
        if FileManager.default.fileExists(atPath: profileURL.path) {
            set = set.merged(with: try load(contentsOf: profileURL))
        }
        return set
    }
}
