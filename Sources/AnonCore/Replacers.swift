import Foundation
import NaturalLanguage

/// Encuentra trozos de texto que hay que sustituir (nombres → códigos, o códigos → nombres).
public protocol TextReplacer: AnyObject {
    func matches(in text: String) -> [(range: Range<String.Index>, replacement: String)]
}

extension TextReplacer {
    public func replace(in text: String) -> (String, Int) {
        let m = matches(in: text)
        guard !m.isEmpty else { return (text, 0) }
        var s = text
        for (r, rep) in m.reversed() { s.replaceSubrange(r, with: rep) }
        return (s, m.count)
    }
}

/// Qué hacer con un hallazgo dudoso.
public enum Decision: Hashable, Sendable {
    case ignore
    case code(String)
    case mask
}

/// Algo que parece un nombre pero que no se puede sustituir sin preguntar.
public struct Finding: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Nombre o apellido suelto de algún alumno de la bóveda.
        case loose
        /// Parece una persona que no está en la bóveda.
        case person
    }

    public let id: String
    public let kind: Kind
    /// Archivo al que pertenece (vacío si solo hay uno).
    public let source: String
    public let place: String
    public let word: String
    public let before: String
    public let after: String
    public let candidates: [String]
    /// Solo se parece al nombre (texto leído de una imagen, con posibles erratas).
    public var approximate = false

    /// Los hallazgos de la misma palabra se deciden juntos.
    public var groupKey: String { (kind == .loose ? "l:" : "p:") + Tokenizer.words(word).map(\.folded).joined(separator: " ") }
}

public struct RedactionPolicy: Sendable {
    public var hidePII = true
    /// Buscar también personas que no están en la bóveda (reconocimiento de nombres de macOS, sin internet).
    public var detectPeople = false
    /// Guardar cifrado, dentro del PDF o la imagen, lo que se tapa, para poder revelarlo.
    public var coverBackup = true
    /// Numerar cada dato tapado («[TELÉFONO-1]») y guardarlo en la bóveda para poder revelarlo.
    public var keepHidden = true
    public init(hidePII: Bool = true, detectPeople: Bool = false, coverBackup: Bool = true, keepHidden: Bool = true) {
        self.hidePII = hidePII
        self.detectPeople = detectPeople
        self.coverBackup = coverBackup
        self.keepHidden = keepHidden
    }
}

/// Cifra con la clave de la bóveda lo que se guarda dentro de un archivo.
public struct BackupSealer: Sendable {
    /// Lleva la sal: con la contraseña se puede descifrar aunque se pierda la bóveda.
    public let header: String
    let seal: @Sendable (Data) throws -> String

    public init(header: String, seal: @escaping @Sendable (Data) throws -> String) {
        self.header = header
        self.seal = seal
    }
}

/// Sustituye nombres de alumnos por su código, oculta datos personales y aplica las listas propias.
/// Lo dudoso lo anota en `findings` para que decida la persona; en la segunda pasada se aplican las decisiones.
public final class Redactor: TextReplacer {
    public static let mask = "[NOMBRE]"
    /// Un dato tapado con número: la etiqueta, un guion (o un espacio, si la IA lo ha cambiado) y el número.
    static let numberedPattern = try! NSRegularExpression(pattern: "\\[\\s*([^\\[\\]\\n]{1,40}?)\\s*[-\\u2010-\\u2015\\s]\\s*([0-9]{1,6})\\s*\\]")

    private let matcher: NameMatcher
    private let hide: TermMatcher
    private let keep: TermMatcher
    private let labels: Set<String>
    private let policy: RedactionPolicy
    private let decisions: [String: Decision]
    private var seen = Set<String>()
    public var source = ""
    public var place = ""
    /// Si está, lo que se tapa en PDF e imágenes se guarda cifrado dentro del archivo.
    public var sealer: BackupSealer?
    /// Si está, cada dato tapado lleva su número y se guarda en la bóveda («[TELÉFONO-1]»).
    var numbered: ((_ kind: String, _ value: String, _ label: String) -> String)?
    /// Datos tapados con número en esta pasada: etiqueta y lo que había debajo.
    public private(set) var usedHidden: [String: String] = [:]
    public private(set) var findings: [Finding] = []
    public private(set) var usedCodes = Set<String>()
    public private(set) var pii: [PIIKind: Int] = [:]

    public init(students: [Student], terms: [CustomTerm] = [], policy: RedactionPolicy = RedactionPolicy(), decisions: [String: Decision] = [:]) {
        matcher = NameMatcher(students: students)
        hide = TermMatcher(terms.filter { $0.kind == .hide })
        keep = TermMatcher(terms.filter { $0.kind == .keep })
        labels = Set(terms.map(\.label).filter { $0.hasPrefix("[") })
        self.policy = policy
        self.decisions = decisions
    }

