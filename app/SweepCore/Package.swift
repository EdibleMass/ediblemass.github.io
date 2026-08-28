// swift-tools-version:5.9
import PackageDescription

// SweepCore holds every decision the detector makes, with no platform
// frameworks attached. AVFoundation hands it luminance, CoreMotion hands it
// directions, Network hands it banners — but none of that is imported here,
// so the scoring rules can be built and tested on any machine, including CI
// without a Mac.
let package = Package(
    name: "SweepCore",
    products: [
        .library(name: "SweepCore", targets: ["SweepCore"])
    ],
    targets: [
        .target(name: "SweepCore"),
        .testTarget(name: "SweepCoreTests", dependencies: ["SweepCore"])
    ]
)
