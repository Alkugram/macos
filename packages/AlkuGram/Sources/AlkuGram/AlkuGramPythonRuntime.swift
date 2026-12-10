import Foundation

import AlkuGramPocketPy

/// AlkuGram: the pocketpy interpreter that runs `.plugin` files. Everything Python runs on `queue`; the
/// interpreter is global, not per thread, so a serial queue is enough. Commands Python sends that need the app
/// (toasts, sending, settings, scheduling) go to `appHandler`; `re`, `requests` and imports are answered here.
final class AlkuGramPythonRuntime {
    static let shared = AlkuGramPythonRuntime()

    let queue = DispatchQueue(label: "AlkuGramPython")
    /// Called on `queue` with a command and its JSON payload; returns the reply or nil.
    var appHandler: ((String, String) -> String?)?
    /// Called on `queue` for `print` and plugin log lines.
    var logHandler: ((String) -> Void)?

    private var isInitialized = false
    private(set) var initializationError: String?

    private init() {
    }

    /// Must be called on `queue`.
    func ensureInitialized() {
        if self.isInitialized {
            return
        }
        self.isInitialized = true
        alkupy_init(alkuGramPythonNativeCallback)
        if let error = self.exec(module: "_alku_host", source: AlkuGramPythonSources.host, timeoutMs: 5000) {
            self.initializationError = error
            self.logHandler?("host: \(error)")
        }
    }

    /// Runs `source` as module `module`. Returns nil on success or the traceback. Must be called on `queue`.
    func exec(module: String, source: String, timeoutMs: Int64) -> String? {
        guard let error = alkupy_exec(module, source, timeoutMs) else {
            return nil
        }
        defer {
            alkupy_free(error)
        }
        return String(cString: error)
    }

    /// Calls `module.function(payload)`. Must be called on `queue`.
    func call(_ function: String, module: String = "_alku_host", payload: String, timeoutMs: Int64) -> Result<String, AlkuGramPythonError> {
        var failed: Int32 = 0
        guard let result = alkupy_call(module, function, payload, timeoutMs, &failed) else {
            return .failure(AlkuGramPythonError(text: "no result"))
        }
        defer {
            alkupy_free(result)
        }
        let text = String(cString: result)
        return failed != 0 ? .failure(AlkuGramPythonError(text: text)) : .success(text)
    }

    fileprivate func handle(command: String, payload: String) -> String? {
        switch command {
        case "import":
            return AlkuGramPythonSources.modules[payload]
        case "print":
            self.logHandler?(payload)
            return nil
        case "re":
            return AlkuGramPythonRegex.handle(payload)
        case "http":
            return AlkuGramPythonHTTP.handle(payload)
        default:
            return self.appHandler?(command, payload)
        }
    }
}

struct AlkuGramPythonError: Error {
    let text: String
}

private func alkuGramPythonNativeCallback(_ command: UnsafePointer<CChar>, _ payload: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let result = AlkuGramPythonRuntime.shared.handle(command: String(cString: command), payload: String(cString: payload))
    return result.flatMap { strdup($0) }
}

func alkuGramJSONObject(_ payload: String) -> [String: Any]? {
    return (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]
}

func alkuGramJSONString(_ object: Any) -> String {
    guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else {
        return "{}"
    }
    return String(decoding: data, as: UTF8.self)
}

/// `re` for plugins, on NSRegularExpression. Python counts string positions in code points, NSString in UTF-16
/// units, so every range is converted; Python's `(?P<name>…)`, `(?P=name)` and `\1` replacements are translated.
private enum AlkuGramPythonRegex {
    static func handle(_ payload: String) -> String {
        guard let request = alkuGramJSONObject(payload), let op = request["op"] as? String, let string = request["string"] as? String else {
            return alkuGramJSONString(["error": "bad request"])
        }
        if op == "escape" {
            return alkuGramJSONString(["text": NSRegularExpression.escapedPattern(for: string)])
        }
        let rawPattern = request["pattern"] as? String ?? ""
        let flags = request["flags"] as? Int ?? 0
        var options: NSRegularExpression.Options = []
        if flags & 2 != 0 {
            options.insert(.caseInsensitive)
        }
        if flags & 8 != 0 {
            options.insert(.anchorsMatchLines)
        }
        if flags & 16 != 0 {
            options.insert(.dotMatchesLineSeparators)
        }
        var pattern = rawPattern.replacingOccurrences(of: "(?P<", with: "(?<")
        if let backReference = try? NSRegularExpression(pattern: #"\(\?P=(\w+)\)"#) {
            pattern = backReference.stringByReplacingMatches(in: pattern, range: NSRange(pattern.startIndex..., in: pattern), withTemplate: "\\\\k<$1>")
        }
        let regex: NSRegularExpression
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            return alkuGramJSONString(["error": "invalid pattern: \(rawPattern)"])
        }
        let names = groupNames(rawPattern)
        let whole = NSRange(string.startIndex..., in: string)
        let offsets = CodePointOffsets(string)

