// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// MARK: - Yukuaki.Assembler + Candidate Generation

extension Yukuaki.Assembler {
  // MARK: Public

  /// 以 per-state top-K 取得最靠前的若干條候選路徑。
  ///
  /// 與輸入法所用之 Homa `eligibleRerankCandidates(limit:)` 同步：先取 K-best、
  /// 補局部鄰近候選，再依分數／文字距離排序並套用同一套多樣性配額。
  /// 第一條必定等於 `assemble()` 的結果。
  public func topPaths(limit: Int = 8) -> [CandidatePath] {
    guard limit > 0, !segments.isEmpty, !keys.isEmpty else { return [] }
    let preloaded = nBest(limit: max(limit, 8))
    guard let baseline = preloaded.first else { return [] }
    let result = eligibleRerankCandidates(
      baseline: baseline,
      preloaded: preloaded,
      limit: limit
    )
    return result.map { CandidatePath(grams: $0.grams, score: $0.score) }
  }

  // MARK: Private

  private func nBest(limit: Int) -> [Yukuaki.PathFinder.SolvedPath] {
    guard limit > 0 else { return [] }
    let paths = Yukuaki.PathFinder.findPaths(
      segments: segments,
      keyCount: keys.count,
      cache: &pathFinderPlanCache,
      limit: limit
    )
    guard limit > 1,
          let baseline = Yukuaki.PathFinder.findPaths(
            segments: segments,
            keyCount: keys.count,
            cache: &pathFinderPlanCache,
            limit: 1
          ).first
    else { return paths }
    var result = [baseline]
    result.reserveCapacity(limit)
    for path in paths where path.text != baseline.text {
      result.append(path)
      if result.count == limit { break }
    }
    return result
  }

  private func eligibleRerankCandidates(
    baseline: Yukuaki.PathFinder.SolvedPath,
    preloaded paths: [Yukuaki.PathFinder.SolvedPath],
    limit: Int
  )
    -> [Yukuaki.PathFinder.SolvedPath] {
    guard limit > 0, !keys.isEmpty else { return [] }
    var collected = [Yukuaki.PathFinder.SolvedPath]()
    var seen = Set<String>()
    let baselineKey = Yukuaki.PathFinder.rerankCandidateKey(baseline)
    func append(_ path: Yukuaki.PathFinder.SolvedPath) {
      guard collected.count < max(limit * 16, 128),
            isEligibleForRerank(path, baseline: baseline)
      else { return }
      guard seen.insert(Yukuaki.PathFinder.rerankCandidateKey(path)).inserted else { return }
      collected.append(path)
    }
    append(baseline)
    for path in paths { append(path) }
    var neighborCount = 0
    let neighborBudget = max(limit * 8, 64)
    let bases = [baseline] + Array(paths.dropFirst().prefix(3))
    for (index, base) in bases.enumerated() {
      guard neighborCount < neighborBudget else { break }
      let basesLeft = bases.count - index
      let baseBudget = max(1, (neighborBudget - neighborCount) / basesLeft)
      for neighbor in Yukuaki.PathFinder.localNeighborPaths(
        around: base,
        segments: segments,
        keyCount: keys.count,
        budget: baseBudget
      ) {
        neighborCount += 1
        append(neighbor)
        if neighborCount >= neighborBudget { break }
      }
    }
    var indexed = collected.enumerated().map { ($0.offset, $0.element) }
    indexed.sort {
      if $0.1.score != $1.1.score { return $0.1.score > $1.1.score }
      let lhsDistance = rerankTextDistance(from: $0.1, to: baseline)
      let rhsDistance = rerankTextDistance(from: $1.1, to: baseline)
      if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
      return $0.0 < $1.0
    }
    let sorted = indexed.map(\.1)
    if limit > 8 {
      let baselineSegmentation = rerankSegmentationKey(baseline)
      let nonStructural = sorted.filter {
        rerankSegmentationKey($0) == baselineSegmentation
      }
      let structural = sorted.filter {
        rerankSegmentationKey($0) != baselineSegmentation
      }
      var result = selectDiverseRerankCandidates(
        from: nonStructural,
        baseline: baseline,
        limit: min(limit, 8),
        key: { self.rerankChangedStepSignature($0, baseline: baseline) }
      )
      let structuralQuota = min(limit - 8, 8)
      if structuralQuota > 0 {
        let structuralSelection = selectDiverseRerankCandidates(
          from: structural,
          baseline: baseline,
          limit: structuralQuota,
          key: { self.rerankSegmentationKey($0) }
        )
        var seenKeys = Set(result.map { Yukuaki.PathFinder.rerankCandidateKey($0) })
        for candidate in structuralSelection where result.count < limit {
          let key = Yukuaki.PathFinder.rerankCandidateKey(candidate)
          guard seenKeys.insert(key).inserted else { continue }
          result.append(candidate)
        }
      }
      if result.count < limit {
        var seenKeys = Set(result.map { Yukuaki.PathFinder.rerankCandidateKey($0) })
        for candidate in sorted where result.count < limit {
          let key = Yukuaki.PathFinder.rerankCandidateKey(candidate)
          guard seenKeys.insert(key).inserted else { continue }
          result.append(candidate)
        }
      }
      if result.count > limit { result.removeLast(result.count - limit) }
      return sortRerankCandidates(result, baseline: baseline, baselineKey: baselineKey)
    }
    return selectRerankCandidates(from: sorted, baseline: baseline, limit: limit)
  }