    public var piiTotal: Int { pii.values.reduce(0, +) }
    /// Hallazgos para los que no hay decisión.
    public var undecided: [Finding] { findings.filter { decisions[$0.id] == nil } }

    /// La etiqueta con que se tapa un dato: numerada si se puede revelar.
    func label(kind: String, value: String, plain: String) -> String {
        guard let numbered else { return plain }
        let l = numbered(kind, value, plain)
        usedHidden[l] = value
        return l
    }

    func at(_ place: String, source: String? = nil) -> Redactor {
        self.place = place
        if let source { self.source = source }
        return self
    }

    // MARK: - Lo que se sustituye sin preguntar

    struct Sure {
        let range: Range<String.Index>
        let replacement: String
        var code: String?
        var pii: PIIKind?
    }

    /// Trozos de texto que no se solapan, en orden.
    private struct Spans {
        private var list: [Range<String.Index>] = []
        var isEmpty: Bool { list.isEmpty }

        init(_ ranges: [Range<String.Index>] = []) { ranges.forEach { insert($0) } }

        /// Posición del primero que acaba después de `i`.
        private func first(endingAfter i: String.Index) -> Int {
            var lo = 0, hi = list.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if list[mid].upperBound <= i { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        func overlaps(_ r: Range<String.Index>) -> Bool {
            let k = first(endingAfter: r.lowerBound)
            return k < list.count && list[k].lowerBound < r.upperBound
        }

        func contains(_ r: Range<String.Index>) -> Bool {
            let k = first(endingAfter: r.lowerBound)
            return k < list.count && list[k].lowerBound <= r.lowerBound && r.upperBound <= list[k].upperBound
        }

        mutating func insert(_ r: Range<String.Index>) { list.insert(r, at: first(endingAfter: r.lowerBound)) }
    }

    private struct Analysis {
        private(set) var sure: [Sure] = []
        var doubtful: [NameMatcher.Match] = []
        private var taken = Spans()
        /// Trozos que la persona ha pedido no tapar nunca.
        var kept = Spans()

        mutating func add(_ s: Sure) {
            sure.append(s)
            taken.insert(s.range)
        }

        func isKept(_ r: Range<String.Index>) -> Bool { kept.contains(r) }
        func isTaken(_ r: Range<String.Index>) -> Bool { taken.overlaps(r) }
    }

    private func analyze(_ text: String, recognized: Bool) -> Analysis {
        var a = Analysis()
        guard !text.isEmpty else { return a }
        a.kept = Spans(keep.matches(in: text).map(\.range))
        // Una etiqueta ya puesta («[CENTRO]») no se vuelve a tapar.
        if !labels.isEmpty, text.contains("[") {
            for l in labels {
                var from = text.startIndex
                while let r = text.range(of: l, options: .caseInsensitive, range: from..<text.endIndex) {
                    if !a.kept.overlaps(r) { a.kept.insert(r) }
                    from = r.upperBound
                }
            }
        }
        // Ni un dato tapado con número («[TELÉFONO-3]», «[16 años-2]»).
        if text.contains("[") {
            let ns = text as NSString
            for m in Self.numberedPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                // Solo si es de verdad una etiqueta de la app: «[Grupo de Ana Gil - 2]» se revisa como siempre.
                guard PII.kind(ofLabel: ns.substring(with: m.range(at: 1))) != nil, let r = Range(m.range, in: text), !a.kept.overlaps(r) else { continue }
                a.kept.insert(r)
            }
        }
        let words = Tokenizer.words(text)
        let names = matcher.matches(in: text, words: words, fuzzy: recognized)

        // Si dos se solapan gana lo más largo y, a igualdad, lo que pidió la persona.
        var options: [Sure] = hide.matches(in: text).map { m in
            Sure(range: m.range, replacement: m.term.label, code: m.term.label.hasPrefix("[") ? nil : m.term.label)
        }
        if policy.hidePII { options += PII.matches(in: text).map { Sure(range: $0.range, replacement: $0.replacement, pii: $0.kind) } }
        options = options.filter { !a.isKept($0.range) }
        options += names.filter { $0.certain && ($0.full || !a.isKept($0.range)) }.map { m in
            let c = matcher.students[m.candidates[0]].code
            return Sure(range: m.range, replacement: c, code: c)
        }
        let length = options.map { text.utf16.distance(from: $0.range.lowerBound, to: $0.range.upperBound) }
        for i in options.indices.sorted(by: { (-length[$0], $0) < (-length[$1], $1) }) where !a.isTaken(options[i].range) { a.add(options[i]) }

        // Lo que queda fuera de lo anterior se vuelve a mirar, por si sobró un trozo de un nombre.
        let rest: [NameMatcher.Match]
        if a.sure.isEmpty && a.kept.isEmpty {
            rest = names
        } else {
            rest = matcher.matches(in: text, words: words.filter { !a.isTaken($0.range) && !a.isKept($0.range) }, fuzzy: recognized)
        }
        for m in rest where !a.isTaken(m.range) {
            if m.certain {
                let c = matcher.students[m.candidates[0]].code
                a.add(Sure(range: m.range, replacement: c, code: c))
            } else {
                a.doubtful.append(m)
            }
        }
        return a
    }

