import Foundation

public struct Student: Codable, Hashable, Identifiable, Sendable {
    public var code: String
    public var name: String
    public var added: Date
    /// Nombre de pila y apellidos, cuando se conocen por separado.
    public var given: String?
    public var surnames: String?
    /// Otras formas de llamarlo («Mª López», «Pepe»).
    public var aliases: [String]
    /// Códigos antiguos que también le corresponden (tras fusionar duplicados).
    public var aliasCodes: [String]
    /// Clases o cursos («3ºB 2026-27»).
    public var groups: [String]
    public var id: String { code }

    public init(code: String, name: String, added: Date = Date(), given: String? = nil, surnames: String? = nil,
                aliases: [String] = [], aliasCodes: [String] = [], groups: [String] = []) {
        self.code = code
        self.name = name
        self.added = added
        self.given = given
        self.surnames = surnames
        self.aliases = aliases
        self.aliasCodes = aliasCodes
        self.groups = groups
    }

    enum CodingKeys: String, CodingKey { case code, name, added, given, surnames, aliases, aliasCodes, groups }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        added = try c.decode(Date.self, forKey: .added)
        given = try c.decodeIfPresent(String.self, forKey: .given)
        surnames = try c.decodeIfPresent(String.self, forKey: .surnames)
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        aliasCodes = try c.decodeIfPresent([String].self, forKey: .aliasCodes) ?? []
        groups = try c.decodeIfPresent([String].self, forKey: .groups) ?? []
    }

    public var groupsText: String { groups.joined(separator: ", ") }
}

/// Un nombre leído de una lista, con el nombre de pila y los apellidos si se distinguen.
public struct ParsedName: Hashable, Sendable {
    public let display: String
    public let given: String?
    public let surnames: String?

    public init(given: String, surnames: String) {
        let g = Vault.cleanName(given), s = Vault.cleanName(surnames)
        display = Vault.cleanName(g + " " + s)
        self.given = g.isEmpty || s.isEmpty ? nil : g
        self.surnames = g.isEmpty || s.isEmpty ? nil : s
    }

    /// «López García, María» se reconoce como apellidos y nombre.
    public init(_ raw: String) {
        let clean = Vault.cleanName(raw)
        let parts = clean.split(separator: ",", maxSplits: 1).map { Vault.cleanName(String($0)) }
        if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !parts[1].contains(",") {
            display = parts[1] + " " + parts[0]
            given = parts[1]
            surnames = parts[0]
        } else {
            display = clean
            given = nil
            surnames = nil
        }
    }
}

public struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    public enum Action: String, Codable, Sendable {
        case anonymizeFile, revealFile, anonymizeFolder, revealFolder, anonymizeText, revealText

        public var label: String {
            switch self {
            case .anonymizeFile: return tr("Archivo anonimizado")
            case .revealFile: return tr("Archivo revelado")
            case .anonymizeFolder: return tr("Carpeta anonimizada")
            case .revealFolder: return tr("Carpeta revelada")
            case .anonymizeText: return tr("Texto anonimizado")
            case .revealText: return tr("Texto revelado")
            }
        }
    }

    public var id: UUID
    public var date: Date
    public var action: Action
    /// Nombre del archivo, siempre con códigos en lugar de nombres.
    public var item: String
    public var codes: [String]
    /// Avisos sin resolver al terminar.
    public var pending: Int

    public init(action: Action, item: String, codes: [String], pending: Int = 0, date: Date = Date()) {
        id = UUID()
        self.date = date
        self.action = action
        self.item = item
        self.codes = codes
        self.pending = pending
    }
}