  private func isEligibleForRerank(
    _ path: Yukuaki.PathFinder.SolvedPath,
    baseline: Yukuaki.PathFinder.SolvedPath
  )
    -> Bool {
    guard let total = Yukuaki.PathFinder.computedRerankScore(
      steps: path.steps,
      grams: path.grams,
      segments: segments,
      keyCount: keys.count
    ), abs(total - path.score) <= 1e-9
    else { return false }
    return rerankLiteralKeySignatures(path) == rerankLiteralKeySignatures(baseline)
      && rerankHostProtectedKeySignatures(path) == rerankHostProtectedKeySignatures(baseline)
  }

  private func selectDiverseRerankCandidates(
    from candidates: [Yukuaki.PathFinder.SolvedPath],
    baseline: Yukuaki.PathFinder.SolvedPath,
    limit: Int,
    key: (Yukuaki.PathFinder.SolvedPath) -> String
  )
    -> [Yukuaki.PathFinder.SolvedPath] {
    guard limit > 0 else { return [] }
    let baselineKey = Yukuaki.PathFinder.rerankCandidateKey(baseline)
    var primary = [Yukuaki.PathFinder.SolvedPath]()
    var deferred = [Yukuaki.PathFinder.SolvedPath]()
    var lastGroupScore = baseline.score
    for candidate in candidates {
      guard Yukuaki.PathFinder.rerankCandidateKey(candidate) != baselineKey else { continue }
      if abs(candidate.score - lastGroupScore) <= 1e-12 {
        deferred.append(candidate)
      } else {
        lastGroupScore = candidate.score
        primary.append(candidate)
      }
    }
    var groups = [String: [Yukuaki.PathFinder.SolvedPath]]()
    var groupOrder = [String]()
    for candidate in primary + deferred {
      let groupKey = key(candidate)
      if groups[groupKey] == nil { groupOrder.append(groupKey) }
      groups[groupKey, default: []].append(candidate)
    }
    var result = [baseline]
    var round = 0
    var progressed = true
    while result.count < limit, progressed {
      progressed = false
      for groupKey in groupOrder {
        guard result.count < limit else { break }
        guard let group = groups[groupKey], round < group.count else { continue }
        result.append(group[round])
        progressed = true
      }
      round += 1
    }
    if result.count > limit { result.removeLast(result.count - limit) }
    return result
  }

  private func rerankChangedStepSignature(
    _ path: Yukuaki.PathFinder.SolvedPath,
    baseline: Yukuaki.PathFinder.SolvedPath
  )
    -> String {
    let sameSegmentation = path.steps.count == baseline.steps.count
      && zip(path.steps, baseline.steps).allSatisfy {
        $0.position == $1.position && $0.segLength == $1.segLength
      }
    guard sameSegmentation else { return "seg:\(rerankSegmentationKey(path))" }
    var changed = [String]()
    for index in path.grams.indices {
      let pathGram = path.grams[index]
      let baselineGram = baseline.grams[index]
      guard pathGram.value != baselineGram.value
        || pathGram.keyArray != baselineGram.keyArray
      else { continue }
      changed.append("\(path.steps[index].position):\(path.steps[index].segLength)")
    }
    if changed.isEmpty { return "same" }
    return "pos:" + changed.joined(separator: "|")
  }

