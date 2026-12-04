// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AnonimizadorAlumnos",
    defaultLocalization: "es",
    platforms: [.macOS(.v13)],
    targets: [
        // Lógica: bóveda cifrada, lectura/escritura de archivos, anonimizar y revelar.
        .target(name: "AnonCore"),
        // La app de escritorio (SwiftUI).
        .executableTarget(name: "Anonimizador", dependencies: ["AnonCore"]),
        // Herramienta de línea de comandos para pruebas.
        .executableTarget(name: "anon-cli", dependencies: ["AnonCore"]),
        .testTarget(name: "AnonCoreTests", dependencies: ["AnonCore"], resources: [.copy("Fixtures")]),
    ]
)
