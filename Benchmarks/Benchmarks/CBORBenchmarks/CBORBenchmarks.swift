import Benchmark
import CBOR

import Foundation
import Synchronization

/// What every library must read out of a workload: the bytes, the number of items in the tree, and what a decode returns. A library that disagrees is not decoding the same data.
struct Expectation: Equatable {
  var digest: UInt64
  var items: Int
  var decoded: Int
}

extension Workload {
  var expectation: Expectation {
    switch self {
    case .mdoc: Expectation(digest: 3_692_741_200_265_889_940, items: 66, decoded: 940)
    case .records: Expectation(digest: 8_536_041_191_775_619_371, items: 12986, decoded: 1000)
    case .integers: Expectation(digest: 11_071_056_114_622_017_607, items: 10001, decoded: 10000)
    case .doubles: Expectation(digest: 2_011_342_745_423_294_239, items: 10001, decoded: 10000)
    case .bigBytes: Expectation(digest: 16_247_951_815_355_738_176, items: 1, decoded: 1_048_576)
    case .smallBytes: Expectation(digest: 13_047_960_814_806_766_162, items: 1001, decoded: 1000)
    case .coseMaps: Expectation(digest: 6_960_397_450_519_345_046, items: 9926, decoded: 4463)
    }
  }
}

/// Work and error counts of one benchmark, printed to stderr once it has run so that a benchmark that does nothing, or fails, shows.
final class Tally: Sendable {
  let runs = Atomic(0)
  let work = Atomic(0)
  let errors = Atomic(0)

  func report(_ name: String) {
    let counts = "runs=\(runs.load(ordering: .relaxed)) sum=\(work.load(ordering: .relaxed)) errors=\(errors.load(ordering: .relaxed))"
    FileHandle.standardError.write(Data("work \(name) \(counts)\n".utf8))
  }
}

struct WrongLength: Error {}

/// Builds a candidate on first use, inside the benchmark, so that listing benchmarks costs nothing and a process that runs one benchmark holds the data of that one workload only.
final class Lazy<C: Candidate> {
  let workload: Workload
  private var candidate: C?
  private var inputLength = 0

  init(_ workload: Workload) { self.workload = workload }

  func get() -> C {
    if let candidate { return candidate }
    let buffers = Fixtures.buffers(for: workload)
    let built: C
    do { built = try C(workload, buffers) } catch { fatalError("\(C.name) \(workload.name): \(error)") }
    let seen = Expectation(
      digest: Fixtures.digest(buffers),
      items: built.itemCount(),
      decoded: (try? built.decode()) ?? -1
    )
    let want = workload.expectation
    if seen != want {
      FileHandle.standardError.write(
        Data("\(C.name) reads \(workload.name) as \(seen), expected \(want)\n".utf8)
      )
      exit(1)
    }
    candidate = built
    inputLength = buffers.reduce(0) { $0 + $1.count }
    return built
  }

  /// `count` if it is the length of the workload's input. The fixtures are already in Core Deterministic Encoding, so every library writes them back at that length in both modes.
  func written(_ count: Int) throws -> Int {
    guard count == inputLength else { throw WrongLength() }
    return count
  }
}

let metrics: [BenchmarkMetric] = [.wallClock, .mallocCountTotal, .mallocBytesCount, .peakMemoryResident, .instructions, .retainCount, .releaseCount, .objectAllocCount]

func register(_ name: String, _ body: @escaping () throws -> Int?) {
  let tally = Tally()
  Benchmark(
    name,
    configuration: .init(
      metrics: metrics,
      warmupIterations: 3,
      scalingFactor: .one,
      maxDuration: .seconds(2),
      maxIterations: 10_000
    )
  ) { benchmark in
    for _ in benchmark.scaledIterations {
      do {
        guard let result = try body() else { return }
        tally.runs.wrappingAdd(1, ordering: .relaxed)
        tally.work.wrappingAdd(result, ordering: .relaxed)
        blackHole(result)
      } catch {
        tally.errors.wrappingAdd(1, ordering: .relaxed)
      }
    }
  } teardown: {
    tally.report(name)
  }
}

func registerAll<C: Candidate>(_ type: C.Type, _ workload: Workload, deterministic: Bool, lookup: Bool) {
  let lazy = Lazy<C>(workload)
  register("\(workload.name)/decode/\(C.name)") { try lazy.get().decode() }
  register("\(workload.name)/encode/\(C.name)") { try lazy.written(lazy.get().encode()) }
  if deterministic {
    register("\(workload.name)/deterministic/\(C.name)") {
      try lazy.get().encodeDeterministic().map(lazy.written)
    }
  }
  if lookup {
    register("\(workload.name)/lookup/\(C.name)") { lazy.get().lookup() }
  }
}

let benchmarks: @Sendable () -> Void = {
  FileHandle.standardError.write(
    Data("CBORValue size/stride=\(MemoryLayout<CBORValue>.size)/\(MemoryLayout<CBORValue>.stride)\n".utf8)
  )
  for workload in Workload.allCases {
    let lookup = workload == .records || workload == .coseMaps
    registerAll(OursCandidate.self, workload, deterministic: true, lookup: lookup)
    registerAll(SwiftCBORCandidate.self, workload, deterministic: true, lookup: lookup)
    registerAll(PotentCandidate.self, workload, deterministic: true, lookup: lookup)
  }
  registerOursOnly()
}
