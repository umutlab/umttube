// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Read-only view over a JSON tree. YouTube's responses are deep and change often, so missing
/// keys yield an empty node instead of failing the whole page.
nonisolated struct JSON {
    let raw: Any?

    init(_ raw: Any?) { self.raw = raw }
    init(data: Data) throws { raw = try JSONSerialization.jsonObject(with: data) }

    // NSDictionary/NSArray are used directly: casting to Swift collections copies every level.
    subscript(key: String) -> JSON { JSON((raw as? NSDictionary)?.object(forKey: key)) }

    subscript(index: Int) -> JSON {
        guard let array = raw as? NSArray, index >= 0, index < array.count else { return JSON(nil) }
        return JSON(array[index])
    }

    var exists: Bool { raw != nil }
    var array: [JSON] { (raw as? NSArray)?.map { JSON($0) } ?? [] }
    var string: String? { raw as? String }
    var bool: Bool { (raw as? NSNumber)?.boolValue ?? false }
    var int: Int? { (raw as? NSNumber)?.intValue ?? string.flatMap { Int($0) } }
    var url: URL? {
        guard var value = string else { return nil }
        if value.hasPrefix("//") { value = "https:" + value }
        guard let url = URL(string: value), url.scheme == "https" else { return nil }
        return url
    }

    /// Text in any of the shapes YouTube uses: `simpleText`, `runs` or `content`.
    var text: String? {
        if let value = self["simpleText"].string ?? self["content"].string { return value }
        let runs = self["runs"].array.compactMap { $0["text"].string }
        return runs.isEmpty ? nil : runs.joined()
    }

    /// Depth-first walk over all keyed values. Return `true` to not descend into a value.
    func visit(_ body: (String, JSON) -> Bool) {
        if let dictionary = raw as? NSDictionary {
            for (key, value) in dictionary {
                guard let key = key as? String else { continue }
                let node = JSON(value)
                if !body(key, node) { node.visit(body) }
            }
        } else if let array = raw as? NSArray {
            for value in array { JSON(value).visit(body) }
        }
    }

    func first(_ key: String, where matches: (JSON) -> Bool = { _ in true }) -> JSON {
        var result = JSON(nil)
        visit { name, node in
            if result.exists { return true }
            guard name == key, matches(node) else { return false }
            result = node
            return true
        }
        return result
    }
}
