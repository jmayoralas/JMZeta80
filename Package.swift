// swift-tools-version:5.9
//
// Paquete SwiftPM local para JMZeta80 (emulación de la CPU Z80).
// Comparte las mismas fuentes que JMZeta80.xcodeproj: el paquete permite
// `swift build` / `swift test` con solo las Command Line Tools, y servirá
// como dependencia local del proyecto Sems.
//
// Modo lenguaje: Swift 5 (el modo por defecto de un manifiesto
// swift-tools-version 5.x; verificar con `swift build -v` → -swift-version 5).
// Swift 6 (strict concurrency) queda aplazado por decisión del usuario
// (2026-12-19).

import PackageDescription

let package = Package(
    name: "JMZeta80",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "JMZeta80",
            targets: ["JMZeta80"]
        ),
    ],
    targets: [
        .target(
            name: "JMZeta80",
            path: "JMZeta80",
            exclude: ["JMZeta80.h", "Info.plist"]
        ),
        .testTarget(
            name: "JMZeta80Tests",
            dependencies: ["JMZeta80"],
            path: "JMZeta80Tests",
            exclude: ["Info.plist"]
        ),
    ]
)