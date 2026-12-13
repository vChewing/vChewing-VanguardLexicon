// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Testing

@testable import Yukuaki

@Suite("Yukuaki：P401 bench")
struct YukuakiP401Bench {
  // MARK: Internal

  @Test("P401 bench")
  func bench() throws {
    guard ProcessInfo.processInfo.environment["P401_BENCH"] == "1" else { return }
    for keyCount in [8, 16, 32] {
      let assembler = try makeAssembler(keyCount: keyCount)
      _ = assembler.assembleWithScore()
      for k in [1, 4, 8, 16] {
        var samples = [Double]()
        for _ in 0 ..< 60 {
          let start = DispatchTime.now().uptimeNanoseconds
          _ = assembler.topPaths(limit: k)
          let end = DispatchTime.now().uptimeNanoseconds
          samples.append(Double(end - start) / 1_000_000)
        }
        samples.sort()
        let p50 = samples[samples.count / 2]
        let p95 = samples[Int(Double(samples.count - 1) * 0.95)]
        print(
          "YUKUAKI keys=\(keyCount) k=\(k) p50=\(String(format: "%.3f", p50))ms p95=\(String(format: "%.3f", p95))ms"
        )
      }
    }
  }

  // MARK: Private

  private func makeAssembler(keyCount: Int) throws -> Yukuaki.Assembler {
    var grams = [Yukuaki.Gram]()
    for i in 0 ..< keyCount {
      grams.append(.init(keyArray: ["k\(i)"], current: "A\(i)", probability: -1))
      grams.append(.init(keyArray: ["k\(i)"], current: "B\(i)", probability: -2))
      if i > 0 {
        grams.append(.init(keyArray: ["k\(i)"], current: "B\(i)", previous: "A\(i - 1)", probability: -0.5))
      }
      if i > 1 {
        grams.append(.init(
          keyArray: ["k\(i)"], current: "C\(i)", previous: "A\(i - 1)", anterior: "A\(i - 2)",
          probability: -0.25
        ))
      }
    }
    let assembler = Yukuaki.Assembler(
      gramQuerier: { keys in
        let wanted = keys.representativeKeys
        return grams.filter { $0.keyArray == wanted }
      },
      gramAvailabilityChecker: { keys in grams.contains { $0.keyArray == keys } },
      config: Yukuaki.Config(maxSegLength: 10)
    )
    try assembler.insertKeys((0 ..< keyCount).map { "k\($0)" })
    return assembler
  }
}
