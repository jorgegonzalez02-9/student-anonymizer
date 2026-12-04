import Foundation

/// Copias de seguridad de la bóveda (siguen cifradas con su contraseña).
public enum AutoBackup {
    static let filePrefix = "boveda-alumnos-"

    static func fileName(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return filePrefix + f.string(from: date) + ".json"
    }

    /// Copias automáticas que hay en la carpeta, de la más antigua a la más nueva.
    public static func existing(in folder: URL) -> [URL] {
        let pattern = "^\(filePrefix)[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}\\.json$"
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.lastPathComponent.range(of: pattern, options: .regularExpression) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @discardableResult
    public static func run(vault url: URL, folder: URL, keep: Int = 8, now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dst = folder.appendingPathComponent(fileName(now))
        if !fm.fileExists(atPath: dst.path) { try fm.copyItem(at: url, to: dst) }
        for old in existing(in: folder).dropLast(max(1, keep)) { try fm.removeItem(at: old) }
        return dst
    }

    /// Sustituye la bóveda por una copia, comprobando antes que la contraseña la abre.
    /// La bóveda que hubiera se conserva con otro nombre.
    public static func restore(from copy: URL, to url: URL, password: String, now: Date = Date()) throws -> Vault {
        let data = try Data(contentsOf: copy)
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("anon-restore-\(UUID().uuidString).json")
        defer { try? fm.removeItem(at: tmp) }
        try data.write(to: tmp)
        _ = try Vault.open(at: tmp, password: password)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            let aside = url.deletingPathExtension().appendingPathExtension("anterior-\(Int(now.timeIntervalSince1970)).json")
            try fm.moveItem(at: url, to: aside)
        }
        try data.write(to: url, options: .atomic)
        return try Vault.open(at: url, password: password)
    }
}
