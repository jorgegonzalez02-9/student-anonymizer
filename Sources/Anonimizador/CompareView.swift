import AnonCore
import AppKit
import SwiftUI

/// Lo que se enseña antes de guardar: cada archivo, como era y como queda.
@MainActor
final class CompareModel: ObservableObject {
    struct Item: Identifiable {
        enum State { case changed, same, warning, dropped }
        /// Ruta del original dentro de la carpeta (o su nombre).
        let id: String
        let name: String
        let original: URL
        let copy: URL?
        let state: State
        let note: String?
    }

    typealias Boxes = [String: [Int: [CoverBox]]]

    let items: [Item]
    let alerts: [String]
    let students: [Student]
    /// Se pueden añadir recuadros a mano.
    let canCover: Bool
    @Published var selection: String?
    @Published var boxes: Boxes = [:]
    @Published private(set) var loaded: [String: Comparison] = [:]
    @Published private(set) var failed: [String: String] = [:]
    private var pages: [String: (PageSource?, PageSource?)] = [:]
    private let stage: Stage?

    init(items: [Item], alerts: [String] = [], students: [Student], canCover: Bool, boxes: Boxes = [:], stage: Stage? = nil) {
        self.items = items
        self.alerts = alerts
        self.students = students
        self.canCover = canCover
        self.boxes = boxes
        self.stage = stage
        selection = (items.first { $0.state == .changed } ?? items.first)?.id
    }

    var current: Item? { items.first { $0.id == selection } }

    func load(_ item: Item) async {
        guard loaded[item.id] == nil, failed[item.id] == nil, let copy = item.copy else { return }
        let original = item.original
        do {
            let c = try await Task.detached(priority: .userInitiated) { try Comparison.load(original: original, copy: copy) }.value
            loaded[item.id] = c
        } catch {
            failed[item.id] = error.localizedDescription
        }
    }

    /// Páginas del original y de la copia. Se abren una sola vez.
    func sources(_ item: Item) -> (PageSource?, PageSource?) {
        if let p = pages[item.id] { return p }
        let p = (PageSource(item.original), item.copy.flatMap { PageSource($0) })
        pages[item.id] = p
        return p
    }

    var boxCount: Int { boxes.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }

    static func single(_ url: URL, copy: URL, name: String, leftovers: [String], students: [Student], stage: Stage) -> CompareModel {
        CompareModel(items: [Item(id: url.lastPathComponent, name: name, original: url, copy: copy, state: .changed, note: nil)],
                     alerts: leftovers.isEmpty ? [] : [tr("La verificación final ha encontrado nombres en: %@", leftovers.joined(separator: ", "))],
                     students: students, canCover: false, stage: stage)
    }

    static func folder(_ report: FolderReport, source: URL, copy: URL, students: [Student], canCover: Bool, boxes: Boxes, stage: Stage) -> CompareModel {
        let folder = source.isFolder
        let items = report.entries.filter { !$0.isDirectory }.map { e -> Item in
            let o = folder ? source.appendingPathComponent(e.originalPath) : source
            let c = folder ? copy.appendingPathComponent(e.newPath) : copy
            var state = Item.State.same
            var note: String?
            switch e.content {
            case .reviewed(let n): state = n > 0 || e.renamed ? .changed : .same
            case .covered: state = .changed
            case .flagged(_, let copied):
                state = copied ? .warning : .dropped
                note = copied ? tr("Se copia tal cual, con los nombres a la vista.") : tr("No se copia: se ven nombres.")
            case .notReviewed(let why):
                state = .warning
                note = tr("Se copia sin revisar: %@.", why)
            case .failed(let why):
                state = .dropped
                note = tr("No se copia: %@.", why)
            case .scannedClean, .folder, .willReview: break
            }
            if state == .same, e.renamed { state = .changed }
            return Item(id: e.originalPath, name: e.newPath, original: o, copy: state == .dropped ? nil : c, state: state, note: note)
        }
        return CompareModel(items: items, students: students, canCover: canCover, boxes: boxes, stage: stage)
    }
}

/// Espera a que la persona dé el visto bueno.
@MainActor
final class CompareGate: ObservableObject {
    enum Answer {
        case cancel
        case save(CompareModel.Boxes)
        /// Hay que volver a preparar la copia (se ha añadido una palabra a las listas).
        case redo(CompareModel.Boxes)
    }

