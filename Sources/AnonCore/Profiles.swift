import Foundation

/// Qué hacer con las columnas de un tipo de archivo que se repite (por ejemplo, el que exporta la plataforma del centro).
public struct ColumnProfile: Codable, Hashable, Identifiable, Sendable {
    public struct Column: Codable, Hashable, Sendable {
        /// Encabezado, sin mayúsculas ni tildes. Vacío si no tenía.
        public var header: String
        public var role: ColumnRole
    }

    public struct Sheet: Codable, Hashable, Sendable {
        public var headerRow: Int
        public var columns: [Column]
        var titles: [String] { columns.map(\.header).filter { !$0.isEmpty } }
        var needed: [Column] { columns.filter { $0.role != .keep && !$0.header.isEmpty } }
    }

    public let id: UUID
    public var name: String
    public var sheets: [Sheet]
    public var addBackup: Bool
    public var group: String

    /// Encaje mínimo para aplicarlo sin que nadie lo elija.
    static let automaticFit = 0.6

    /// Perfil a partir de lo que hay marcado. Solo guarda las hojas con alguna columna marcada.
    public init(name: String, doc: TabularDocument, plans: [Int: SheetPlan], addBackup: Bool = true, group: String = "") {
        id = UUID()
        self.name = Vault.cleanName(name)
        self.addBackup = addBackup
        self.group = group
        sheets = plans.sorted { $0.key < $1.key }.compactMap { i, p in
            guard doc.sheets.indices.contains(i), !p.roles.isEmpty else { return nil }
            let s = doc.sheets[i]
            return Sheet(headerRow: p.headerRow, columns: Self.headers(s, p.headerRow).enumerated().map { c, h in
                Column(header: h, role: p.roles[c] ?? .keep)
            })
        }
    }

    /// Encabezados de una fila. La columna de respaldo no cuenta: cambia en cada bóveda.
    private static func headers(_ s: SheetGrid, _ row: Int) -> [String] {
        (0..<min(s.colCount, 200)).map { c in
            let t = row < 0 ? "" : s.text(row, c)
            return Vault.isBackupHeader(t) ? "" : Vault.normalize(t)
        }
    }

    /// Fila de la hoja donde están los encabezados del perfil, y cuánto se parecen (de 0 a 1).
    private static func fit(_ p: Sheet, _ s: SheetGrid) -> (row: Int, score: Double)? {
        guard p.headerRow >= 0 else { return nil }
        var best: (row: Int, score: Double)?
        let rows = [p.headerRow] + (0..<min(s.rowCount, 60)).filter { $0 != p.headerRow }
        for r in rows where r < s.rowCount {
            let here = headers(s, r).filter { !$0.isEmpty }
            let set = Set(here)
            // Sin las columnas que hay que cambiar, no es el mismo tipo de archivo.
            guard !p.needed.isEmpty, p.needed.allSatisfy({ set.contains($0.header) }) else { continue }
            let score = Double(p.titles.filter { set.contains($0) }.count) / Double(max(p.titles.count, here.count, 1))
            if score > (best?.score ?? 0) { best = (r, score) }
        }
        return best
    }

    private static func plan(_ p: Sheet, _ s: SheetGrid, row: Int) -> SheetPlan {
        let titles = headers(s, row)
        // Una columna que el perfil no conoce se trata como si no hubiera perfil.
        var roles = Anonymizer.suggestRoles(headers: (0..<titles.count).map { s.text(row, $0) })
        var used: [String: Int] = [:]
        for (c, h) in titles.enumerated() where !h.isEmpty {
            // Encabezados repetidos: cada uno con el suyo, por orden.
            let same = p.columns.filter { $0.header == h }
            guard !same.isEmpty else { continue }
            let k = used[h, default: 0]
            used[h] = k + 1
            let role = same[min(k, same.count - 1)].role
            roles[c] = role == .keep ? nil : role
        }
        return SheetPlan(headerRow: row, roles: roles)
    }

    /// Cuánto encaja con un archivo: 0 si no es de este tipo.
    public func score(for doc: TabularDocument) -> Double {
        doc.sheets.flatMap { s in sheets.compactMap { Self.fit($0, s)?.score } }.max() ?? 0
    }

    /// Planes para un archivo. Las hojas que no encajan se quedan con la propuesta de la app.
    public func plans(for doc: TabularDocument) -> [Int: SheetPlan] {
        var out: [Int: SheetPlan] = [:]
        for (i, s) in doc.sheets.enumerated() {
            let fits = sheets.compactMap { p in Self.fit(p, s).map { (p, $0) } }
            if let best = fits.max(by: { $0.1.score < $1.1.score }) {
                out[i] = Self.plan(best.0, s, row: best.1.row)
            } else if let p = sheets.first(where: { $0.headerRow < 0 && $0.columns.count == s.colCount }), score(for: doc) == 0 {
                // Listas sin encabezados: por posición.
                out[i] = SheetPlan(headerRow: SheetPlan.noHeader, roles: Dictionary(uniqueKeysWithValues: p.columns.enumerated().filter { $1.role != .keep }.map { ($0, $1.role) }))
            } else {
                out[i] = Anonymizer.suggestPlan(for: s)
            }
        }
        return out
    }

    /// El perfil que mejor encaja (a igualdad, el más reciente), si alguno encaja lo bastante.
    public static func best(for doc: TabularDocument, in profiles: [ColumnProfile]) -> ColumnProfile? {
        profiles.reversed().map { ($0, $0.score(for: doc)) }.filter { $0.1 >= automaticFit }.max { $0.1 < $1.1 }?.0
    }
}