        func spans(_ match: NSTextCheckingResult) -> [Any] {
            return (0 ..< match.numberOfRanges).map { index -> Any in
                let range = match.range(at: index)
                if range.location == NSNotFound {
                    return NSNull()
                }
                return [offsets.codePoints(range.location), offsets.codePoints(range.location + range.length)]
            }
        }
        func substring(_ range: NSRange) -> Any {
            if range.location == NSNotFound {
                return NSNull()
            }
            return (string as NSString).substring(with: range)
        }

        switch op {
        case "search", "match", "fullmatch":
            var matchOptions: NSRegularExpression.MatchingOptions = []
            if op != "search" {
                matchOptions.insert(.anchored)
            }
            var result = regex.firstMatch(in: string, options: matchOptions, range: whole)
            if op == "fullmatch", let match = result, match.range.length != whole.length {
                result = nil
            }
            let spansValue: Any
            if let result {
                spansValue = spans(result)
            } else {
                spansValue = NSNull()
            }
            return alkuGramJSONString(["spans": spansValue, "names": names])
        case "findall":
            let items = regex.matches(in: string, range: whole).map { match -> Any in
                if match.numberOfRanges == 1 {
                    return substring(match.range)
                } else if match.numberOfRanges == 2 {
                    return substring(match.range(at: 1))
                } else {
                    return (1 ..< match.numberOfRanges).map { substring(match.range(at: $0)) }
                }
            }
            return alkuGramJSONString(["items": items])
        case "finditer":
            return alkuGramJSONString(["items": regex.matches(in: string, range: whole).map(spans), "names": names])
        case "split":
            let maxSplit = request["extra"] as? Int ?? 0
            var items: [Any] = []
            var last = 0
            for (count, match) in regex.matches(in: string, range: whole).enumerated() {
                if maxSplit > 0 && count >= maxSplit {
                    break
                }
                items.append((string as NSString).substring(with: NSRange(location: last, length: match.range.location - last)))
                for index in 1 ..< max(1, match.numberOfRanges) {
                    items.append(substring(match.range(at: index)))
                }
                last = match.range.location + match.range.length
            }
            items.append((string as NSString).substring(from: last))
            return alkuGramJSONString(["items": items])
        case "sub":
            let extra = request["extra"] as? [String: Any] ?? [:]
            let count = extra["count"] as? Int ?? 0
            let template = pythonTemplate(extra["repl"] as? String ?? "")
            if count <= 0 {
                return alkuGramJSONString(["text": regex.stringByReplacingMatches(in: string, range: whole, withTemplate: template)])
            }
            let result = NSMutableString(string: string)
            for match in regex.matches(in: string, range: whole).prefix(count).reversed() {
                let replacement = regex.replacementString(for: match, in: string, offset: 0, template: template)
                result.replaceCharacters(in: match.range, with: replacement)
            }
            return alkuGramJSONString(["text": result as String])
        default:
            return alkuGramJSONString(["error": "unsupported re operation \(op)"])
        }
    }

    /// Python's `\1` and `\g<1>` become `$1`; a literal `$` is escaped for NSRegularExpression.
    private static func pythonTemplate(_ repl: String) -> String {
        var result = ""
        var characters = Array(repl)
        var index = 0
        characters.append("\0")
        while index < characters.count - 1 {
            let character = characters[index]
            if character == "$" {
                result += "\\$"
            } else if character == "\\" {
                let next = characters[index + 1]
                if next.isNumber {
                    result += "$\(next)"
                    index += 1
                } else if next == "g", characters[index + 2] == "<", let close = characters[(index + 3)...].firstIndex(of: ">") {
                    result += "$" + String(characters[(index + 3) ..< close])
                    index = close
                } else if next == "n" {
                    result += "\n"
                    index += 1
                } else if next == "t" {
                    result += "\t"
                    index += 1
                } else {
                    result += "\\\\"
                }
            } else {
                result.append(character)
            }
            index += 1
        }
        return result
    }

    /// Named groups and their numbers, counted the way the regex engine numbers capturing groups.
    private static func groupNames(_ pattern: String) -> [String: Int] {
        var names: [String: Int] = [:]
        let characters = Array(pattern)
        var group = 0
        var index = 0
        var inClass = false
        while index < characters.count {
            let character = characters[index]
            if character == "\\" {
                index += 2
                continue
            }
            if inClass {
                if character == "]" {
                    inClass = false
                }
                index += 1
                continue
            }
            if character == "[" {
                inClass = true
            } else if character == "(" {
                let rest = String(characters[(index + 1)...].prefix(4))
                if !rest.hasPrefix("?") {
                    group += 1
                } else if rest.hasPrefix("?P<") || (rest.hasPrefix("?<") && !rest.hasPrefix("?<=") && !rest.hasPrefix("?<!")) {
                    group += 1
                    let start = index + (rest.hasPrefix("?P<") ? 4 : 3)
                    if let close = characters[start...].firstIndex(of: ">") {
                        names[String(characters[start ..< close])] = group
                    }
                }
            }
            index += 1
        }
        return names
    }

    private struct CodePointOffsets {
        private var table: [Int: Int] = [:]

        init(_ string: String) {
            var utf16 = 0
            var codePoints = 0
            for scalar in string.unicodeScalars {
                self.table[utf16] = codePoints
                utf16 += scalar.utf16.count
                codePoints += 1
            }
            self.table[utf16] = codePoints
        }

        func codePoints(_ utf16Offset: Int) -> Int {
            return self.table[utf16Offset] ?? utf16Offset
        }
    }
}

