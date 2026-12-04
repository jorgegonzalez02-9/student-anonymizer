import Foundation

/// Traduce un texto. La clave es el propio texto en español; si no hay traducción se usa la clave.
public func tr(_ key: String, _ args: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    // Los enteros de Swift son de 64 bits.
    return args.isEmpty ? format : String(format: format.replacingOccurrences(of: "%d", with: "%ld"), locale: Locale.current, arguments: args)
}
