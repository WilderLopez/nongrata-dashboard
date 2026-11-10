// swift-tools-version: 6.0
// Copyright (c) 2026 Wilder Lopez. MIT License.

import PackageDescription

let package = Package(
    name: "NonGrataAdminKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "NonGrataAdminKit", targets: ["NonGrataAdminKit"]),
    ],
    targets: [
        .target(name: "NonGrataAdminKit"),
        .testTarget(
            name: "NonGrataAdminKitTests",
            dependencies: ["NonGrataAdminKit"],
            // A copy of NonGrata's spec/device-signature-vectors.json; scripts/check-vectors.sh
            // keeps it identical to the Worker's.
            resources: [.copy("Resources/device-signature-vectors.json")]
        ),
    ]
)