  private func selectRerankCandidates(
    from candidates: [Yukuaki.PathFinder.SolvedPath],
    baseline: Yukuaki.PathFinder.SolvedPath,
    limit: Int
  )
    -> [Yukuaki.PathFinder.SolvedPath] {
    let baselineKey = Yukuaki.PathFinder.rerankCandidateKey(baseline)
    var result = [baseline]
    var deferred = [Yukuaki.PathFinder.SolvedPath]()
    var lastGroupScore = baseline.score
    for candidate in candidates {
      guard result.count < limit else { break }
      guard Yukuaki.PathFinder.rerankCandidateKey(candidate) != baselineKey else { continue }
      if abs(candidate.score - lastGroupScore) <= 1e-12 {
        deferred.append(candidate)
        continue
      }
      lastGroupScore = candidate.score
      result.append(candidate)
    }
    for candidate in deferred where result.count < limit {
      result.append(candidate)
    }
    if result.count > limit { result.removeLast(result.count - limit) }
    return result
  }

  private func sortRerankCandidates(
    _ candidates: [Yukuaki.PathFinder.SolvedPath],
    baseline: Yukuaki.PathFinder.SolvedPath,
    baselineKey: String
  )
    -> [Yukuaki.PathFinder.SolvedPath] {
    candidates.sorted { lhs, rhs in
      let lhsIsBaseline = Yukuaki.PathFinder.rerankCandidateKey(lhs) == baselineKey
      let rhsIsBaseline = Yukuaki.PathFinder.rerankCandidateKey(rhs) == baselineKey
      if lhsIsBaseline != rhsIsBaseline { return lhsIsBaseline }
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      let lhsDistance = rerankTextDistance(from: lhs, to: baseline)
      let rhsDistance = rerankTextDistance(from: rhs, to: baseline)
      if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
      return Yukuaki.PathFinder.rerankCandidateKey(lhs)
        < Yukuaki.PathFinder.rerankCandidateKey(rhs)
    }
  }

  private func rerankSegmentationKey(_ path: Yukuaki.PathFinder.SolvedPath) -> String {
    path.steps.map { "\($0.position):\($0.segLength)" }.joined(separator: ",")
  }

  private func rerankTextDistance(
    from path: Yukuaki.PathFinder.SolvedPath,
    to baseline: Yukuaki.PathFinder.SolvedPath
  )
    -> Int {
    let lhs = Array(path.text)
    let rhs = Array(baseline.text)
    guard lhs.count == rhs.count else { return max(lhs.count, rhs.count) }
    return zip(lhs, rhs).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
  }

  private func rerankLiteralKeySignatures(
    _ path: Yukuaki.PathFinder.SolvedPath
  )
    -> [String] {
    var signatures = [String]()
    for (step, gram) in zip(path.steps, path.grams) {
      guard gram.keyArray.contains(where: { $0.hasPrefix("_") }) else { continue }
      let scalars = Array(gram.value.unicodeScalars)
      if scalars.count == gram.keyArray.count {
        for (offset, key) in gram.keyArray.enumerated() where key.hasPrefix("_") {
          signatures.append("\(step.position + offset):\(key):\(scalars[offset])")
        }
      } else {
        let keys = gram.keyArray.joined(separator: "\u{1f}")
        signatures.append("\(step.position):\(step.segLength):\(keys):\(gram.value)")
      }
    }
    return signatures.sorted()
  }

  private func rerankHostProtectedKeySignatures(
    _ path: Yukuaki.PathFinder.SolvedPath
  )
    -> [String] {
    var signatures = [String]()
    for (step, gram) in zip(path.steps, path.grams) where Self.rerankGramIsHostProtected(gram) {
      signatures.append(
        "\(step.position):\(step.segLength):\(gram.keyArray.joined(separator: "\u{1f}")):\(gram.value)"
      )
    }
    return signatures.sorted()
  }

  private static func rerankGramIsHostProtected(_ gram: Yukuaki.GramInPath) -> Bool {
    for scalar in gram.value.unicodeScalars {
      let value = scalar.value
      if (0x30 ... 0x39).contains(value)
        || (0x41 ... 0x5A).contains(value)
        || (0x61 ... 0x7A).contains(value)
        || (0xFF10 ... 0xFF19).contains(value)
        || (0xFF21 ... 0xFF3A).contains(value)
        || (0xFF41 ... 0xFF5A).contains(value) { return true }
    }
    return false
  }
}
