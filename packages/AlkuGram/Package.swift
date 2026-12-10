// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "AlkuGram",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AlkuGram", targets: ["AlkuGram"]),
    ],
    dependencies: [
        .package(name: "SharedCore", path: "../SharedCore"),
        .package(name: "HiddenSpace", path: "../HiddenSpace"),
    ],
    targets: [
        // pocketpy v2.2.0 (MIT), the release amalgamation, plus AlkuGram's bridge (alkupy.c), as on iOS: runs
        // exteraGram-style `.plugin` files. No `os` module; a watchdog stops a plugin that loops forever.
        .target(
            name: "AlkuGramPocketPy",
            path: "Sources/AlkuGramPocketPy",
            exclude: ["LICENSE"],
            cSettings: [
                .define("PK_ENABLE_OS", to: "0"),
                .define("PK_ENABLE_WATCHDOG", to: "1"),
                .define("NDEBUG", to: "1"),
                .unsafeFlags(["-std=c11", "-w"]),
            ]),
        .target(
            name: "AlkuGram",
            dependencies: [
                .product(name: "SharedCore", package: "SharedCore", condition: nil),
                .product(name: "HiddenSpaceArgon2", package: "HiddenSpace", condition: nil),
                "AlkuGramPocketPy",
            ],
            path: "Sources/AlkuGram",
            resources: [.process("Resources")]),
    ]
)
