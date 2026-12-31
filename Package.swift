// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "swift-cbor",
  platforms: [
    .iOS(.v16),
    .macOS(.v13),
    .tvOS(.v16),
    .watchOS(.v9),
    .visionOS(.v1),
  ],
  products: [
    .library(name: "CBOR", targets: ["CBOR"]),
    .library(name: "SerializationCBOR", targets: ["SerializationCBOR"]),
  ],
  traits: [
    .trait(
      name: "Serialization",
      description: "CBOR as a swift-serialization format. Linux, Windows, Android and WASI only."
    )
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.1.2"))
  ],
  targets: [
    .target(name: "CBOR"),
    .target(
      name: "SerializationCBOR",
      dependencies: [
        "CBOR",
        .product(
          name: "Serialization",
          package: "swift-serialization",
          condition: .when(platforms: [.linux, .windows, .android, .wasi], traits: ["Serialization"])
        ),
      ],
      swiftSettings: [.enableExperimentalFeature("Lifetimes", .when(traits: ["Serialization"]))]
    ),
    .testTarget(name: "CBORTests", dependencies: ["CBOR"]),
    .testTarget(
      name: "SerializationCBORTests",
      dependencies: [
        "CBOR",
        "SerializationCBOR",
        .product(
          name: "Serialization",
          package: "swift-serialization",
          condition: .when(platforms: [.linux, .windows, .android, .wasi], traits: ["Serialization"])
        ),
      ],
      swiftSettings: [.enableExperimentalFeature("Lifetimes", .when(traits: ["Serialization"]))]
    ),
    .executableTarget(name: "FuzzCBOR", dependencies: ["CBOR"]),
    .testTarget(name: "FuzzCBORTests", dependencies: ["FuzzCBOR"]),
  ]
)
