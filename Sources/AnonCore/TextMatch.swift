import Foundation

/// Una palabra (solo letras) dentro de un texto.
struct Word {
    let folded: String
    let range: Range<String.Index>
    let capitalized: Bool
    let allCaps: Bool
}

enum Tokenizer {
    /// Punto volado catalán y guion opcional: unen letras de una misma palabra («Gal·la»).
    /// Tildes sueltas: en algunos PDF van delante de su letra («Garc´ıa»).
    private static let joiners: Set<Character> = ["·", "\u{AD}", "\u{200B}", "\u{200D}", "\u{2060}", "\u{FEFF}", "´", "¨", "˜", "`", "ˆ"]
    private static let abbreviations: [String: String] = ["mª": "maria", "m.ª": "maria", "fco": "francisco", "fca": "francisca"]

    static func fold(_ s: String) -> String {
        var t = s
        // Letras unidas («ﬁ») y la i sin punto, que salen en algunos PDF.
        if t.unicodeScalars.contains(where: { (0xFB00...0xFB06).contains($0.value) }) { t = t.precomposedStringWithCompatibilityMapping }
        if t.contains("ı") { t = t.replacingOccurrences(of: "ı", with: "i") }
        return t.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "es_ES"))
    }

    /// Palabra partida a final de renglón («Fernán-» / «dez»): dónde sigue.
    private static func continuation(_ text: String, after dash: String.Index) -> String.Index? {
        guard "-\u{2010}\u{AD}".contains(text[dash]) else { return nil }
        var i = text.index(after: dash)
        guard i < text.endIndex, text[i].isNewline else { return nil }
        i = text.index(after: i)
        while i < text.endIndex, text[i] == " " || text[i] == "\t" { i = text.index(after: i) }
        return i < text.endIndex && text[i].isLowercase ? i : nil
    }

    static func words(_ text: String) -> [Word] {
        var out: [Word] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard text[i].isLetter else { i = text.index(after: i); continue }
            let start = i
            var raw = ""
            var end = i
            while i < text.endIndex {
                let c = text[i]
                if c.isLetter {
                    raw.append(c)
                    i = text.index(after: i)
                    end = i
                } else if joiners.contains(c), text.index(after: i) < text.endIndex, text[text.index(after: i)].isLetter {
                    i = text.index(after: i)
                } else if let next = continuation(text, after: i) {
                    i = next
                } else {
                    break
                }
            }
            let lower = raw.lowercased()
            let folded = abbreviations[lower] ?? fold(raw)
            out.append(Word(folded: folded, range: start..<end, capitalized: raw.first?.isUppercase ?? false,
                            allCaps: raw.count > 1 && raw == raw.uppercased()))
        }
        return out
    }
}

enum TextMatch {
    static let stopWords: Set<String> = ["de", "del", "la", "las", "los", "el", "y", "e", "i", "da", "do", "dos", "san", "santa", "van", "von", "al", "les", "ben"]

    /// Apellidos y nombres que también son palabras corrientes: en minúscula no se señalan.
    static let commonWords: Set<String> = [
        "rosa", "luz", "sol", "mar", "paz", "cruz", "rey", "reyes", "pastor", "blanco", "blanca", "rubio", "moreno", "delgado",
        "bueno", "leal", "calvo", "castillo", "torre", "torres", "fuente", "fuentes", "campo", "campos", "vega", "prado", "rio",
        "rios", "monte", "montes", "iglesia", "iglesias", "mayo", "abril", "julio", "junio", "victoria", "alegria", "angel",
        "dolores", "consuelo", "esperanza", "remedios", "pilar", "mercedes", "gracia", "alba", "aurora", "estrella", "flor",
        "flores", "perla", "gema", "sierra", "valle", "bosque", "roca", "pena", "cabeza", "cabello", "cano", "crespo", "gallo",
        "herrero", "guerrero", "caballero", "conde", "duque", "hidalgo", "franco", "salvador", "santos", "domingo", "casa",
        "casas", "cordero", "leon", "lobo", "toro", "vaca", "paloma", "manzano", "naranjo", "olmo", "robles", "romero", "lorenzo",
        "marin", "marques", "molina", "molino", "palacios", "parra", "puente", "redondo", "rojo", "soler", "ferrer", "serra",
        "puig", "font", "bosch", "roig", "blanc", "vidal", "nova", "bello", "bravo", "cortes", "duro", "alegre", "fiel", "amor",
        "nieves", "camino", "lago", "costa", "barrio", "plaza", "mesa", "corral", "cuesta", "pozo", "ramos", "rosas", "segura",
        "silva", "soto", "valiente", "verdad", "marco", "marcos", "ley", "pino", "arias", "ser", "gil", "mas", "pla", "sala", "lago",
    ]