    public func matches(in text: String) -> [(range: Range<String.Index>, replacement: String)] { matches(in: text, recognized: false) }

    /// `recognized`: el texto se ha leído de una imagen y puede traer erratas.
    func matches(in text: String, recognized: Bool) -> [(range: Range<String.Index>, replacement: String)] {
        let a = analyze(text, recognized: recognized)
        var out: [(range: Range<String.Index>, replacement: String)] = []
        for s in a.sure {
            out.append((s.range, final(s, text)))
            if let c = s.code { usedCodes.insert(c) }
            if let k = s.pii { pii[k, default: 0] += 1 }
        }
        for m in a.doubtful {
            if let rep = decide(.loose, text, m.range, m.candidates.map { matcher.students[$0].code }, approximate: m.approximate) { out.append((m.range, rep)) }
        }
        if policy.detectPeople, text.count >= 12 {
            for r in Self.people(in: text) where !a.isTaken(r) && !a.isKept(r) && !a.doubtful.contains(where: { $0.range.overlaps(r) }) {
                if let rep = decide(.person, text, r, []) { out.append((r, rep)) }
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Para valores calculados de fórmulas: sustituye lo seguro sin anotar hallazgos.
    /// `clean` es falso si queda algo dudoso.
    func quiet(_ text: String, brackets: Bool = true) -> (text: String, changed: Bool, clean: Bool) {
        let a = analyze(text, recognized: false)
        var s = text
        for r in a.sure.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let rep = final(r, text)
            s.replaceSubrange(r.range, with: brackets ? rep : rep.filter { $0 != "[" && $0 != "]" })
        }
        return (s, !a.sure.isEmpty, a.doubtful.isEmpty)
    }

    /// Un dato personal, con su número si se puede revelar.
    private func final(_ s: Sure, _ text: String) -> String {
        guard let k = s.pii else { return s.replacement }
        return label(kind: k.rawValue, value: String(text[s.range]), plain: s.replacement)
    }

    /// Lo que se sustituiría sin preguntar, sin anotar nada. Sirve para comprobar el resultado.
    func leftovers(in text: String) -> [Sure] { analyze(text, recognized: false).sure }

    // MARK: - Lo dudoso

    private func decide(_ kind: Finding.Kind, _ text: String, _ r: Range<String.Index>, _ codes: [String], approximate: Bool = false) -> String? {
        let offset = text.unicodeScalars.distance(from: text.unicodeScalars.startIndex, to: r.lowerBound)
        let id = [source, place, String(offset), text].joined(separator: "\u{1F}")
        if seen.insert(id).inserted {
            let before = String(text[..<r.lowerBound].suffix(45)).replacingOccurrences(of: "\n", with: " ")
            let after = String(text[r.upperBound...].prefix(45)).replacingOccurrences(of: "\n", with: " ")
            findings.append(Finding(id: id, kind: kind, source: source, place: place, word: String(text[r]),
                                    before: before, after: after, candidates: codes, approximate: approximate))
        }
        switch decisions[id] {
        case .code(let c):
            usedCodes.insert(c)
            return c
        case .mask: return label(kind: PII.nameKind, value: String(text[r]), plain: Self.mask)
        case .ignore, .none: return nil
        }
    }

    /// Si macOS sabe reconocer nombres de persona en este Mac. El modelo viene con el sistema,
    /// pero algunas instalaciones (como las máquinas virtuales de integración continua) no lo traen.
    public static let canDetectPeople = !people(in: "Ayer hablé con Laura Martínez sobre el examen.").isEmpty

    static func people(in text: String) -> [Range<String.Index>] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [Range<String.Index>] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, r in
            // Los códigos (ALU-001) y las máscaras no son personas.
            if tag == .personalName, text[r].first?.isUppercase == true, !text[r].contains(where: { $0.isNumber }) { out.append(r) }
            return true
        }
        return out
    }
}

/// Propuesta inicial para la revisión: si la palabra solo puede ser un alumno, sustituirla.
public enum ReviewDefaults {
    public static func decision(for f: Finding) -> Decision {
        guard f.kind == .loose, f.candidates.count == 1 else { return .mask }
        // Una sola palabra parecida («Marta» por «María») puede ser otra persona.
        if f.approximate, Tokenizer.words(f.word).count < 2 { return .mask }
        return .code(f.candidates[0])
    }
}

/// Sustituye códigos (ALU-001…) por el nombre real.
public final class CodeReplacer: TextReplacer {
    let vault: Vault
    /// Contraseña de otra bóveda, para los respaldos que vengan de ella.
    public var otherPassword: String?
    private let regex: NSRegularExpression
    /// Correspondencias propias del archivo (respaldos de otra bóveda): mandan sobre la bóveda.
    private let overrides: [String: String]
    /// El archivo viene de otra bóveda: sus códigos no tienen por qué coincidir con los de esta.
    private let foreign: Bool
    public private(set) var unknownCodes = Set<String>()
    public private(set) var usedCodes = Set<String>()
    /// Quita caracteres que no pueden ir en un nombre de archivo.
    public var safeForFileNames = false
    /// Etiquetas propias que vuelven a ser lo que eran («[CENTRO]»).
    private let labels: [String: String]
    /// Datos tapados que trae el propio archivo (respaldo de otra bóveda), por etiqueta.
    private let hidden: [String: String]

