import CryptoKit
import Foundation

/// Clave anterior (de antes de un cambio de contraseña), para seguir leyendo respaldos antiguos.
struct OldKey: Codable {
    var salt: String
    var iterations: Int
    var key: String
}

struct VaultPayload: Codable {
    var prefix: String
    var nextNumber: Int
    var students: [Student]
    var history: [HistoryEntry] = []
    var oldKeys: [OldKey] = []
    var dismissedPairs: [String] = []
    var terms: [CustomTerm] = []
    var profiles: [ColumnProfile] = []
    var hidden: [HiddenValue] = []
    /// Siguiente número de cada tipo de dato tapado. No se reinicia nunca: un número no se repite.
    var hiddenNext: [String: Int] = [:]

    init(prefix: String) {
        self.prefix = prefix
        nextNumber = 1
        students = []
    }

    enum CodingKeys: String, CodingKey { case prefix, nextNumber, students, history, oldKeys, dismissedPairs, terms, profiles, hidden, hiddenNext }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prefix = try c.decode(String.self, forKey: .prefix)
        nextNumber = try c.decode(Int.self, forKey: .nextNumber)
        students = try c.decode([Student].self, forKey: .students)
        history = try c.decodeIfPresent([HistoryEntry].self, forKey: .history) ?? []
        oldKeys = try c.decodeIfPresent([OldKey].self, forKey: .oldKeys) ?? []
        dismissedPairs = try c.decodeIfPresent([String].self, forKey: .dismissedPairs) ?? []
        terms = try c.decodeIfPresent([CustomTerm].self, forKey: .terms) ?? []
        profiles = try c.decodeIfPresent([ColumnProfile].self, forKey: .profiles) ?? []
        hidden = try c.decodeIfPresent([HiddenValue].self, forKey: .hidden) ?? []
        hiddenNext = try c.decodeIfPresent([String: Int].self, forKey: .hiddenNext) ?? [:]
    }
}

/// Un dato tapado (teléfono, DNI, correo, IBAN, fecha de nacimiento o nombre) que se puede revelar.
struct HiddenValue: Codable, Equatable {
    var kind: String
    var number: Int
    var value: String
    /// Etiquetas con que se ha dado, en la forma en que se buscan («telefono#3»).
    var keys: [String]
    var added: Date
}

struct VaultEnvelope: Codable {
    var format: String
    var version: Int
    var salt: String
    var iterations: Int
    var data: String
}

/// Diccionario cifrado código ↔ nombre. Solo vive en este Mac.
public final class Vault: @unchecked Sendable {
    public static let backupMarker = "RESPALDO_CIFRADO"
    static let version = 2
    static let historyLimit = 2000
    private static let fieldSeparator = "\u{1F}"

