import Foundation

/// Datos personales que no son nombres.
public enum PIIKind: String, CaseIterable, Sendable {
    case dni, phone, email, iban, birthDate

    public var label: String {
        switch self {
        case .dni: return tr("DNI o NIE")
        case .phone: return tr("Teléfono")
        case .email: return tr("Correo")
        case .iban: return tr("Cuenta bancaria")
        case .birthDate: return tr("Fecha de nacimiento")
        }
    }
}

enum PII {
    static let nameKind = "name"

    /// Forma de comparar un dato tapado: el mismo teléfono escrito de otra manera es el mismo.
    static func key(_ kind: String, _ value: String) -> String {
        switch kind {
        case PIIKind.phone.rawValue:
            var d = value.filter { $0.isASCII && $0.isNumber }
            if d.hasPrefix("0034") { d.removeFirst(4) } else if d.hasPrefix("34"), d.count == 11 { d.removeFirst(2) }
            return d
        case PIIKind.dni.rawValue, PIIKind.iban.rawValue: return value.uppercased().filter { $0.isLetter || $0.isNumber }
        case PIIKind.email.rawValue: return value.lowercased()
        case PIIKind.birthDate.rawValue:
            if let d = date(fromText: value), let y = d.year, let m = d.month, let day = d.day { return "\(y)-\(m)-\(day)" }
            return Tokenizer.fold(value)
        default: return Tokenizer.words(value).map(\.folded).joined(separator: " ")
        }
    }

    /// Qué tipo de dato es una etiqueta («TELÉFONO», «PHONE», «16 años»…), en cualquiera de los idiomas de la app.
    static func kind(ofLabel inner: String) -> String? {
        let f = Tokenizer.fold(inner)
        let table: [(String, [String])] = [(PIIKind.phone.rawValue, ["telefono", "phone", "telefon"]), (PIIKind.email.rawValue, ["correo", "email", "correu"]),
                                           (PIIKind.dni.rawValue, ["dni"]), (PIIKind.iban.rawValue, ["iban"]), (nameKind, ["nombre", "name", "nom"]),
                                           (PIIKind.birthDate.rawValue, ["fecha", "date", "data"])]
        if let k = table.first(where: { $0.1.contains(f) }) { return k.0 }
        if f.range(of: "^[0-9]+ (anos|years|anys)$", options: .regularExpression) != nil { return PIIKind.birthDate.rawValue }
        return nil
    }

    struct Match {
        let range: Range<String.Index>
        let kind: PIIKind
        let replacement: String
    }