    public init(vault: Vault, overrides: [String: String] = [:], foreign: Bool = false, hidden: [String: String] = [:]) {
        self.vault = vault
        self.overrides = overrides
        self.foreign = foreign
        self.hidden = Dictionary(hidden.compactMap { k, v in Self.hiddenKey(k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
        labels = foreign ? [:] : vault.revealableLabels
        regex = vault.codeRegex(extraPrefixes: overrides.keys.compactMap { $0.split(separator: "-").first.map(String.init) })
    }

    public func matches(in text: String) -> [(range: Range<String.Index>, replacement: String)] {
        let ns = text as NSString
        var out: [(range: Range<String.Index>, replacement: String)] = []
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let r = Range(m.range, in: text) else { continue }
            let prefix = ns.substring(with: m.range(at: 1)).uppercased()
            let code = prefix + "-" + ns.substring(with: m.range(at: 3))
            let sep = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            let exact = sep == "-"
            // Con prefijos muy cortos, «A 101» podría ser un aula: solo se acepta con guion.
            let hasDash = !sep.trimmingCharacters(in: .whitespaces).isEmpty
            if !hasDash && prefix.count < 3 { continue }
            guard var name = overrides[code] ?? (foreign ? nil : vault.name(forCode: code)) else {
                if exact { unknownCodes.insert(code) }
                continue
            }
            if safeForFileNames {
                name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            }
            usedCodes.insert(code)
            out.append((r, name))
        }
        guard text.contains("[") else { return out }
        // Datos tapados con número: vuelven a ser lo que eran.
        for m in Redactor.numberedPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let r = Range(m.range, in: text), !out.contains(where: { $0.range.overlaps(r) }), let n = Int(ns.substring(with: m.range(at: 2))) else { continue }
            let label = ns.substring(with: m.range(at: 1))
            guard var value = hidden[Vault.hiddenKey(label, n)] ?? (foreign ? nil : vault.hiddenValue(label: label, number: n)) else { continue }
            if safeForFileNames { value = value.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
            out.append((r, value))
        }
        for (label, original) in labels {
            var from = text.startIndex
            while let r = text.range(of: label, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                let name = safeForFileNames ? original.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") : original
                if !out.contains(where: { $0.range.overlaps(r) }) { out.append((r, name)) }
                from = r.upperBound
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// «[TELÉFONO-3]» → «telefono#3».
    static func hiddenKey(_ token: String) -> String? {
        let ns = token as NSString
        guard let m = Redactor.numberedPattern.firstMatch(in: token, range: NSRange(location: 0, length: ns.length)),
              let n = Int(ns.substring(with: m.range(at: 2))) else { return nil }
        return Vault.hiddenKey(ns.substring(with: m.range(at: 1)), n)
    }
}

/// Instrucciones para pegar en la IA junto con el archivo.
public enum AIPrompt {
    public static func text(prefix: String, backupColumn: Bool) -> String {
        var t = tr("Los alumnos de este material aparecen con códigos como %@-001, %@-002… en lugar de su nombre.", prefix, prefix)
        t += " " + tr("Mantén cada código exactamente igual, con su guion y sus ceros, y úsalo siempre que te refieras a un alumno.")
        t += " " + tr("No inventes códigos nuevos, no los abrevies y no intentes adivinar a quién corresponden.")
        t += " " + tr("Deja igual los textos entre corchetes, como %@: son datos ocultos.", "[NOMBRE-1]")
        if backupColumn {
            t += " " + tr("No modifiques ni borres la columna %@.", Vault.backupMarker)
        }
        t += " " + tr("Si devuelves un archivo, conserva los códigos en la misma columna.")
        return t
    }
}
