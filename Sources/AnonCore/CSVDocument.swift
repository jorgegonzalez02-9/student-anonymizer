import Foundation

public final class CSVDocument: TabularDocument, @unchecked Sendable {
    public let fileExtension: String
    public private(set) var sheets: [SheetGrid]
    private var rows: [[String]]
    private let delimiter: Character

    public init(url: URL) throws {
        fileExtension = url.pathExtension.lowercased()
        let data = try Data(contentsOf: url)
        let text = try TextFile.decode(data)
        delimiter = fileExtension == "tsv" ? "\t" : Self.detectDelimiter(text)
        rows = Self.parse(text, delimiter: delimiter)
        var grid = SheetGrid(name: url.deletingPathExtension().lastPathComponent)
        for (r, row) in rows.enumerated() {
            for (c, value) in row.enumerated() where !value.isEmpty {
                grid.set(CellKey(row: r, col: c), CellInfo(text: value, isText: true, hasFormula: false))
            }
        }
        sheets = [grid]
    }

    /// El separador que sale las mismas veces en más líneas. Así no despistan ni un título en la primera
    /// línea ni las comas de los decimales.
    static func detectDelimiter(_ text: String) -> Character {
        // En caso de empate se prefiere «;», el habitual en Excel en español.
        let options: [Character] = [";", "\t", ","]
        var perLine: [[Int]] = [[0, 0, 0]]
        var inQuotes = false
        for ch in text {
            if ch == "\"" { inQuotes.toggle() }
            if inQuotes { continue }
            if ch.isNewline {
                if perLine.count >= 30 { break }
                perLine.append([0, 0, 0])
            } else if let k = options.firstIndex(of: ch) {
                perLine[perLine.count - 1][k] += 1
            }
        }
        var best: (lines: Int, columns: Int, delimiter: Character) = (0, 0, ",")
        for (k, d) in options.enumerated() {
            var times: [Int: Int] = [:]
            for l in perLine where l[k] > 0 { times[l[k], default: 0] += 1 }
            guard let usual = times.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else { continue }
            if (usual.value, usual.key) > (best.lines, best.columns) { best = (usual.value, usual.key, d) }
        }
        return best.delimiter
    }

    static func parse(_ text: String, delimiter d: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                inQuotes = true
            } else if c == d {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    public func setCell(sheet: Int, row: Int, col: Int, value: String?) {
        while rows.count <= row { rows.append([]) }
        while rows[row].count <= col { rows[row].append("") }
        rows[row][col] = value ?? ""
        sheets[0].set(CellKey(row: row, col: col),
                      value.map { CellInfo(text: $0, isText: true, hasFormula: false) })
    }

    public func clearCachedValue(sheet: Int, row: Int, col: Int) {}

    public func setCachedText(sheet: Int, row: Int, col: Int, value: String) {}

    public func sanitize(redactor: Redactor, hidePII: Bool) throws -> Int { 0 }

    public var warnings: [String] { [] }
    public var date1904: Bool { false }

    public func write(to url: URL) throws {
        let d = String(delimiter)
        let lines = rows.map { row in
            row.map { field -> String in
                let needsQuotes = field.contains(d) || field.contains("\"") || field.contains("\n")
                    || field.contains("\r") || field.hasPrefix(" ") || field.hasSuffix(" ")
                return needsQuotes ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
            }.joined(separator: d)
        }
        // Con BOM para que Excel reconozca las tildes.
        let text = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}

/// Texto sin formato, en las codificaciones habituales.
enum TextFile {
    static func decode(_ data: Data) throws -> String {
        var text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else if !data.prefix(4096).contains(0) {
            text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        }
        guard var s = text else { throw AnonError.invalidFile(tr("No se pudo leer el texto del archivo.")) }
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        return s
    }
}