/// `requests` for plugins: one synchronous URLSession call (plugins usually make it from `run_on_queue`).
private enum AlkuGramPythonHTTP {
    static func handle(_ payload: String) -> String {
        guard let request = alkuGramJSONObject(payload), let urlString = request["url"] as? String, var components = URLComponents(string: urlString) else {
            return alkuGramJSONString(["error": "invalid url"])
        }
        guard components.scheme == "https" || components.scheme == "http" else {
            return alkuGramJSONString(["error": "only http(s) urls are allowed"])
        }
        if let params = request["params"] as? [String: Any], !params.isEmpty {
            var items = components.queryItems ?? []
            for (key, value) in params {
                items.append(URLQueryItem(name: key, value: "\(value)"))
            }
            components.queryItems = items
        }
        guard let url = components.url else {
            return alkuGramJSONString(["error": "invalid url"])
        }
        let timeout = min(30.0, max(1.0, (request["timeout"] as? Double) ?? 15.0))
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        urlRequest.httpMethod = (request["method"] as? String ?? "GET").uppercased()
        for (key, value) in request["headers"] as? [String: Any] ?? [:] {
            urlRequest.setValue("\(value)", forHTTPHeaderField: key)
        }
        if let body = request["body"] as? String {
            urlRequest.httpBody = Data(body.utf8)
        }
        let semaphore = DispatchSemaphore(value: 0)
        var reply: [String: Any] = ["error": "timeout"]
        URLSession.shared.dataTask(with: urlRequest, completionHandler: { data, response, error in
            if let error {
                reply = ["error": error.localizedDescription]
            } else if let response = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (key, value) in response.allHeaderFields {
                    headers["\(key)"] = "\(value)"
                }
                reply = ["status": response.statusCode, "text": data.map { String(decoding: $0, as: UTF8.self) } ?? "", "url": response.url?.absoluteString ?? urlString, "headers": headers]
            }
            semaphore.signal()
        }).resume()
        _ = semaphore.wait(timeout: .now() + timeout + 1.0)
        return alkuGramJSONString(reply)
    }
}