    private static func re(_ p: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: [.caseInsensitive])
    }

    private static let email = re("(?<![\\p{L}0-9._%+-])[\\p{L}0-9._%+-]+@[\\p{L}0-9-]+(?:\\.[\\p{L}0-9-]+)*\\.[\\p{L}]{2,}")
    private static let iban = re("(?<![A-Z0-9])ES[0-9]{2}(?:[ -]?[0-9]{4}){5}(?![0-9])")
    private static let dni = re("(?<![\\p{L}0-9])(?:[0-9]{8}|[0-9]{1,2}\\.[0-9]{3}\\.[0-9]{3})[ .-]?[A-Z](?![\\p{L}0-9])|(?<![\\p{L}0-9])[XYZ][ .-]?[0-9]{7}[ .-]?[A-Z](?![\\p{L}0-9])")
    private static let phone = re("(?<![\\p{L}0-9+.,/-])(?:(?:\\+|00)34[ .-]?)?[6789][0-9]{2}(?:[ .-]?[0-9]{3}){2}(?![0-9])(?![.,][0-9])|(?<![\\p{L}0-9+.,/-])(?:(?:\\+|00)34[ .-]?)?[6789][0-9]{2}(?:[ .-]?[0-9]{2}){3}(?![0-9])(?![.,][0-9])|(?<![\\p{L}0-9+])\\+[1-9][0-9]{0,2}(?:[ .-]?[0-9]{2,4}){3,5}(?![0-9])")
    private static let birth = re("(?:nacid[oa]s?|nacimiento|f\\.? ?nac\\.?|fecha de nac\\w*\\.?|naci[oó]|naixement|nascuts?|nascuda|neix|born|birth\\w*(?: date)?|dob)[^0-9\\n]{0,20}([0-9]{1,2}[/.-][0-9]{1,2}[/.-](?:[0-9]{4}|[0-9]{2})|[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{1,2} de [\\p{L}]+ (?:de|del) [0-9]{4})")

    static func matches(in text: String) -> [Match] {
        guard text.unicodeScalars.contains(where: { $0 == "@" || ("0"..."9").contains($0) }) else { return [] }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var out: [Match] = []
        func add(_ r: NSRange, _ kind: PIIKind, _ rep: String) {
            guard let range = Range(r, in: text), !out.contains(where: { $0.range.overlaps(range) }) else { return }
            out.append(Match(range: range, kind: kind, replacement: rep))
        }
        for m in email.matches(in: text, range: full) { add(m.range, .email, tr("[CORREO]")) }
        for m in iban.matches(in: text, range: full) { add(m.range, .iban, "[IBAN]") }
        for m in dni.matches(in: text, range: full) where isDNI(ns.substring(with: m.range)) { add(m.range, .dni, "[DNI]") }
        for m in birth.matches(in: text, range: full) {
            let r = m.range(at: 1)
            let rep = age(fromText: ns.substring(with: r)).map { tr("[%d años]", $0) } ?? tr("[FECHA]")
            add(r, .birthDate, rep)
        }
        for m in phone.matches(in: text, range: full) { add(m.range, .phone, tr("[TELÉFONO]")) }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Se acepta con letra de control correcta, o si va en mayúscula y pegada al número.
    private static func isDNI(_ raw: String) -> Bool {
        let chars = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard let letter = chars.last else { return false }
        var digits = String(chars.dropLast())
        if let f = digits.first, let i = ["X", "Y", "Z"].firstIndex(of: f) { digits = String(i) + digits.dropFirst() }
        guard let n = Int(digits) else { return false }
        let table = Array("TRWAGMYFPDXBNJZSQVHLCKE")
        if table[n % 23] == letter { return true }
        return !raw.contains(" ") && raw.last!.isUppercase
    }

    /// Un número suelto de una celda que tiene forma de teléfono español.
    static func looksLikePhone(number: String) -> Bool {
        number.count == 9 && number.allSatisfy { $0.isASCII && $0.isNumber } && "6789".contains(number.first!)
    }

    // MARK: - Edad

    private static let months = ["enero": 1, "febrero": 2, "marzo": 3, "abril": 4, "mayo": 5, "junio": 6, "julio": 7, "agosto": 8,
                                 "septiembre": 9, "setiembre": 9, "octubre": 10, "noviembre": 11, "diciembre": 12,
                                 "gener": 1, "febrer": 2, "marc": 3, "maig": 5, "juny": 6, "juliol": 7, "agost": 8,
                                 "setembre": 9, "octubre ": 10, "novembre": 11, "desembre": 12]

    static func date(fromText raw: String) -> DateComponents? {
        let t = Tokenizer.fold(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        let nums = t.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        var d = 0, m = 0, y = 0
        if t.range(of: "^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}", options: .regularExpression) != nil, nums.count >= 3 {
            (y, m, d) = (nums[0], nums[1], nums[2])
        } else if let word = t.split(whereSeparator: { !$0.isLetter }).map(String.init).first(where: { months[$0] != nil }), nums.count >= 2 {
            (d, m, y) = (nums[0], months[word]!, nums[1])
        } else if nums.count >= 3, t.range(of: "^[0-9]{1,2}[/.-][0-9]{1,2}[/.-][0-9]{2,4}", options: .regularExpression) != nil {
            (d, m, y) = (nums[0], nums[1], nums[2])
            if m > 12 && d <= 12 { swap(&d, &m) }
        } else {
            return nil
        }
        if y < 100 { y += y > (Calendar.current.component(.year, from: Date()) % 100) ? 1900 : 2000 }
        guard (1...31).contains(d), (1...12).contains(m), (1900...2200).contains(y) else { return nil }
        return DateComponents(year: y, month: m, day: d)
    }

    static func age(_ birth: DateComponents, now: Date = Date()) -> Int? {
        let cal = Calendar(identifier: .gregorian)
        let t = cal.dateComponents([.year, .month, .day], from: now)
        guard let by = birth.year, let bm = birth.month, let bd = birth.day, let y = t.year, let m = t.month, let d = t.day else { return nil }
        let a = y - by - ((m, d) < (bm, bd) ? 1 : 0)
        return (0...120).contains(a) ? a : nil
    }

    static func age(fromText raw: String, now: Date = Date()) -> Int? {
        date(fromText: raw).flatMap { age($0, now: now) }
    }

    /// Fecha de Excel: días desde el 30-12-1899 (o desde 1904 en libros antiguos de Mac).
    static func age(fromExcelSerial raw: String, date1904: Bool, now: Date = Date()) -> Int? {
        guard let v = Double(raw), v > 1, v < 100_000 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let base = cal.date(from: date1904 ? DateComponents(year: 1904, month: 1, day: 1) : DateComponents(year: 1899, month: 12, day: 30))!
        let day = cal.date(byAdding: .day, value: Int(v), to: base)!
        return age(cal.dateComponents([.year, .month, .day], from: day), now: now)
    }
}
