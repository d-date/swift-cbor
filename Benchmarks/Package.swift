// swift-tools-version: 6.4
import Foundation
import PackageDescription

// SwiftPM names a path dependency after its directory, which differs between checkouts.
let cborPackage = URL(fileURLWithPath: Context.packageDirectory).deletingLastPathComponent().lastPathComponent

let package = Package(
  name: "swift-cbor-benchmarks",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(path: ".."),
    .package(url: "https://github.com/ordo-one/benchmark.git", from: "1.47.1"),
    .package(url: "https://github.com/valpackett/SwiftCBOR.git", from: "0.7.1"),
    .package(url: "https://github.com/outfoxx/PotentCodables.git", from: "3.5.3"),
  ],
  targets: [
    .executableTarget(
      name: "CBORBenchmarks",
      dependencies: [
        .product(name: "CBOR", package: cborPackage),
        .product(name: "Benchmark", package: "benchmark"),
        .product(name: "SwiftCBOR", package: "SwiftCBOR"),
        .product(name: "PotentCodables", package: "PotentCodables"),
      ],
      path: "Benchmarks/CBORBenchmarks",
      plugins: [.plugin(name: "BenchmarkPlugin", package: "benchmark")]
    )
  ]
)