    @Published var model: CompareModel?
    private var cont: CheckedContinuation<Answer, Never>?

    func ask(_ m: CompareModel) async -> Answer {
        answer(.cancel)
        return await withCheckedContinuation { c in
            cont = c
            model = m
        }
    }

    func answer(_ a: Answer) {
        model = nil
        cont?.resume(returning: a)
        cont = nil
    }
}

extension View {
    func compareSheet(_ gate: CompareGate) -> some View { modifier(CompareSheetModifier(gate: gate)) }
}

private struct CompareSheetModifier: ViewModifier {
    @ObservedObject var gate: CompareGate
    @EnvironmentObject var model: AppModel

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { gate.model != nil }, set: { if !$0, gate.model != nil { gate.answer(.cancel) } })) {
            if let m = gate.model { CompareSheet(m: m) { gate.answer($0) }.environmentObject(model) }
        }
    }
}

struct CompareSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var m: CompareModel
    let answer: (CompareGate.Answer) -> Void
    @AppStorage("compareOnlyChanges") private var onlyChanges = false
    @State private var missing = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Así quedará la copia")).font(.title2.weight(.semibold))
                    Text(tr("Todavía no se ha guardado nada. A la izquierda, tu original; a la derecha, la copia.")).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(tr("Ver solo lo que cambia"), isOn: $onlyChanges)
            }
            if !m.alerts.isEmpty { WarningList(title: tr("No la compartas todavía:"), symbol: "xmark.octagon.fill", color: .red, items: m.alerts) }
            HStack(spacing: 12) {
                if m.items.count > 1 { list.frame(width: 230) }
                Group {
                    if let i = m.current { CompareDetail(m: m, item: i, onlyChanges: onlyChanges).id(i.id) } else { Spacer() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error { ErrorBanner(message: error) }
            HStack {
                Button(tr("Cancelar")) { answer(.cancel) }.keyboardShortcut(.cancelAction)
                Spacer()
                Text(tr("¿Falta algo?")).foregroundStyle(.secondary)
                TextField(tr("Palabra que se ha quedado a la vista"), text: $missing).textFieldStyle(.roundedBorder).frame(width: 260).onSubmit(hideMissing)
                Button(tr("Tapar siempre"), action: hideMissing).disabled(missing.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help(tr("La añade a tus palabras y vuelve a preparar la copia"))
                Spacer()
                Button(tr("Guardar…")) { answer(.save(m.boxes)) }.keyboardShortcut("s", modifiers: .command).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 940, idealWidth: 1200, minHeight: 600, idealHeight: 780)
    }

    private func hideMissing() {
        let t = missing.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        do {
            try model.edit { try $0.addTerm(.hide, t) }
            answer(.redo(m.boxes))
        } catch { self.error = error.localizedDescription }
    }

    private var list: some View {
        List(m.items, selection: $m.selection) { i in
            HStack(spacing: 8) {
                Image(systemName: symbol(i.state)).foregroundStyle(color(i.state)).frame(width: 16).accessibilityLabel(word(i.state))
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.name).lineLimit(1).truncationMode(.middle)
                    if i.name != i.id { Text(i.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                }
            }
            .tag(i.id).help(i.note ?? i.id)
        }
        .listStyle(.bordered)
    }

    private func symbol(_ s: CompareModel.Item.State) -> String {
        switch s {
        case .changed: return "pencil.circle.fill"
        case .same: return "equal.circle"
        case .warning: return "exclamationmark.triangle.fill"
        case .dropped: return "xmark.circle.fill"
        }
    }

    private func color(_ s: CompareModel.Item.State) -> Color {
        switch s {
        case .changed: return .accentColor
        case .same: return .secondary
        case .warning: return .orange
        case .dropped: return .red
        }
    }

    private func word(_ s: CompareModel.Item.State) -> String {
        switch s {
        case .changed: return tr("con cambios")
        case .same: return tr("sin cambios")
        case .warning: return tr("hay que mirarlo")
        case .dropped: return tr("no se copia")
        }
    }
}

struct CompareDetail: View {
    @ObservedObject var m: CompareModel
    let item: CompareModel.Item
    let onlyChanges: Bool
    @State private var sheet = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let n = item.note {
                HStack {
                    Label(n, systemImage: "exclamationmark.triangle.fill").foregroundStyle(item.state == .dropped ? .red : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(tr("Abrir el original")) { NSWorkspace.shared.open(item.original) }
                }
            }
            content
        }
        .task(id: item.id) { if item.copy != nil { await m.load(item) } }
    }

    @ViewBuilder
    private var content: some View {
        if item.copy == nil {
            Spacer()
        } else if let e = m.failed[item.id] {
            Text(e).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let c = m.loaded[item.id] {
            switch c {
            case .sheets(let pairs, let other):
                if pairs.count > 1 || !other.isEmpty {
                    Picker(tr("Hoja"), selection: $sheet) {
                        ForEach(pairs.indices, id: \.self) { i in
                            Text(pairs[i].after.name + (pairs[i].changedRows.isEmpty ? "" : " ●")).tag(i)
                        }
                        if !other.isEmpty { Text(tr("Comentarios, gráficos y encabezados") + (other.contains(where: \.changed) ? " ●" : "")).tag(pairs.count) }
                    }
                    .frame(maxWidth: 380)
                }
                if sheet < pairs.count {
                    // En un CSV, el nombre de la hoja es el del archivo.
                    if pairs[sheet].before.name == pairs[sheet].after.name || ["csv", "tsv"].contains(item.original.pathExtension.lowercased()) {
                        PairHeader()
                    } else {
                        PairHeader(left: tr("Original") + " · " + pairs[sheet].before.name, right: tr("Copia") + " · " + pairs[sheet].after.name)
                    }
                    GridPair(pair: pairs[sheet], onlyChanges: onlyChanges)
                        .overlay { if onlyChanges, pairs[sheet].changedRows.isEmpty { Text(tr("No hay cambios en esta hoja.")).foregroundStyle(.secondary) } }
                } else {
                    LinesPair(lines: other, onlyChanges: onlyChanges)
                }
            case .lines(let l): LinesPair(lines: l, onlyChanges: onlyChanges)
            case .pages: PagesPair(m: m, item: item)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct PairHeader: View {
    var left = tr("Original")
    var right = tr("Copia")

    var body: some View {
        HStack {
            Text(left).frame(maxWidth: .infinity, alignment: .leading)
            Text(right).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

// MARK: - Texto

struct LinesPair: View {
    let lines: [LinePair]
    let onlyChanges: Bool

    private var visible: [LinePair] { onlyChanges ? lines.filter(\.changed) : lines }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PairHeader()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let v = visible
                    ForEach(Array(v.enumerated()), id: \.element.id) { i, l in
                        if !l.place.isEmpty, i == 0 || v[i - 1].place != l.place {
                            Text(l.place).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, i == 0 ? 6 : 14).padding(.horizontal, 10)
                        }
                        row(l)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
            .overlay { if visible.isEmpty { Text(tr("No hay cambios.")).foregroundStyle(.secondary) } }
        }
    }

    private func row(_ l: LinePair) -> some View {
        let t = l.changed ? TextDiff.marked(l.before, l.after) : (AttributedString(l.before), AttributedString(l.after))
        return HStack(alignment: .top, spacing: 16) {
            Text(t.0).frame(maxWidth: .infinity, alignment: .topLeading)
            Text(t.1).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .textSelection(.enabled)
        .padding(.vertical, 4).padding(.horizontal, 10)
        .background(l.changed ? Color.accentColor.opacity(0.05) : .clear)
    }
}

enum TextDiff {
    private static let pieces = try! NSRegularExpression(pattern: "\\s+|\\S+")

    /// Resalta lo que desaparece en uno y lo que aparece en el otro.
    static func marked(_ a: String, _ b: String) -> (AttributedString, AttributedString) {
        func split(_ s: String) -> [String] {
            let ns = s as NSString
            return pieces.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        }
        let x = split(a), y = split(b)
        guard x.count + y.count < 4000 else { return (AttributedString(a), AttributedString(b)) }
        var gone = Set<Int>(), new = Set<Int>()
        for c in y.difference(from: x) {
            switch c {
            case .remove(let i, _, _): gone.insert(i)
            case .insert(let i, _, _): new.insert(i)
            }
        }
        func paint(_ list: [String], _ marked: Set<Int>, _ color: Color) -> AttributedString {
            var out = AttributedString()
            for (i, p) in list.enumerated() {
                var s = AttributedString(p)
                if marked.contains(i) {
                    s.backgroundColor = color
                    s.font = .body.bold()
                }
                out += s
            }
            return out
        }
        return (paint(x, gone, .red.opacity(0.18)), paint(y, new, .green.opacity(0.22)))
    }
}

// MARK: - Hojas de cálculo

/// Dos tablas que se desplazan a la vez.
struct GridPair: NSViewRepresentable {
    let pair: SheetPair
    let onlyChanges: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        let c = context.coordinator
        for side in 0..<2 {
            let t = NSTableView()
            t.rowHeight = 21
            t.style = .plain
            t.gridStyleMask = [.solidHorizontalGridLineMask, .solidVerticalGridLineMask]
            t.gridColor = .separatorColor
            t.selectionHighlightStyle = .none
            t.allowsColumnReordering = false
            t.columnAutoresizingStyle = .noColumnAutoresizing
            t.dataSource = c
            t.delegate = c
            t.setAccessibilityLabel(side == 0 ? tr("Original") : tr("Copia"))
            let s = NSScrollView()
            s.documentView = t
            s.hasVerticalScroller = true
            s.hasHorizontalScroller = true
            s.borderType = .lineBorder
            s.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(s)
            NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: box.topAnchor), s.bottomAnchor.constraint(equalTo: box.bottomAnchor)])
            c.tables.append(t)
            c.scrolls.append(s)
            s.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.scrolled(_:)), name: NSView.boundsDidChangeNotification, object: s.contentView)
            NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.resized(_:)), name: NSTableView.columnDidResizeNotification, object: t)
        }
        let (a, b) = (c.scrolls[0], c.scrolls[1])
        NSLayoutConstraint.activate([
            a.leadingAnchor.constraint(equalTo: box.leadingAnchor), b.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            b.leadingAnchor.constraint(equalTo: a.trailingAnchor, constant: 8), a.widthAnchor.constraint(equalTo: b.widthAnchor),
        ])
        return box
    }

    func updateNSView(_ v: NSView, context: Context) { context.coordinator.show(pair, onlyChanges) }

    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) { NotificationCenter.default.removeObserver(coordinator) }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var tables: [NSTableView] = []
        var scrolls: [NSScrollView] = []
        private var pair: SheetPair?
        private var rows: [Int] = []
        private var changed = Set<Int>()
        private var shown = ""
        private var syncing = false

        func show(_ p: SheetPair, _ only: Bool) {
            let key = "\(p.before.name)|\(p.after.name)|\(p.rowCount)|\(p.colCount)|\(only)"
            guard key != shown else { return }
            shown = key
            pair = p
            changed = Set(p.changedRows)
            rows = only ? p.changedRows : Array(0..<p.rowCount)
            let cols = min(p.colCount, 200)
            for t in tables {
                t.tableColumns.forEach { t.removeTableColumn($0) }
                for c in -1..<cols {
                    let col = NSTableColumn(identifier: .init(String(c)))
                    col.title = c < 0 ? "" : columnLetters(c)
                    col.width = c < 0 ? 38 : width(p, c)
                    col.minWidth = 30
                    col.maxWidth = 600
                    t.addTableColumn(col)
                }
                t.reloadData()
            }
        }

        /// Ancho según lo que hay en las primeras filas.
        private func width(_ p: SheetPair, _ c: Int) -> CGFloat {
            var n = 3
            for r in 0..<min(p.rowCount, 80) { n = max(n, p.before.text(r, c).count, p.after.text(r, c).count) }
            return CGFloat(min(230, max(48, n * 7 + 14)))
        }

        func numberOfRows(in t: NSTableView) -> Int { rows.count }

        func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
            guard let p = pair, let c = col.flatMap({ Int($0.identifier.rawValue) }), rows.indices.contains(row) else { return nil }
            let id = NSUserInterfaceItemIdentifier("celda")
            let cell = (t.makeView(withIdentifier: id, owner: nil) as? GridCell) ?? GridCell(id)
            let r = rows[row]
            if c < 0 {
                cell.show(String(r + 1), color: .secondaryLabelColor, background: changed.contains(r) ? NSColor.controlAccentColor.withAlphaComponent(0.12) : nil)
                return cell
            }
            let first = t === tables.first
            let a = p.before.text(r, c), b = p.after.text(r, c)
            cell.show(first ? a : b, color: .labelColor, background: a == b ? nil : (first ? NSColor.systemRed : NSColor.systemGreen).withAlphaComponent(0.18))
            return cell
        }

        @objc func scrolled(_ n: Notification) {
            guard !syncing, let from = n.object as? NSClipView, let other = scrolls.first(where: { $0.contentView !== from }) else { return }
            syncing = true
            other.contentView.scroll(to: from.bounds.origin)
            other.reflectScrolledClipView(other.contentView)
            syncing = false
        }

        @objc func resized(_ n: Notification) {
            guard !syncing, let t = n.object as? NSTableView, let col = n.userInfo?["NSTableColumn"] as? NSTableColumn,
                  let other = tables.first(where: { $0 !== t }) else { return }
            syncing = true
            other.tableColumn(withIdentifier: col.identifier)?.width = col.width
            syncing = false
        }
    }

    final class GridCell: NSTableCellView {
        private let label = NSTextField(labelWithString: "")

        init(_ id: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            identifier = id
            wantsLayer = true
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 12)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            textField = label
            NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
                                         label.centerYAnchor.constraint(equalTo: centerYAnchor)])
        }

        required init?(coder: NSCoder) { nil }

        func show(_ s: String, color: NSColor, background: NSColor?) {
            label.stringValue = s
            label.textColor = color
            toolTip = s.isEmpty ? nil : s
            layer?.backgroundColor = background?.cgColor
        }
    }
}

