// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Veilryn",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "Veilryn",
            targets: ["Veilryn"]
        ),
    ],
    targets: [
        .target(
            name: "Veilryn",
            resources: [
                // Chakra Petch + its SIL OFL licence (must ship with the fonts)
                .copy("Fonts"),
            ]
        ),
    ]
)
