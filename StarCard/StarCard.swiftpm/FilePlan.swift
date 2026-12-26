import Foundation

struct NamingRule: Equatable, Sendable {
    var prefix = "IMG_"
    var start = "1"
    var digits = 4

    var first: Int? {
        guard (1...9).contains(start.count), start.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(start)
    }
    var error: String? {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        if prefix.rangeOfCharacter(from: forbidden) != nil || prefix.hasPrefix(".") ||
            prefix.trimmingCharacters(in: .whitespacesAndNewlines) != prefix {
            return "前缀不能以点开头、首尾留空或含有路径分隔符等特殊字符。"
        }
        if prefix.utf8.count > 200 { return "前缀太长，请缩短。" }
        if first == nil { return "起始编号请输入 1 至 9 位数字。" }
        return nil
    }

    func stem(_ n: Int) -> String {
        let text = String(n)
        return prefix + String(repeating: "0", count: max(0, digits - text.count)) + text
    }
}

struct NamedPhoto: Identifiable, Sendable {
    let frame: Frame
    let name: String
    var id: URL { frame.id }
}

enum FilePlan {
    // Preserve only actual pairs from the catalog, never pair different source folders.
    static func groups(_ selection: [Frame], catalog: Catalog) -> [[Frame]] {
        var remaining = Set(selection.map(\.id))
        var result = [[Frame]]()
        for photo in selection where remaining.remove(photo.id) != nil {
            if let other = catalog.mate(photo), remaining.remove(other.id) != nil {
                result.append([photo, other])
            } else {
                result.append([photo])
            }
        }
        return result
    }

    static func existing(in folder: URL, source: URL) throws -> Set<String> {
        let a = source.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        let b = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        guard b != a, !b.hasPrefix(a + "/") else { throw CardError.same }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return Set(names.map { ($0 as NSString).deletingPathExtension.lowercased() })
    }

    static func make(groups: [[Frame]], occupied: Set<String>, rule: NamingRule?) throws -> [NamedPhoto] {
        if rule?.error != nil { throw CardError.invalidPath }
        var used = occupied
        var next = rule?.first ?? 1
        var suffixes = [String:Int]()
        var result = [NamedPhoto]()
        for group in groups {
            try Task.checkCancellation()
            guard let first = group.first else { continue }
            let base = first.url.deletingPathExtension().lastPathComponent
            var stem = base
            var suffix = ""
            if let rule {
                repeat {
                    stem = rule.stem(next)
                    next += 1
                } while used.contains(stem.lowercased())
            } else {
                let key = base.lowercased()
                var number = suffixes[key] ?? 2
                while used.contains(stem.lowercased()) {
                    suffix = "_\(number)"
                    stem = base + suffix
                    number += 1
                }
                suffixes[key] = number
            }
            used.insert(stem.lowercased())
            for photo in group {
                let original = photo.url.deletingPathExtension().lastPathComponent
                let name = (rule == nil ? original + suffix : stem) + "." + photo.url.pathExtension
                guard !name.hasPrefix("."), !name.contains("/"), name.utf8.count <= 255 else {
                    throw CardError.invalidPath
                }
                result.append(NamedPhoto(frame: photo, name: name))
            }
        }
        return result
    }

    static func copy(_ item: NamedPhoto, into folder: URL) throws {
        guard !item.name.isEmpty, !item.name.hasPrefix("."), !item.name.contains("/") else {
            throw CardError.invalidPath
        }
        try SourceCheck.validate(item.frame)
        let dest = folder.appendingPathComponent(item.name, isDirectory: false)
        // copyItem fails without replacing a file that appeared after the preview.
        try FileManager.default.copyItem(at: item.frame.url, to: dest)
        guard let size = try dest.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == item.frame.bytes else {
            try? FileManager.default.removeItem(at: dest)
            throw CardError.verify
        }
    }
}