// MARK: - PDF e imágenes

/// Páginas lado a lado. Arrastrando sobre cualquiera de las dos se tapa lo que la app no ha visto.
struct PagesPair: View {
    @ObservedObject var m: CompareModel
    let item: CompareModel.Item
    @State private var page = 0
    @State private var zoom = 1.0
    @State private var left: CGImage?
    @State private var right: CGImage?
    @State private var count = 1
    @State private var drawing: CGRect?
    @State private var selected: UUID?

    private var boxes: [CoverBox] { m.boxes[item.id]?[page] ?? [] }
    private var selectedBox: CoverBox? { boxes.first { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                if count > 1 {
                    HStack(spacing: 4) {
                        Button { page -= 1 } label: { Image(systemName: "chevron.left") }.disabled(page == 0).accessibilityLabel(tr("Página anterior"))
                        Text(tr("Página %d de %d", page + 1, count)).monospacedDigit()
                        Button { page += 1 } label: { Image(systemName: "chevron.right") }.disabled(page >= count - 1).accessibilityLabel(tr("Página siguiente"))
                    }
                }
                Picker(tr("Tamaño"), selection: $zoom) {
                    ForEach([1.0, 1.5, 2.0, 3.0], id: \.self) { Text("\(Int($0 * 100)) %").tag($0) }
                }
                .fixedSize()
                Spacer()
                if m.canCover { tools }
            }
            .controlSize(.small)
            PairHeader()
            GeometryReader { g in
                let w = max(100, (g.size.width - 12) / 2 * zoom)
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 12) {
                        canvas(left, w, solid: false)
                        canvas(right, w, solid: true)
                    }
                    .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        }
        .task(id: "\(item.id)#\(page)") { await load() }
        .onChange(of: page) { _ in selected = nil }
        .onDeleteCommand { if let b = selectedBox { remove(b) } }
    }

    @ViewBuilder
    private var tools: some View {
        if let b = selectedBox {
            Menu {
                Button(tr("Nada (en negro)")) { setLabel(b, "") }
                Button(Redactor.mask) { setLabel(b, Redactor.mask) }
                Divider()
                ForEach(m.students.prefix(400)) { s in Button("\(s.code) — \(s.name)") { setLabel(b, s.code) } }
            } label: {
                Text(b.label.isEmpty ? tr("Poner encima: nada") : tr("Poner encima: %@", b.label))
            }
            .fixedSize()
            Menu(tr("Repetir")) {
                Button(tr("En todas las páginas de este archivo")) { repeatInPages(b) }.disabled(count < 2)
                Button(tr("En esta página de los demás PDF e imágenes")) { repeatInFiles(b) }.disabled(others.isEmpty)
            }
            .fixedSize()
            Button(tr("Quitar")) { remove(b) }
        } else {
            Text(boxes.isEmpty ? tr("¿Se ve algún nombre, quizá escrito a mano? Arrastra por encima para taparlo.")
                 : tr("Recuadros añadidos a mano: %d. Haz clic en uno para cambiarlo.", m.boxCount))
                .foregroundStyle(.secondary)
        }
    }

    private func canvas(_ img: CGImage?, _ w: CGFloat, solid: Bool) -> some View {
        let h = img.map { w * CGFloat($0.height) / CGFloat(max(1, $0.width)) } ?? w
        return ZStack(alignment: .topLeading) {
            if let img {
                Image(decorative: img, scale: 1).resizable().interpolation(.high).frame(width: w, height: h)
            } else {
                ProgressView().frame(width: w, height: 200)
            }
            ForEach(boxes) { b in
                let r = view(b.rect, w, h)
                ZStack {
                    Rectangle().fill(solid ? (b.label.isEmpty ? Color.black : Color.white) : Color.red.opacity(0.25))
                    Rectangle().strokeBorder(b.id == selected ? Color.accentColor : solid ? Color.gray : Color.red, lineWidth: b.id == selected ? 3 : 1)
                    if solid, !b.label.isEmpty { Text(b.label).font(.system(size: 60, weight: .bold)).minimumScaleFactor(0.05).foregroundStyle(.black).padding(2) }
                }
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                .onTapGesture { selected = b.id }
                .accessibilityLabel(tr("Recuadro"))
            }
            if let d = drawing {
                let r = view(d, w, h)
                Rectangle().strokeBorder(Color.red, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])).background(Color.red.opacity(0.15))
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .background(Color.white)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4).onChanged { g in
            if m.canCover, img != nil { drawing = page(g.startLocation, g.location, w, h) }
        }.onEnded { g in
            drawing = nil
            guard m.canCover, img != nil else { return }
            let r = page(g.startLocation, g.location, w, h)
            // Un toque sin querer no es un recuadro.
            guard r.width * w > 5, r.height * h > 5 else { return }
            let b = CoverBox(rect: r)
            m.boxes[item.id, default: [:]][page, default: []].append(b)
            selected = b.id
        })
    }

    /// De la página (0…1, origen abajo) a la pantalla.
    private func view(_ r: CGRect, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
    }

    private func page(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        func clamp(_ v: CGFloat) -> CGFloat { min(1, max(0, v)) }
        let x0 = clamp(min(a.x, b.x) / w), x1 = clamp(max(a.x, b.x) / w), y0 = clamp(min(a.y, b.y) / h), y1 = clamp(max(a.y, b.y) / h)
        return CGRect(x: x0, y: 1 - y1, width: x1 - x0, height: y1 - y0)
    }

    private func load() async {
        let (a, b) = m.sources(item)
        count = max(1, a?.count ?? 1)
        left = nil
        right = nil
        let i = page
        let imgs = await Task.detached(priority: .userInitiated) { (a?.image(i, maxSide: 1800), b?.image(i, maxSide: 1800)) }.value
        guard i == page else { return }
        left = imgs.0
        right = imgs.1
    }

    private func setLabel(_ b: CoverBox, _ label: String) {
        guard let k = m.boxes[item.id]?[page]?.firstIndex(where: { $0.id == b.id }) else { return }
        m.boxes[item.id]![page]![k].label = label
    }

    private func remove(_ b: CoverBox) {
        m.boxes[item.id]?[page]?.removeAll { $0.id == b.id }
        selected = nil
    }

    private var others: [CompareModel.Item] { m.items.filter { $0.id != item.id && $0.copy != nil && FileKind($0.original) == .scannable } }

    /// Añade una copia del recuadro, si no estaba ya.
    private func put(_ b: CoverBox, _ id: String, _ p: Int, label: String) {
        guard m.boxes[id]?[p]?.contains(where: { $0.rect == b.rect }) != true else { return }
        m.boxes[id, default: [:]][p, default: []].append(CoverBox(rect: b.rect, label: label))
    }

    private func repeatInPages(_ b: CoverBox) {
        for p in 0..<count where p != page { put(b, item.id, p, label: b.label) }
        HUD.show(tr("Recuadro puesto en todas las páginas"), symbol: "checkmark.circle")
    }

    /// Para exámenes escaneados: el nombre va siempre en el mismo sitio, pero cada uno es de un alumno.
    private func repeatInFiles(_ b: CoverBox) {
        for i in others { put(b, i.id, page, label: vaultCode(b.label) ? "" : b.label) }
        HUD.show(tr("Recuadro puesto en los demás archivos"), symbol: "checkmark.circle")
    }

    private func vaultCode(_ label: String) -> Bool { m.students.contains { $0.code == label } }
}
