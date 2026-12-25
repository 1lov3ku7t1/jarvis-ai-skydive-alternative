import Foundation

/// Reaches the Rust core in core/, where Jarvis's rules, word handling and line to Claude live.
enum Core {
    /// nil means the core couldn't make sense of the question. Callers then take the safe way out.
    static func call(_ name: String, _ input: [String: Any?] = [:]) -> [String: Any]? {
        var full = input
        full["call"] = name
        if full["home"] == nil { full["home"] = NSHomeDirectory() }
        let data = encode(full)
        guard let answer = data.withUnsafeBytes({ kestrel_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) else { return nil }
        defer { kestrel_free(answer) }
        return decode(answer)
    }

    static func encode(_ input: [String: Any?]) -> Data {
        let object = input.compactMapValues { $0 }
        guard JSONSerialization.isValidJSONObject(object) else { return Data() }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    static func decode(_ text: UnsafePointer<CChar>) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(bytes: text, count: strlen(text)))) as? [String: Any]
    }
}
