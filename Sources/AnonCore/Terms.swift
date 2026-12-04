import Foundation

/// Una palabra o frase que la persona ha decidido tapar siempre o no tapar nunca.
public struct CustomTerm: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case hide, keep }

    public let id: UUID
    public let kind: Kind
    public let text: String
    /// Lo que se escribe en su lugar: una etiqueta («[CENTRO]») o el código de un alumno. Vacío si no se tapa.
    public var label: String

    public init(id: UUID = UUID(), kind: Kind, text: String, label: String = "") {
        self.id = id
        self.kind = kind
        self.text = text
        self.label = label
    }

    /// Forma de comparar: letras y números seguidos, sin tildes ni mayúsculas.
    public var key: String { TermMatcher.key(text) }
}

/// Busca las palabras propias. Le dan igual las mayúsculas, las tildes y lo que separe sus partes.
final class TermMatcher {
    struct Match {
        let range: Range<String.Index>
        let term: CustomTerm
    }

    private struct Token {
        let chars: [Character]
        let range: Range<String.Index>
    }

    private var byFirst: [Character: [(key: [Character], term: CustomTerm)]] = [:]
    var isEmpty: Bool { byFirst.isEmpty }

    init(_ terms: [CustomTerm]) {
        for t in terms {
            let k = Array(t.key)
            if let f = k.first { byFirst[f, default: []].append((k, t)) }
        }
        for f in byFirst.keys { byFirst[f]!.sort { $0.key.count > $1.key.count } }
    }

    static func key(_ s: String) -> String { tokens(s).map { String($0.chars) }.joined() }

    /// Trozos de solo letras o solo números.
    private static func tokens(_ text: String) -> [Token] {
        var out = Tokenizer.words(text).map { Token(chars: Array($0.folded), range: $0.range) }
        var i = text.startIndex
        while i < text.endIndex {
            guard text[i].isNumber, !text[i].isLetter else { i = text.index(after: i); continue }
            let start = i
            while i < text.endIndex, text[i].isNumber, !text[i].isLetter { i = text.index(after: i) }
            out.append(Token(chars: Array(Tokenizer.fold(String(text[start..<i]))), range: start..<i))
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    func matches(in text: String) -> [Match] {
        guard !isEmpty, !text.isEmpty else { return [] }
        let t = Self.tokens(text)
        var out: [Match] = []
        var i = 0
        while i < t.count {
            if let (n, term) = longest(t, i, text) {
                out.append(Match(range: t[i].range.lowerBound..<t[i + n - 1].range.upperBound, term: term))
                i += n
            } else {
                i += 1
            }
        }
        return out
    }

    private func longest(_ t: [Token], _ i: Int, _ text: String) -> (Int, CustomTerm)? {
        guard let first = t[i].chars.first, let list = byFirst[first] else { return nil }
        for (key, term) in list {
            var pos = 0, n = 0
            while pos < key.count, i + n < t.count {
                let c = t[i + n].chars
                guard pos + c.count <= key.count, key[pos..<(pos + c.count)].elementsEqual(c),
                      n == 0 || gapOK(text[t[i + n - 1].range.upperBound..<t[i + n].range.lowerBound]) else { break }
                pos += c.count
                n += 1
            }
            if pos == key.count { return (n, term) }
        }
        return nil
    }

    private func gapOK(_ gap: Substring) -> Bool {
        gap.count <= 4 && gap.filter(\.isNewline).count <= 1
    }
}
