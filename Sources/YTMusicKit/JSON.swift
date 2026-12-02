//
//  JSON.swift
//  YTMusicKit
//
//  Created by Dhimant Soni on 12/2/26.
//

import Foundation

/// A forgiving navigator over `JSONSerialization` output.
///
/// InnerTube responses are deep, loosely-typed trees that change shape often. Every
/// lookup here returns an empty `JSON` instead of throwing, so parsers read like
/// ytmusicapi's `nav()` calls and degrade to `nil` fields rather than crashing.
public struct JSON: @unchecked Sendable {
    public let raw: Any?

    public init(_ raw: Any?) { self.raw = raw }

    public init(data: Data) throws {
        raw = try JSONSerialization.jsonObject(with: data)
    }

    public subscript(key: String) -> JSON {
        JSON((raw as? [String: Any])?[key])
    }

    public subscript(index: Int) -> JSON {
        guard let a = raw as? [Any], a.indices.contains(index) else { return JSON(nil) }
        return JSON(a[index])
    }

    public var exists: Bool { raw != nil && !(raw is NSNull) }
    public var string: String? { raw as? String }
    public var int: Int? { (raw as? NSNumber)?.intValue ?? (raw as? String).flatMap(Int.init) }
    public var bool: Bool? { (raw as? NSNumber)?.boolValue }
    public var array: [JSON] { (raw as? [Any])?.map(JSON.init) ?? [] }
    public var keys: [String] { (raw as? [String: Any]).map { Array($0.keys) } ?? [] }

    /// For single-key wrapper objects like `{"musicShelfRenderer": {...}}`.
    public var onlyEntry: (key: String, value: JSON)? {
        guard let d = raw as? [String: Any], d.count == 1, let (k, v) = d.first else { return nil }
        return (k, JSON(v))
    }

    /// Text of a `{runs: [{text}]}` or `{simpleText}` object.
    public var text: String? {
        if let s = self["simpleText"].string { return s }
        let runs = self["runs"].array
        guard !runs.isEmpty else { return nil }
        return runs.compactMap { $0["text"].string }.joined()
    }

    /// Depth-first collection of every value stored under `key`, in document order.
    /// Used where the exact nesting path is unstable across layouts.
    public func findAll(_ key: String) -> [JSON] {
        var out: [JSON] = []
        func walk(_ o: Any) {
            if let d = o as? [String: Any] {
                // Visit in a stable order: dictionaries are unordered, but InnerTube
                // lists live in arrays, so document order within arrays is preserved.
                if let hit = d[key] { out.append(JSON(hit)) }
                for (k, v) in d where k != key { walk(v) }
            } else if let a = o as? [Any] {
                for v in a { walk(v) }
            }
        }
        if let raw { walk(raw) }
        return out
    }

    public func first(_ key: String) -> JSON {
        findAll(key).first ?? JSON(nil)
    }
}
