import Foundation

public struct CellKey: Hashable, Comparable, Sendable {
    public let row: Int
    public let col: Int
    public init(row: Int, col: Int) { self.row = row; self.col = col }
    public static func < (a: CellKey, b: CellKey) -> Bool { (a.row, a.col) < (b.row, b.col) }
}

public struct CellInfo: Sendable {
    public var text: String
    public var isText: Bool
    public var hasFormula: Bool
}

/// Contenido de una hoja (índices de fila y columna empezando en 0).
public struct SheetGrid: Sendable {
    public let name: String
    public private(set) var cells: [CellKey: CellInfo] = [:]
    public private(set) var rowCount = 0
    public private(set) var colCount = 0

    public init(name: String) { self.name = name }

    public func text(_ row: Int, _ col: Int) -> String {
        cells[CellKey(row: row, col: col)]?.text ?? ""
    }

    public func cell(_ row: Int, _ col: Int) -> CellInfo? {
        cells[CellKey(row: row, col: col)]
    }

    mutating func set(_ key: CellKey, _ info: CellInfo?) {
        if let info, !info.text.isEmpty || info.hasFormula {
            cells[key] = info
            rowCount = max(rowCount, key.row + 1)
            colCount = max(colCount, key.col + 1)
        } else {
            cells[key] = nil
        }
    }
}

public protocol TabularDocument: AnyObject, Sendable {
    var fileExtension: String { get }
    var sheets: [SheetGrid] { get }
    /// Escribe texto en una celda (nil la vacía, conservando el formato).
    func setCell(sheet: Int, row: Int, col: Int, value: String?)
    /// Borra el valor calculado de una fórmula (Excel lo recalcula al abrir).
    func clearCachedValue(sheet: Int, row: Int, col: Int)
    /// Cambia el valor calculado de una fórmula sin tocar la fórmula.
    func setCachedText(sheet: Int, row: Int, col: Int, value: String)
    /// Limpia lo que no son celdas (comentarios, enlaces, nombres de hojas, propiedades…).
    @discardableResult
    func sanitize(redactor: Redactor, hidePII: Bool) throws -> Int
    var warnings: [String] { get }
    /// El libro cuenta las fechas desde 1904.
    var date1904: Bool { get }
    func write(to url: URL) throws
}

public enum DocumentLoader {
    public static let supportedExtensions = ["xlsx", "xlsm", "csv", "tsv"]

    public static func load(_ url: URL) throws -> TabularDocument {
        switch url.pathExtension.lowercased() {
        case "xlsx", "xlsm":
            return try XLSXDocument(url: url)
        case "csv", "tsv":
            return try CSVDocument(url: url)
        case "xls":
            throw AnonError.unsupportedFile(tr("Los archivos .xls antiguos no son compatibles. Ábrelo en Excel y guárdalo como .xlsx."))
        case "numbers":
            throw AnonError.unsupportedFile(tr("Exporta el archivo de Numbers a Excel (.xlsx) o CSV."))
        default:
            throw AnonError.unsupportedFile(tr("Formato no compatible. Usa .xlsx o .csv."))
        }
    }
}

/// 0 → A, 25 → Z, 26 → AA…
public func columnLetters(_ col: Int) -> String {
    var n = col + 1
    var s = ""
    while n > 0 {
        let r = (n - 1) % 26
        s = String(UnicodeScalar(65 + r)!) + s
        n = (n - 1) / 26
    }
    return s
}

public func cellName(_ row: Int, _ col: Int) -> String {
    "\(columnLetters(col))\(row + 1)"
}

/// «B12» → (fila 11, columna 1).
func parseCellRef(_ ref: String) -> CellKey? {
    var col = 0
    var digits = ""
    var seenDigit = false
    for ch in ref.uppercased() {
        if let a = ch.asciiValue, a >= 65, a <= 90, !seenDigit {
            col = col * 26 + Int(a - 64)
        } else if ch.isASCII, ch.isNumber {
            seenDigit = true
            digits.append(ch)
        } else if ch == "$" {
            continue
        } else {
            return nil
        }
    }
    guard col > 0, let row = Int(digits), row > 0 else { return nil }
    return CellKey(row: row - 1, col: col - 1)
}
