import CoreGraphics
import Foundation
import ImageIO
import PDFKit

/// Un trozo de texto antes y después.
public struct LinePair: Identifiable, Sendable {
    public let id: Int
    public let place: String
    public let before: String
    public let after: String
    public var changed: Bool { before != after }
}

/// Una hoja antes y después.
public struct SheetPair: Sendable {
    public let before: SheetGrid
    public let after: SheetGrid
    /// Filas con alguna celda distinta.
    public let changedRows: [Int]
    public var rowCount: Int { max(before.rowCount, after.rowCount) }
    public var colCount: Int { max(before.colCount, after.colCount) }

    init(before: SheetGrid, after: SheetGrid) {
        self.before = before
        self.after = after
        let keys = Set(before.cells.keys).union(after.cells.keys)
        changedRows = Set(keys.filter { before.text($0.row, $0.col) != after.text($0.row, $0.col) }.map(\.row)).sorted()
    }
}

/// Lo que se enseña lado a lado.
public enum Comparison: Sendable {
    /// Hojas y, aparte, lo que no son celdas (comentarios, gráficos, cuadros de texto…).
    case sheets([SheetPair], other: [LinePair])
    case lines([LinePair])
    /// Páginas de un PDF o imágenes.
    case pages

    public static func load(original: URL, copy: URL) throws -> Comparison {
        switch FileKind(original) {
        case .spreadsheet:
            let a = try DocumentLoader.load(original).sheets, b = try DocumentLoader.load(copy).sheets
            let pairs = zip(a, b).map { SheetPair(before: $0, after: $1) }
            let isPackage = !["csv", "tsv"].contains(original.pathExtension.lowercased())
            return .sheets(pairs, other: isPackage ? pair(try parts(original, spreadsheet: true), try parts(copy, spreadsheet: true)) : [])
        case .officeText:
            return .lines(pair(try parts(original, spreadsheet: false), try parts(copy, spreadsheet: false)))
        case .plainText:
            let a = try TextFile.decode(Data(contentsOf: original)), b = try TextFile.decode(Data(contentsOf: copy))
            return .lines(pair([("", lines(a))], [("", lines(b))]))
        case .scannable: return .pages
        case .other: throw AnonError.unsupportedFile(tr("La app no puede leer este formato."))
        }
    }

    private static func lines(_ s: String) -> [String] { s.components(separatedBy: .newlines) }

    /// Textos de cada parte de un documento de Office.
    private static func parts(_ url: URL, spreadsheet: Bool) throws -> [(place: String, lines: [String])] {
        let tmp = try OOXMLText.unpack(url)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var out: [(String, [String])] = []
        for rel in OOXML.files(in: tmp) where rel.hasSuffix(".xml") && !OOXML.isTechnical(rel) {
            let wanted = spreadsheet
                ? ["xl/comments", "xl/threadedComments/", "xl/drawings/", "xl/charts/"].contains { rel.hasPrefix($0) } && !rel.contains("/_rels/")
                : OOXMLText.isContent(rel) && !rel.hasPrefix("customXml/")
            guard wanted || (spreadsheet && rel.hasPrefix("xl/worksheets/")), let doc = try? XML.load(tmp.appendingPathComponent(rel)), let root = doc.rootElement() else { continue }
            if wanted {
                let place = !spreadsheet ? OOXMLText.placeName(rel) : rel.lowercased().contains("comment") ? tr("comentarios")
                    : rel.contains("/charts/") ? tr("gráfico") : tr("cuadros de texto")
                out.append((place, OOXML.paragraphs(root)))
            } else {
                // De las hojas, solo los encabezados y pies de impresión.
                let h = XML.descendants(root, "headerFooter").flatMap { XML.children($0) }.map { $0.stringValue ?? "" }
                if !h.isEmpty { out.append((tr("encabezado"), h)) }
            }
        }
        return out
    }

    private static func pair(_ a: [(place: String, lines: [String])], _ b: [(place: String, lines: [String])]) -> [LinePair] {
        var out: [LinePair] = []
        for (x, y) in zip(a, b) {
            for (l, r) in align(x.lines, y.lines) where !(l.trimmingCharacters(in: .whitespaces).isEmpty && r.trimmingCharacters(in: .whitespaces).isEmpty) {
                out.append(LinePair(id: out.count, place: x.place, before: l, after: r))
            }
        }
        return out
    }

    /// Empareja renglones. Si un nombre partido en dos se ha juntado, hay menos en la copia.
    static func align(_ a: [String], _ b: [String]) -> [(String, String)] {
        if a.count == b.count { return Array(zip(a, b)) }
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in b.difference(from: a) {
            switch c {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): inserted.insert(i)
            }
        }
        var out: [(String, String)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, !removed.contains(i), !inserted.contains(j) {
                out.append((a[i], b[j]))
                i += 1
                j += 1
                continue
            }
            let l = i < a.count && removed.contains(i), r = j < b.count && inserted.contains(j)
            out.append((l ? a[i] : "", r ? b[j] : ""))
            if l { i += 1 }
            if r { j += 1 }
            if !l && !r { break }
        }
        return out
    }
}

/// Páginas de un PDF o imágenes de un archivo, para enseñarlas.
public final class PageSource: @unchecked Sendable {
    public let count: Int
    private let pdf: PDFDocument?
    private let image: CGImageSource?
    private let list: [Int]
    private let lock = NSLock()

    public init?(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension.lowercased() == "pdf" {
            guard let d = try? PDFFile.open(data) else { return nil }
            (pdf, image, list, count) = (d, nil, [], d.pageCount)
        } else {
            guard let s = ImageFile.open(data) else { return nil }
            let l = ImageFile.indices(s)
            (pdf, image, list, count) = (nil, s, l, l.count)
        }
    }

    public func image(_ i: Int, maxSide: CGFloat) -> CGImage? {
        lock.withLock {
            if let p = pdf?.page(at: i) {
                let s = PDFFile.size(p)
                return PDFFile.image(p, scale: maxSide / max(s.width, s.height), maxSide: maxSide)
            }
            guard let image, list.indices.contains(i) else { return nil }
            return ImageFile.frame(image, list[i], maxSide: Int(maxSide))
        }
    }
}

/// Carpeta temporal privada con la copia ya hecha, hasta que se acepta. Se borra sola.
public final class Stage: @unchecked Sendable {
    public let dir: URL

    public init() throws { dir = try Shell.tempDir() }

    deinit { try? FileManager.default.removeItem(at: dir) }

    /// Lleva la copia a su sitio definitivo. Si ya había un archivo, lo sustituye.
    public static func deliver(_ staged: URL, to out: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: out.path) {
            _ = try fm.replaceItemAt(out, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: out)
        }
    }

    /// Borra las carpetas temporales que quedaran de otra vez (por ejemplo, si el Mac se apagó a medias).
    public static func cleanStale(olderThan seconds: TimeInterval = 3600) {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where u.lastPathComponent.range(of: "^anon-(out-|restore-)?[0-9A-F]{8}-[0-9A-F-]{27}", options: .regularExpression) != nil {
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            if Date().timeIntervalSince(d) > seconds { try? fm.removeItem(at: u) }
        }
    }

    /// Comprueba que la copia de una carpeta no pisa nada.
    public static func check(source: URL, destination: URL) throws { try FolderWalker.validate(source: source, destination: destination) }
}