    /// Palabras significativas de un nombre (p. ej. «maria», «lopez»).
    static func nameTokens(_ name: String) -> [String] {
        Tokenizer.words(name).map(\.folded).filter { $0.count >= 3 && !stopWords.contains($0) }
    }

    static func words(_ text: String) -> Set<String> {
        Set(Vault.normalize(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    /// Iguales o con una sola letra cambiada, de más o de menos.
    static func oneLetterApart(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        let (s, l) = x.count <= y.count ? (x, y) : (y, x)
        guard l.count - s.count <= 1 else { return false }
        var i = 0
        while i < s.count, s[i] == l[i] { i += 1 }
        if i == s.count { return true }
        return s.count == l.count ? s[(i + 1)...].elementsEqual(l[(i + 1)...]) : s[i...].elementsEqual(l[(i + 1)...])
    }
}

/// Busca nombres de alumnos en un texto. Trabaja con palabras, así que le da igual el orden de
/// apellidos, los separadores (espacio, «_», «-», «.», coma), las tildes o las mayúsculas.
final class NameMatcher {
    struct Match {
        let range: Range<String.Index>
        /// Alumnos a los que puede referirse. Con más de uno, hay que preguntar.
        let candidates: [Int]
        let words: Int
        /// Nombre completo (o con un apellido) e inequívoco: se puede sustituir sin preguntar.
        let certain: Bool
        /// El nombre entero de un alumno (o uno de sus apodos), tal como está en la bóveda.
        var full = false
        /// No coincide del todo: le falta o le sobra una letra (texto leído de una imagen).
        var approximate = false
    }

    private struct Sequence {
        let words: [String]
        var owners: [Int]
        let primary: Bool
    }

    let students: [Student]
    private var sequences: [String: [Sequence]] = [:]
    private var tokens: [String: [Int]] = [:]
    private var tokensByLength: [Int: [String]] = [:]
    private static let separators: Set<Character> = [" ", "\u{A0}", "\u{202F}", "\t", "_", "-", "\u{2010}", "\u{2011}", "\u{2013}", ".", ",", "'", "’", "\n", "\r\n", "\r"]

    init(students: [Student]) {
        self.students = students
        for (i, s) in students.enumerated() {
            for (seq, primary) in Self.sequences(for: s) { add(seq, owner: i, primary: primary) }
            for t in Set(TextMatch.nameTokens(s.name) + s.aliases.flatMap(TextMatch.nameTokens)) {
                tokens[t, default: []].append(i)
            }
        }
        for k in sequences.keys { sequences[k]!.sort { $0.words.count > $1.words.count } }
        for t in tokens.keys where t.count >= 5 { tokensByLength[t.count, default: []].append(t) }
    }

    private func add(_ words: [String], owner: Int, primary: Bool) {
        guard let first = words.first else { return }
        if let j = sequences[first]?.firstIndex(where: { $0.words == words }) {
            let cur = sequences[first]![j]
            if cur.owners.contains(owner) { return }
            // Si es el nombre exacto de un alumno y solo una variante de otro, manda el exacto.
            if cur.primary && !primary { return }
            if primary && !cur.primary {
                sequences[first]![j] = Sequence(words: words, owners: [owner], primary: true)
            } else {
                sequences[first]![j].owners.append(owner)
            }
        } else {
            sequences[first, default: []].append(Sequence(words: words, owners: [owner], primary: primary))
        }
    }

    static func sequences(for s: Student) -> [([String], Bool)] {
        var out: [([String], Bool)] = []
        let all = Tokenizer.words(s.name).map(\.folded)
        func joined(_ w: [String]) -> [String] { [w.joined()] }
        func addForms(given g: [String], surnames sn: [String]) {
            guard !g.isEmpty, !sn.isEmpty else { return }
            out.append((g + sn, false))
            out.append((sn + g, false))
            out.append((joined(g + sn), false))
            out.append((joined(sn + g), false))
            // Con un solo apellido («María López») o solo el primer nombre («José Fernández»).
            let firstSurname = Array(sn.prefix(1 + (sn.prefix { TextMatch.stopWords.contains($0) }.count)))
            for gg in Set([g, [g[0]]]) {
                for ss in Set([sn, firstSurname]) where gg.count + ss.count >= 2 {
                    out.append((gg + ss, false))
                    out.append((ss + gg, false))
                    out.append((joined(gg + ss), false))
                }
            }
        }
        if all.count >= 2 {
            out.append((all, true))
            out.append((joined(all), false))
            if let g = s.given, let sn = s.surnames {
                addForms(given: Tokenizer.words(g).map(\.folded), surnames: Tokenizer.words(sn).map(\.folded))
            } else {
                if all.count == 2 { addForms(given: [all[0]], surnames: [all[1]]) }
                else { addForms(given: Array(all.dropLast(2)), surnames: Array(all.suffix(2))) }
                if all.count > 2 {
                    out.append((Array(all.suffix(1) + all.dropLast(1)), false))
                }
            }
        }
        for a in s.aliases {
            let w = Tokenizer.words(a).map(\.folded)
            if w.count >= 2 {
                out.append((w, true))
                out.append((joined(w), false))
            }
        }
        return out
    }

    /// Con `fuzzy` también señala palabras que se diferencian en una letra: el texto leído de una imagen trae erratas.
    func matches(in text: String, words: [Word]? = nil, fuzzy: Bool = false) -> [Match] {
        guard !students.isEmpty else { return [] }
        let ws = words ?? Tokenizer.words(text)
        var out: [Match] = []
        var i = 0
        while i < ws.count {
            if let m = sequenceMatch(ws, at: i, in: text) {
                out.append(m)
                i += m.words
                continue
            }
            if var (owners, approx) = owners(ws[i], fuzzy), isSuspicious(ws[i]) {
                // «José Antonio» o «García López»: palabras seguidas que apuntan al mismo alumno van juntas.
                var n = 1
                while let k = nextName(ws, after: i + n - 1, in: text), let (next, a) = self.owners(ws[k], fuzzy), ws[k].capitalized || !ws[i].capitalized {
                    let common = owners.filter { next.contains($0) }
                    if common.isEmpty || sequenceMatch(ws, at: k, in: text) != nil { break }
                    owners = common
                    approx = approx && a
                    n = k - i + 1
                }
                out.append(Match(range: ws[i].range.lowerBound..<ws[i + n - 1].range.upperBound, candidates: owners, words: n, certain: false, approximate: approx))
                i += n
                continue
            }
            i += 1
        }
        return out
    }

    private static let particles: Set<String> = ["de", "del", "la", "las", "los", "el", "da", "do", "dos", "san", "santa", "van", "von"]

    /// Palabra siguiente del mismo nombre, saltando partículas («María del Mar», «Juan de la Cruz»).
    private func nextName(_ ws: [Word], after i: Int, in text: String) -> Int? {
        var k = i + 1
        while k < ws.count, separatorOK(text, ws[k - 1].range.upperBound, ws[k].range.lowerBound) {
            if tokens[ws[k].folded] != nil || !Self.particles.contains(ws[k].folded) || k - i > 2 { return k }
            k += 1
        }
        return nil
    }

    /// Alumnos a los que puede pertenecer una palabra, y si solo se parece.
    private func owners(_ w: Word, _ fuzzy: Bool) -> (owners: [Int], approximate: Bool)? {
        if let o = tokens[w.folded] { return (o, false) }
        let n = w.folded.count
        guard fuzzy, w.capitalized, n >= 5 else { return nil }
        var out: [Int] = []
        for len in (n - 1)...(n + 1) {
            for t in tokensByLength[len] ?? [] where TextMatch.oneLetterApart(t, w.folded) { out += tokens[t]!.filter { !out.contains($0) } }
        }
        return out.isEmpty ? nil : (out.sorted(), true)
    }

    private func isSuspicious(_ w: Word) -> Bool {
        w.capitalized || !TextMatch.commonWords.contains(w.folded)
    }

    private func sequenceMatch(_ ws: [Word], at i: Int, in text: String) -> Match? {
        guard let list = sequences[ws[i].folded] else { return nil }
        for seq in list where i + seq.words.count <= ws.count {
            let n = seq.words.count
            guard (0..<n).allSatisfy({ ws[i + $0].folded == seq.words[$0] }) else { continue }
            guard (0..<(n - 1)).allSatisfy({ separatorOK(text, ws[i + $0].range.upperBound, ws[i + $0 + 1].range.lowerBound) }) else { continue }
            let single = n == 1
            return Match(range: ws[i].range.lowerBound..<ws[i + n - 1].range.upperBound, candidates: seq.owners, words: n,
                         certain: seq.owners.count == 1 && (!single || ws[i].folded.count >= 6), full: seq.primary)
        }
        return nil
    }

    private func separatorOK(_ text: String, _ a: String.Index, _ b: String.Index) -> Bool {
        let gap = text[a..<b]
        return !gap.isEmpty && gap.count <= 4 && gap.allSatisfy { Self.separators.contains($0) }
            && gap.filter { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }.count <= 1
            // «…con Ana. Gil…» es otra frase.
            && !(gap.contains(".") && gap.contains(where: { $0.isWhitespace }) && text[a...].hasPrefix(". "))
    }
}