    public let url: URL
    public private(set) var salt: Data
    public private(set) var iterations: Int
    private var key: SymmetricKey
    private var password: String
    private var payload: VaultPayload
    private var byName: [String: Int] = [:]
    private var byCode: [String: Int] = [:]
    private var keyCache: [String: SymmetricKey] = [:]
    private var hiddenByValue: [String: Int] = [:]
    private var hiddenByKey: [String: [Int]] = [:]
    private var readOnly = false

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("AnonimizadorAlumnos", isDirectory: true)
            .appendingPathComponent("boveda.json")
    }

    public static func exists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private init(url: URL, salt: Data, iterations: Int, key: SymmetricKey, password: String, payload: VaultPayload) {
        self.url = url
        self.salt = salt
        self.iterations = iterations
        self.key = key
        self.password = password
        self.payload = payload
        rebuildIndex()
    }

    public static func create(at url: URL, password: String, prefix: String = "ALU") throws -> Vault {
        guard !exists(at: url) else { throw AnonError.vaultAlreadyExists }
        guard password.count >= 8 else { throw AnonError.weakPassword }
        let salt = Crypto.randomBytes(16)
        let iterations = Crypto.defaultIterations
        let key = try Crypto.deriveKey(password: password, salt: salt, iterations: iterations)
        let vault = Vault(url: url, salt: salt, iterations: iterations, key: key, password: password,
                          payload: VaultPayload(prefix: prefix))
        try vault.save()
        return vault
    }

    public static func open(at url: URL, password: String) throws -> Vault {
        let raw = try Data(contentsOf: url)
        guard let env = try? JSONDecoder().decode(VaultEnvelope.self, from: raw),
              let salt = Data(base64Encoded: env.salt),
              let sealed = Data(base64Encoded: env.data),
              env.iterations > 0, env.iterations <= 10_000_000
        else { throw AnonError.corruptVault }
        guard env.version <= version else { throw AnonError.newerVault }
        let key = try Crypto.deriveKey(password: password, salt: salt, iterations: env.iterations)
        let plain: Data
        do { plain = try Crypto.open(sealed, key: key) } catch { throw AnonError.wrongPassword }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let payload = try? dec.decode(VaultPayload.self, from: plain) else { throw AnonError.corruptVault }
        return Vault(url: url, salt: salt, iterations: env.iterations, key: key, password: password, payload: payload)
    }

    /// Copia en memoria para vistas previas: puede añadir alumnos, pero nunca guarda en disco.
    public func simulationCopy() -> Vault {
        let v = Vault(url: url, salt: salt, iterations: iterations, key: key, password: password, payload: payload)
        v.readOnly = true
        return v
    }

    /// Adopta los cambios hechos en una copia de trabajo. Lo que se haya anotado mientras tanto en el
    /// historial (por ejemplo, con los atajos de teclado) y las listas propias se conservan.
    public func adopt(_ other: Vault) throws {
        let previous = payload
        payload = other.payload
        let known = Set(payload.history.map(\.id))
        payload.history = (payload.history + previous.history.filter { !known.contains($0.id) }).sorted { $0.date < $1.date }
        payload.terms = previous.terms
        payload.profiles = previous.profiles
        // Los datos tapados que se hayan guardado mientras tanto (con los atajos de teclado, por ejemplo).
        for h in previous.hidden where !payload.hidden.contains(where: { $0.kind == h.kind && $0.number == h.number && $0.value == h.value }) {
            payload.hidden.append(h)
        }
        for (k, n) in previous.hiddenNext { payload.hiddenNext[k] = max(payload.hiddenNext[k] ?? 1, n) }
        rebuildIndex()
        do { try save() } catch {
            payload = previous
            rebuildIndex()
            throw error
        }
    }

    var previousVersionURL: URL { url.appendingPathExtension("bak") }

    public func save() throws {
        if readOnly { return }
        let out = try encoded()
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copia de la versión anterior por si algo sale mal al guardar.
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: previousVersionURL)
            try? fm.copyItem(at: url, to: previousVersionURL)
        }
        try out.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let sealed = try Crypto.seal(try enc.encode(payload), key: key)
        let env = VaultEnvelope(format: "anonimizador-alumnos", version: Self.version,
                                salt: salt.base64EncodedString(), iterations: iterations,
                                data: sealed.base64EncodedString())
        let outEnc = JSONEncoder()
        outEnc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try outEnc.encode(env)
    }

    // MARK: - Contraseña

    public func isPassword(_ candidate: String) -> Bool {
        candidate.precomposedStringWithCanonicalMapping == password.precomposedStringWithCanonicalMapping
    }

    /// Activa el desbloqueo con Touch ID.
    public func enableBiometrics(_ store: BiometricStore) throws { try store.enroll(secret: Data(password.utf8)) }

    /// Cambia la contraseña. Guarda la clave anterior dentro de la bóveda para poder leer los
    /// respaldos (columnas y carpetas) que se cifraron con ella.
    public func changePassword(to newPassword: String) throws {
        guard newPassword.count >= 8 else { throw AnonError.weakPassword }
        let state = (salt, iterations, key, password, payload)
        let newSalt = Crypto.randomBytes(16)
        let newKey = try Crypto.deriveKey(password: newPassword, salt: newSalt, iterations: Crypto.defaultIterations)
        payload.oldKeys.append(OldKey(salt: salt.base64EncodedString(), iterations: iterations,
                                      key: key.withUnsafeBytes { Data($0) }.base64EncodedString()))
        salt = newSalt
        iterations = Crypto.defaultIterations
        key = newKey
        password = newPassword
        do {
            try save()
            // La versión anterior seguiría abriéndose con la contraseña vieja.
            if !readOnly { try? FileManager.default.removeItem(at: previousVersionURL) }
        } catch {
            (salt, iterations, key, password, payload) = state
            throw error
        }
    }

    // MARK: - Alumnos

    public var students: [Student] { payload.students }
    public var prefix: String { payload.prefix }
    public var groups: [String] {
        Set(payload.students.flatMap(\.groups)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func setPrefix(_ newPrefix: String) throws {
        let p = newPrefix.uppercased().trimmingCharacters(in: .whitespaces)
        guard (1...6).contains(p.count), p.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            throw AnonError.invalidPrefix
        }
        payload.prefix = p
        try save()
    }

    /// Clave de comparación: sin mayúsculas, tildes ni espacios repetidos.
    public static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                  locale: Locale(identifier: "es_ES"))
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func cleanName(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func wordsKey(_ s: String) -> String {
        Tokenizer.words(s).map(\.folded).joined(separator: " ")
    }

    /// Claves por las que se reconoce a un alumno ya registrado.
    private static func keys(for s: Student) -> [String] {
        var out = [wordsKey(s.name)]
        if let g = s.given, let sn = s.surnames {
            out.append(wordsKey(g + " " + sn))
            // «Martín Pablo» y «Pablo Martín» pueden ser personas distintas: con dos palabras no se invierte.
            let inverted = wordsKey(sn + " " + g)
            if inverted.split(separator: " ").count >= 3 { out.append(inverted) }
        }
        out += s.aliases.map(wordsKey)
        return out.filter { !$0.isEmpty }
    }

    private func rebuildIndex() {
        byName = [:]
        byCode = [:]
        for (i, s) in payload.students.enumerated() { index(s, at: i) }
        hiddenByValue = [:]
        hiddenByKey = [:]
        for (i, h) in payload.hidden.enumerated() {
            if hiddenByValue[h.kind + "|" + PII.key(h.kind, h.value)] == nil { hiddenByValue[h.kind + "|" + PII.key(h.kind, h.value)] = i }
            for k in h.keys { hiddenByKey[k, default: []].append(i) }
        }
    }

    private func index(_ s: Student, at i: Int) {
        for (n, k) in Self.keys(for: s).enumerated() where n == 0 || byName[k] == nil { byName[k] = i }
        byCode[s.code.uppercased()] = i
        for c in s.aliasCodes where byCode[c.uppercased()] == nil { byCode[c.uppercased()] = i }
    }

    private func append(_ s: Student) {
        payload.students.append(s)
        index(s, at: payload.students.count - 1)
    }

    private func find(_ p: ParsedName) -> Int? {
        if let g = p.given, let s = p.surnames {
            return byName[Self.wordsKey(g + " " + s)]
        }
        return byName[Self.wordsKey(p.display)]
    }

    /// Devuelve el código del alumno, creándolo si es la primera vez que aparece.
    @discardableResult
    public func code(for p: ParsedName, group: String? = nil) -> (code: String, isNew: Bool) {
        let g = group.map(Self.cleanName).flatMap { $0.isEmpty ? nil : $0 }
        if let i = find(p) {
            if payload.students[i].given == nil, let given = p.given, let sn = p.surnames {
                payload.students[i].given = given
                payload.students[i].surnames = sn
                index(payload.students[i], at: i)
            }
            if let g, !payload.students[i].groups.contains(g) { payload.students[i].groups.append(g) }
            return (payload.students[i].code, false)
        }
        let code = newCode()
        append(Student(code: code, name: p.display, given: p.given, surnames: p.surnames, groups: g.map { [$0] } ?? []))
        return (code, true)
    }

    @discardableResult
    public func code(forName raw: String, group: String? = nil) -> (code: String, isNew: Bool) {
        code(for: ParsedName(raw), group: group)
    }

    private func newCode() -> String {
        var code: String
        repeat {
            code = String(format: "%@-%03d", payload.prefix, payload.nextNumber)
            payload.nextNumber += 1
        } while byCode[code] != nil
        return code
    }

    /// Código de un alumno ya registrado (sin crear uno nuevo).
    public func code(forExistingName raw: String) -> String? {
        find(ParsedName(raw)).map { payload.students[$0].code }
    }

    public func name(forCode code: String) -> String? { student(forCode: code)?.name }

    public func student(forCode code: String) -> Student? {
        byCode[code.uppercased()].map { payload.students[$0] }
    }

    /// Recupera un alumno a partir de un respaldo (por ejemplo, si se perdió la bóveda).
    /// Si el código ya es de otro alumno, no se toca la bóveda.
    @discardableResult
    public func restore(code rawCode: String, name: String, given: String? = nil, surnames: String? = nil) -> Bool {
        let code = rawCode.uppercased()
        guard byCode[code] == nil, byName[Self.wordsKey(name)] == nil else { return false }
        append(Student(code: code, name: Self.cleanName(name), given: given, surnames: surnames))
        if code.hasPrefix(payload.prefix + "-"), let n = Int(code.dropFirst(payload.prefix.count + 1)),
           n >= payload.nextNumber {
            payload.nextNumber = n + 1
        }
        return true
    }

    // MARK: - Edición

    @discardableResult
    public func addStudent(_ raw: String, group: String? = nil) throws -> Student {
        let p = ParsedName(raw)
        guard !Self.wordsKey(p.display).isEmpty else { throw AnonError.emptyName }
        guard find(p) == nil else { throw AnonError.duplicateName(p.display) }
        let c = code(for: p, group: group).code
        try save()
        return student(forCode: c)!
    }

    public func update(code: String, name: String, aliases: [String], groups: [String]) throws {
        guard let i = byCode[code.uppercased()] else { return }
        let p = ParsedName(name)
        let k = Self.wordsKey(p.display)
        guard !k.isEmpty else { throw AnonError.emptyName }
        if let other = find(p), other != i { throw AnonError.duplicateName(p.display) }
        let before = payload.students[i]
        if Self.wordsKey(before.name) != k || p.given != nil {
            payload.students[i].given = p.given
            payload.students[i].surnames = p.surnames
        }
        payload.students[i].name = p.display
        payload.students[i].aliases = Self.unique(aliases.map(Self.cleanName).filter { !Self.wordsKey($0).isEmpty })
        payload.students[i].groups = Self.unique(groups.map(Self.cleanName).filter { !$0.isEmpty })
        rebuildIndex()
        try save()
    }

    private static func unique(_ a: [String]) -> [String] {
        var seen = Set<String>()
        return a.filter { seen.insert($0).inserted }
    }

    /// Junta dos alumnos que en realidad son el mismo. Los códigos de ambos seguirán funcionando.
    public func merge(keep keepCode: String, drop dropCode: String) throws {
        guard let k = byCode[keepCode.uppercased()], let d = byCode[dropCode.uppercased()], k != d else { return }
        let drop = payload.students[d]
        var keep = payload.students[k]
        keep.aliases = Self.unique(keep.aliases + [drop.name] + drop.aliases).filter { $0 != keep.name }
        keep.aliasCodes = Self.unique(keep.aliasCodes + [drop.code] + drop.aliasCodes)
        keep.groups = Self.unique(keep.groups + drop.groups)
        if keep.given == nil { keep.given = drop.given; keep.surnames = drop.surnames }
        payload.students[k] = keep
        payload.students.remove(at: d)
        rebuildIndex()
        try save()
    }

    /// Borra alumnos. Los archivos que usen sus códigos ya no se podrán revelar.
    public func delete(codes: Set<String>) throws {
        // Los motes que apuntaban a un alumno borrado también son datos suyos.
        let removed = payload.students.filter { codes.contains($0.code) }
        let gone = Set(removed.flatMap { [$0.code] + $0.aliasCodes })
        payload.students.removeAll { codes.contains($0.code) }
        payload.terms.removeAll { gone.contains($0.label) }
        // Y los trozos de su nombre que se taparon con [NOMBRE-n].
        let words = removed.map { Set(([$0.name] + $0.aliases).flatMap { Tokenizer.words($0).map(\.folded) }) }
        payload.hidden.removeAll { h in
            let w = Set(Tokenizer.words(h.value).map(\.folded))
            return h.kind == PII.nameKind && !w.isEmpty && words.contains { w.isSubset(of: $0) }
        }
        rebuildIndex()
        try save()
        // La versión anterior todavía contendría a los alumnos borrados.
        if !readOnly { try? FileManager.default.removeItem(at: previousVersionURL) }
    }

    /// Alumnos que desaparecerían al borrar una clase (los que no están en ninguna otra).
    public func studentsOnly(inGroup group: String) -> [Student] {
        payload.students.filter { $0.groups == [group] }
    }

    /// Borra una clase: elimina a los alumnos que solo están en ella y la quita del resto.
    @discardableResult
    public func deleteGroup(_ group: String) throws -> Int {
        let gone = Set(studentsOnly(inGroup: group).map(\.code))
        for i in payload.students.indices { payload.students[i].groups.removeAll { $0 == group } }
        try delete(codes: gone)
        return gone.count
    }

    public func renameGroup(_ old: String, to new: String) throws {
        let n = Self.cleanName(new)
        guard !n.isEmpty else { return }
        for i in payload.students.indices where payload.students[i].groups.contains(old) {
            payload.students[i].groups = Self.unique(payload.students[i].groups.map { $0 == old ? n : $0 })
        }
        try save()
    }

    public func assign(codes: Set<String>, toGroup group: String) throws {
        let g = Self.cleanName(group)
        guard !g.isEmpty else { return }
        for i in payload.students.indices where codes.contains(payload.students[i].code) && !payload.students[i].groups.contains(g) {
            payload.students[i].groups.append(g)
        }
        try save()
    }

    // MARK: - Duplicados

    public struct DuplicatePair: Identifiable, Sendable {
        public let a: Student
        public let b: Student
        public var id: String { a.code + "|" + b.code }
    }

    /// Parejas que parecen el mismo alumno escrito de dos formas.
    public func possibleDuplicates() -> [DuplicatePair] {
        let list = payload.students.map { ($0, Tokenizer.words($0.name).map(\.folded).filter { !TextMatch.stopWords.contains($0) }) }
        let dismissed = Set(payload.dismissedPairs)
        var out: [DuplicatePair] = []
        for i in list.indices {
            for j in list.indices where j > i {
                let (a, wa) = list[i], (b, wb) = list[j]
                guard !dismissed.contains(a.code + "|" + b.code), Self.similar(wa, wb) else { continue }
                out.append(DuplicatePair(a: a, b: b))
                if out.count >= 100 { return out }
            }
        }
        return out
    }

    static func similar(_ a: [String], _ b: [String]) -> Bool {
        let sa = Set(a), sb = Set(b)
        // Uno es una versión corta del otro: «María López» y «María López García».
        if min(sa.count, sb.count) >= 2, sa.isSubset(of: sb) || sb.isSubset(of: sa) {
            return a.first == b.first || sa.count == sb.count
        }
        // Una errata: «María Lopes García».
        guard a.count == b.count, a.count >= 2 else { return false }
        let diff = zip(a, b).filter { $0 != $1 }
        return diff.count == 1 && min(diff[0].0.count, diff[0].1.count) >= 4
            && TextMatch.oneLetterApart(diff[0].0, diff[0].1)
    }

    public func dismissDuplicate(_ pair: DuplicatePair) throws {
        payload.dismissedPairs.append(pair.id)
        try save()
    }

    // MARK: - Listas propias

    /// Palabras que se tapan siempre o no se tapan nunca.
    public var terms: [CustomTerm] { payload.terms }

    /// Etiquetas que usa la propia app.
    private static var reservedLabels: Set<String> {
        Set([Redactor.mask, "[DNI]", "[IBAN]", tr("[CORREO]"), tr("[TELÉFONO]"), tr("[FECHA]")])
    }

    /// Escribe la etiqueta como «[CENTRO]», o el código si es el de un alumno. Vacía: la siguiente libre.
    public func normalizedLabel(_ raw: String) throws -> String {
        let t = Self.cleanName(raw)
        if let s = student(forCode: t) { return s.code }
        let inner = t.uppercased().filter { $0.isLetter || $0.isNumber || " -_/.".contains($0) }.trimmingCharacters(in: .whitespaces)
        if inner.isEmpty {
            let used = Set(payload.terms.map(\.label))
            var n = 1
            while used.contains("[\(tr("OCULTO"))-\(n)]") { n += 1 }
            return "[\(tr("OCULTO"))-\(n)]"
        }
        let label = "[\(String(inner.prefix(30)))]"
        // Ni las de la app ni algo que se confunda con un dato tapado numerado («[DNI-3]»).
        let base = label.replacingOccurrences(of: "[-\\s]*[0-9]+\\]$", with: "]", options: .regularExpression)
        guard !Self.reservedLabels.contains(label), !Self.reservedLabels.contains(base), PII.kind(ofLabel: String(base.dropFirst().dropLast())) == nil || base == label
        else { throw AnonError.reservedLabel(label) }
        // La etiqueta la verá la IA: no puede llevar el nombre de un alumno.
        let check = Redactor(students: payload.students, policy: RedactionPolicy(hidePII: false)).quiet(label.capitalized)
        guard check.clean, !check.changed else { throw AnonError.labelHasName(label) }
        return label
    }

    @discardableResult
    public func addTerm(_ kind: CustomTerm.Kind, _ raw: String, label: String = "") throws -> CustomTerm {
        let text = Self.cleanName(raw)
        let key = TermMatcher.key(text)
        guard key.count >= 2 else { throw AnonError.termTooShort }
        if let same = payload.terms.first(where: { $0.key == key }) {
            throw same.kind == kind ? AnonError.termExists(text) : AnonError.termInOtherList(text)
        }
        // El nombre completo de un alumno nunca se puede dejar a la vista.
        if kind == .keep, let i = byName[Self.wordsKey(text)] { throw AnonError.termIsStudent(text, payload.students[i].code) }
        let t = CustomTerm(kind: kind, text: text, label: kind == .hide ? try normalizedLabel(label) : "")
        payload.terms.append(t)
        try save()
        return t
    }

    public func setLabel(_ label: String, forTerm id: UUID) throws {
        guard let i = payload.terms.firstIndex(where: { $0.id == id }) else { return }
        payload.terms[i].label = try normalizedLabel(label)
        try save()
    }

    public func removeTerm(_ id: UUID) throws {
        payload.terms.removeAll { $0.id == id }
        try save()
    }

    /// Etiquetas que al revelar vuelven a ser lo que eran: las que usa una sola palabra.
    public var revealableLabels: [String: String] {
        var out: [String: String] = [:]
        var repeated = Set<String>()
        for t in payload.terms where t.kind == .hide && t.label.hasPrefix("[") {
            if out[t.label] != nil { repeated.insert(t.label) }
            out[t.label] = t.text
        }
        return out.filter { !repeated.contains($0.key) && !Self.reservedLabels.contains($0.key) }
    }

    /// Buscador con los alumnos y las listas propias de esta bóveda.
    public func redactor(policy: RedactionPolicy = RedactionPolicy(), decisions: [String: Decision] = [:]) -> Redactor {
        let r = Redactor(students: payload.students, terms: payload.terms, policy: policy, decisions: decisions)
        if policy.coverBackup { r.sealer = sealer }
        if policy.keepHidden { r.numbered = { [self] kind, value, label in hiddenLabel(kind: kind, value: value, label: label) } }
        return r
    }

    // MARK: - Datos tapados

    /// Datos tapados que se pueden revelar.
    public var hiddenCount: Int { payload.hidden.count }

    /// Etiqueta numerada para un dato tapado: el mismo dato lleva siempre la misma. `label` es la de siempre,
    /// sin número («[TELÉFONO]»).
    func hiddenLabel(kind: String, value: String, label: String) -> String {
        let vkey = kind + "|" + PII.key(kind, value)
        let i: Int
        if let found = hiddenByValue[vkey] {
            i = found
        } else {
            let n = payload.hiddenNext[kind] ?? 1
            payload.hiddenNext[kind] = n + 1
            payload.hidden.append(HiddenValue(kind: kind, number: n, value: Self.cleanName(value), keys: [], added: Date()))
            i = payload.hidden.count - 1
            hiddenByValue[vkey] = i
        }
        let inner = String(label.dropFirst().dropLast())
        let key = Self.hiddenKey(inner, payload.hidden[i].number)
        if !payload.hidden[i].keys.contains(key) {
            payload.hidden[i].keys.append(key)
            hiddenByKey[key, default: []].append(i)
        }
        return "[\(inner)-\(payload.hidden[i].number)]"
    }

    /// Lo que había debajo de una etiqueta. Nil si no se conoce o si podría ser más de una cosa.
    public func hiddenValue(label: String, number: Int) -> String? {
        let values = Set((hiddenByKey[Self.hiddenKey(label, number)] ?? []).map { payload.hidden[$0].value })
        return values.count == 1 ? values.first : nil
    }

    static func hiddenKey(_ label: String, _ number: Int) -> String {
        Tokenizer.fold(label).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") + "#\(number)"
    }

    /// Recupera un dato tapado desde un respaldo (por ejemplo, si se perdió la bóveda).
    @discardableResult
    func restoreHidden(label inner: String, number: Int, value: String) -> Bool {
        let key = Self.hiddenKey(inner, number)
        guard hiddenByKey[key] == nil else { return false }
        let kind = PII.kind(ofLabel: inner) ?? "otro"
        payload.hidden.append(HiddenValue(kind: kind, number: number, value: value, keys: [key], added: Date()))
        let i = payload.hidden.count - 1
        hiddenByKey[key, default: []].append(i)
        if hiddenByValue[kind + "|" + PII.key(kind, value)] == nil { hiddenByValue[kind + "|" + PII.key(kind, value)] = i }
        payload.hiddenNext[kind] = max(payload.hiddenNext[kind] ?? 1, number + 1)
        return true
    }

    /// Olvida los datos tapados. Los números no se vuelven a usar.
    public func clearHidden() throws {
        payload.hidden = []
        rebuildIndex()
        try save()
        if !readOnly { try? FileManager.default.removeItem(at: previousVersionURL) }
    }

    // MARK: - Perfiles

    /// Qué hacer con las columnas de los archivos que se repiten.
    public var profiles: [ColumnProfile] { payload.profiles }

    /// Guarda un perfil; si ya hay uno con ese nombre, lo sustituye.
    public func saveProfile(_ p: ColumnProfile) throws {
        payload.profiles.removeAll { $0.id == p.id || Self.normalize($0.name) == Self.normalize(p.name) }
        payload.profiles.append(p)
        try save()
    }

    public func renameProfile(_ id: UUID, to name: String) throws {
        let n = Self.cleanName(name)
        guard !n.isEmpty, let i = payload.profiles.firstIndex(where: { $0.id == id }) else { return }
        guard !payload.profiles.contains(where: { $0.id != id && Self.normalize($0.name) == Self.normalize(n) }) else { throw AnonError.profileExists(n) }
        payload.profiles[i].name = n
        try save()
    }

    public func deleteProfile(_ id: UUID) throws {
        payload.profiles.removeAll { $0.id == id }
        try save()
    }

    /// Planes de un archivo: los del perfil que encaje o, si no hay ninguno, los que propone la app.
    public func plans(for doc: TabularDocument) -> [Int: SheetPlan] {
        let all = ColumnProfile.best(for: doc, in: payload.profiles)?.plans(for: doc) ?? Anonymizer.suggestPlans(for: doc)
        return all.filter { !$0.value.columns(.name).isEmpty }
    }

    // MARK: - Historial

    public var history: [HistoryEntry] { payload.history }

    public func log(_ entry: HistoryEntry) throws {
        payload.history.append(entry)
        if payload.history.count > Self.historyLimit {
            payload.history.removeFirst(payload.history.count - Self.historyLimit)
        }
        try save()
    }

    public func clearHistory() throws {
        payload.history = []
        try save()
    }

    // MARK: - Códigos

    public var knownPrefixes: [String] {
        var set = Set([payload.prefix])
        for c in byCode.keys {
            if let dash = c.firstIndex(of: "-") { set.insert(String(c[..<dash])) }
        }
        return set.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
    }

    /// Encuentra códigos como «ALU-007». Tolera los cambios que suelen hacer las IA:
    /// guiones tipográficos («ALU‑007»), espacios («ALU 007») o sin guion («ALU007»).
    public func codeRegex(extraPrefixes: [String] = []) -> NSRegularExpression {
        let all = Set(knownPrefixes + extraPrefixes).sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        let alts = all.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = "(?<![\\p{L}0-9])(\(alts))([ \\u00A0]?[-\\u2010-\\u2015\\u2212_][ \\u00A0]?|[ \\u00A0])?([0-9]{3,})(?![0-9])"
        // El patrón solo contiene letras escapadas: no puede fallar.
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // MARK: - Respaldo cifrado

    /// Cabecera de la columna de respaldo. Lleva la sal para poder descifrar aunque se pierda la bóveda.
    public var backupHeader: String {
        "\(Self.backupMarker) (no modificar) k1.\(salt.base64URL).\(iterations)"
    }

    /// Cifra código y nombre juntos: así el respaldo sirve aunque la IA desordene las filas.
    public func encryptForBackup(code: String, name: String) throws -> String {
        var fields = [code, Self.cleanName(name)]
        // Con nombre y apellidos por separado, al revelar cada uno vuelve a su columna.
        if let s = student(forCode: code), let g = s.given, let sn = s.surnames { fields += [g, sn] }
        return try Crypto.seal(Data(fields.joined(separator: Self.fieldSeparator).utf8), key: key).base64URL
    }

    public static func isBackupHeader(_ text: String) -> Bool { parseBackupHeader(text) != nil }

    static func parseBackupHeader(_ text: String) -> (salt: Data, iterations: Int)? {
        guard text.contains(backupMarker) else { return nil }
        let re = try! NSRegularExpression(pattern: "k1\\.([A-Za-z0-9_-]+)\\.([0-9]{1,8})")
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let salt = Data(base64URL: ns.substring(with: m.range(at: 1))),
              let it = Int(ns.substring(with: m.range(at: 2))), it > 0, it <= 10_000_000
        else { return nil }
        return (salt, it)
    }

    /// ¿El respaldo se creó con esta misma bóveda (aunque después cambiara la contraseña)?
    public func ownsBackup(header: String) -> Bool {
        guard let (s, it) = Self.parseBackupHeader(header) else { return false }
        if s == salt && it == iterations { return true }
        return payload.oldKeys.contains { $0.salt == s.base64EncodedString() && $0.iterations == it }
    }

    public struct BackupContent: Sendable {
        /// Nil en los respaldos de la primera versión, que solo guardaban el nombre.
        public let code: String?
        public let name: String
        public var given: String?
        public var surnames: String?
    }

    /// Claves con las que puede estar cifrado un respaldo: la de ahora, las de antes de cambiar la contraseña
    /// o, si es de otra bóveda, la que sale de su contraseña.
    private func backupKeys(_ header: String, _ otherPassword: String?) -> [SymmetricKey] {
        guard let (hSalt, hIt) = Self.parseBackupHeader(header) else { return [] }
        if hSalt == salt && hIt == iterations { return [key] }
        if let old = payload.oldKeys.first(where: { $0.salt == hSalt.base64EncodedString() && $0.iterations == hIt }),
           let raw = Data(base64Encoded: old.key) {
            return [SymmetricKey(data: raw)]
        }
        var keys: [SymmetricKey] = []
        for pw in [password, otherPassword].compactMap({ $0 }) where !pw.isEmpty {
            let id = header + "\u{1F}" + pw
            if let k = keyCache[id] { keys.append(k); continue }
            guard let k = try? Crypto.deriveKey(password: pw, salt: hSalt, iterations: hIt) else { continue }
            keyCache[id] = k
            keys.append(k)
        }
        return keys
    }

    public func decryptBackup(_ token: String, header: String, otherPassword: String? = nil) -> BackupContent? {
        guard let text = openBackup(token, header: header, otherPassword: otherPassword).flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        let parts = text.components(separatedBy: Self.fieldSeparator)
        switch parts.count {
        case 2: return BackupContent(code: parts[0].uppercased(), name: parts[1])
        case 4: return BackupContent(code: parts[0].uppercased(), name: parts[1], given: parts[2], surnames: parts[3])
        default: return BackupContent(code: nil, name: text)
        }
    }

    /// Cifra un respaldo cualquiera, por ejemplo lo que se tapa en un PDF.
    public func sealBackup(_ data: Data) throws -> String { try Crypto.seal(data, key: key).base64URL }

    public func openBackup(_ token: String, header: String, otherPassword: String? = nil) -> Data? {
        guard let data = Data(base64URL: token), data.count > 28 else { return nil }
        for k in backupKeys(header, otherPassword) {
            if let plain = try? Crypto.open(data, key: k) { return plain }
        }
        return nil
    }

    /// Para guardar cifrado, dentro del propio archivo, lo que se tapa.
    public var sealer: BackupSealer { BackupSealer(header: backupHeader) { [self] in try sealBackup($0) } }
}
