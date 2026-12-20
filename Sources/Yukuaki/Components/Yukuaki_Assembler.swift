// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

extension Yukuaki {
  /// 組句器。餵進一串讀音，吐出一條組句結果。
  ///
  /// 與 Homa 的 `Homa.Assembler` 相比，這裡去掉了游標、輸入法標記、行為感知、
  /// 節點覆寫鏡像與候選字輪替；剩下的就是「建立節點格 → 動態規劃 → 取路徑」。
  public final class Assembler {
    // MARK: Lifecycle

    public init(
      gramQuerier: @escaping Yukuaki.GramQuerier,
      gramAvailabilityChecker: Yukuaki.GramAvailabilityChecker? = nil,
      config: Yukuaki.Config = .init()
    ) {
      self.gramQuerier = gramQuerier
      self.gramAvailabilityChecker = gramAvailabilityChecker
      self.config = config
    }

    // MARK: Public

    /// 一次組句的候選路徑（用於「為什麼不是這一條」的診斷）。
    public struct CandidatePath: Codable, Hashable, Sendable {
      public let grams: [Yukuaki.GramInPath]
      public let score: Double

      public var text: String { grams.joinedSentence }
      public var keyArray: [String] { grams.flattenedKeys }
    }

    /// 節點格的傾印結果。
    public struct NodeDump: Hashable, Sendable {
      public struct Candidate: Hashable, Sendable {
        public let value: String
        public let probability: Double
      }

      public let position: Int
      public let segLength: Int
      public let keyArray: [String]
      public let gramCount: Int
      public let unigramCount: Int
      public let contextualCount: Int
      public let candidates: [Candidate]
    }

    /// 節點格的 Cartesian 展開上限。超過時把幅節上限壓到 4，與 Homa 的做法一致。
    public static let cartesianBudgetLimit = 625

    public internal(set) var config: Yukuaki.Config
    public private(set) var keys = [Yukuaki.PossibleKey]()
    public internal(set) var segments = [Int: Yukuaki.Segment]()

    /// 當前的組句結果。
    public var assembledSentence: [Yukuaki.GramInPath] { config.assembledSentence }

    /// 當前的組句結果攤成的字串。
    public var assembledText: String { config.assembledText }

    /// 該組句器是否為空。
    public var isEmpty: Bool { keys.isEmpty }

    /// 讀音數量。
    public var keyCount: Int { keys.count }

    /// 讀音鏈（每個按鍵取代表讀音）。
    public var representativeKeys: [String] { keys.representativeKeys }

    /// 清空組句器。
    public func clear() {
      keys.removeAll()
      segments.removeAll()
      gramQueryCache.removeAll()
      pathFinderPlanCache.removeAll()
      config.clear()
    }

    /// 餵入一批讀音並重新組句。
    public func insertKeys(_ possibleKeys: [Yukuaki.PossibleKey]) throws {
      guard !possibleKeys.isEmpty else { throw Yukuaki.Exception.givenKeyIsEmpty }
      guard possibleKeys.allSatisfy(\.isValid) else { throw Yukuaki.Exception.givenKeyIsEmpty }
      for key in possibleKeys {
        guard isKeyAvailable(key) else { throw Yukuaki.Exception.givenKeyHasNoResults(key.allValues) }
      }
      let backup = (keys: keys, segments: segments, sentence: config.assembledSentence)
      keys.append(contentsOf: possibleKeys)
      do {
        try assignNodes()
        let path = assemble()
        config.assembledSentence = path
      } catch {
        keys = backup.keys
        segments = backup.segments
        config.assembledSentence = backup.sentence
        throw error
      }
    }

    /// 以讀音字串餵入並重新組句。
    public func insertKeys(_ possibleKeys: [String]) throws {
      try insertKeys(possibleKeys.map { Yukuaki.PossibleKey.singleKey($0) })
    }

    /// 重建整個節點格。
    public func rebuild() throws {
      guard !keys.isEmpty else { return }
      try assignNodes()
      config.assembledSentence = assemble()
    }

    /// 傾印節點格。
    public func dumpNodes(limitPerNode: Int = 5) -> [NodeDump] {
      segments.keys.sorted().flatMap { position in
        segments[position, default: [:]].keys.sorted().compactMap { length -> NodeDump? in
          guard let node = segments[position]?[length] else { return nil }
          let sortedGrams = node.grams.sorted(by: Yukuaki.Node.sortGram)
          let candidates = sortedGrams
            .filter(\.isUnigram)
            .prefix(limitPerNode)
            .map { NodeDump.Candidate(value: $0.current, probability: $0.probability) }
          return NodeDump(
            position: position,
            segLength: length,
            keyArray: node.keyArray4Query,
            gramCount: node.grams.count,
            unigramCount: node.grams.filter(\.isUnigram).count,
            contextualCount: node.grams.filter { !$0.isUnigram }.count,
            candidates: Array(candidates)
          )
        }
      }
    }

    /// 檢查辭典節點格中是否存在能精確組出 `text` 的路徑（不看分數與 top-K 配額）。
    public func hasDictionaryPath(matching text: String) -> Bool {
      guard !keys.isEmpty else { return false }
      let target = Array(text)
      guard !target.isEmpty else { return false }
      let keyCount = keys.count
      var reachable = [[Bool]](
        repeating: [Bool](repeating: false, count: target.count + 1),
        count: keyCount + 1
      )
      reachable[0][0] = true
      for position in 0 ..< keyCount {
        for offset in 0 ... target.count where reachable[position][offset] {
          guard let segment = segments[position] else { continue }
          for (segLength, node) in segment {
            let nextPosition = position + segLength
            guard nextPosition <= keyCount else { continue }
            for gram in node.grams {
              let chars = Array(gram.current)
              guard !chars.isEmpty, offset + chars.count <= target.count else { continue }
              guard Array(target[offset ..< (offset + chars.count)]) == chars else { continue }
              reachable[nextPosition][offset + chars.count] = true
            }
          }
        }
      }
      return reachable[keyCount][target.count]
    }

    /// 以 per-state top-K 取得最靠前的若干條候選路徑。    /// 以 per-state top-K 取得最靠前的若干條候選路徑。
    /// - Note: 與 `PathFinder.run` 共用同一套展開規則；第一條必定等於 `assemble()`。
    public func topPaths(limit: Int = 8) -> [CandidatePath] {
      guard !segments.isEmpty, !keys.isEmpty else { return [] }
      let width = max(1, limit)
      let paths = Yukuaki.PathFinder.findPaths(
        segments: segments,
        keyCount: keys.count,
        keys: keys,
        cache: &pathFinderPlanCache,
        limit: width
      )
      let expanded = Self.expandedPaths(
        from: paths,
        segments: segments,
        keyCount: keys.count,
        limit: width
      )
      return expanded.map { CandidatePath(grams: $0.grams, score: $0.score) }
    }

    // MARK: Internal

    /// 依節點讀音陣列快取的組句候選索引。
    ///
    /// 只取決於節點的元圖內容；同一份辭典下同一個讀音陣列的候選索引不會變，
    /// 故可跨多次組句重用。`clear()` 時隨 `gramQueryCache` 一併清空。
    internal var pathFinderPlanCache = [Yukuaki.PathFinder.QueryKey: Yukuaki.PathFinder.NodePlan]()

    // MARK: Private

    private struct QueryCacheKey: Hashable {
      let keys: [Yukuaki.PossibleKey]
    }

    private static let maxCachedQueries = 512

    private let gramQuerier: Yukuaki.GramQuerier
    private let gramAvailabilityChecker: Yukuaki.GramAvailabilityChecker?
    private var gramQueryCache = [QueryCacheKey: [Yukuaki.Gram]]()

    /// 在 DP 路徑之外補入局部鄰近候選，再按分數取前 `limit` 條；首條恆為 DP 首選。
    private static func expandedPaths(
      from paths: [Yukuaki.PathFinder.SolvedPath],
      segments: [Int: Yukuaki.Segment],
      keyCount: Int,
      limit: Int
    )
      -> [Yukuaki.PathFinder.SolvedPath] {
      guard limit > 1, let baseline = paths.first else { return paths }
      var candidates = paths
      var seen = Set(paths.map(\.text))
      let neighborBudget = max(limit * 8, 64)
      let bases = Array(paths.prefix(4))
      let perBase = max(1, neighborBudget / max(bases.count, 1))
      for base in bases {
        for neighbor in Yukuaki.PathFinder.localNeighborPaths(
          around: base,
          segments: segments,
          keyCount: keyCount,
          budget: perBase
        ) where seen.insert(neighbor.text).inserted {
          candidates.append(neighbor)
        }
      }
      let rest = candidates.dropFirst().sorted { lhs, rhs in
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.text != rhs.text { return lhs.text < rhs.text }
        return lhs.steps.count < rhs.steps.count
      }
      if limit <= 8 { return [baseline] + Array(rest.prefix(limit - 1)) }
      var primary = [Yukuaki.PathFinder.SolvedPath]()
      var deferred = [Yukuaki.PathFinder.SolvedPath]()
      var lastGroupScore = baseline.score
      for candidate in rest {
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
        let key = Self.expandedPathDiversityKey(candidate, baseline: baseline)
        if groups[key] == nil { groupOrder.append(key) }
        groups[key, default: []].append(candidate)
      }
      var selected = [Yukuaki.PathFinder.SolvedPath]()
      var round = 0
      var progressed = true
      while selected.count < limit - 1, progressed {
        progressed = false
        for key in groupOrder {
          guard selected.count < limit - 1 else { break }
          guard let group = groups[key], round < group.count else { continue }
          selected.append(group[round])
          progressed = true
        }
        round += 1
      }
      return [baseline] + selected
    }

    /// 候選相對 baseline 的改動特徵：同切段取被改動位置的詞值，異切段取切段鍵。
    private static func expandedPathDiversityKey(
      _ path: Yukuaki.PathFinder.SolvedPath,
      baseline: Yukuaki.PathFinder.SolvedPath
    )
      -> String {
      let sameSegmentation = path.steps.count == baseline.steps.count
        && zip(path.steps, baseline.steps).allSatisfy {
          $0.position == $1.position && $0.segLength == $1.segLength
        }
      guard sameSegmentation else {
        let key = path.steps.map { "\($0.position):\($0.segLength)" }.joined(separator: ",")
        return "seg:\(key)"
      }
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

    /// 依 Cartesian 展開量決定實際可用的幅節上限。
    private static func effectiveMaxSegLength(keys: [Yukuaki.PossibleKey], maxSegLength: Int) -> Int {
      func worstProduct(within maxLength: Int) -> Int {
        var worst = 1
        for position in keys.indices {
          var product = 1
          let upperbound = min(keys.count, position + maxLength)
          for cursor in position ..< upperbound {
            product = min(Int.max / 2, product * max(1, keys[cursor].count))
          }
          worst = max(worst, product)
        }
        return worst
      }
      var effective = maxSegLength
      while effective > 4, worstProduct(within: effective) > cartesianBudgetLimit {
        effective -= 1
      }
      return effective
    }

    /// 檢查該按鍵是否至少有一條詞條。
    private func isKeyAvailable(_ key: Yukuaki.PossibleKey) -> Bool {
      if let gramAvailabilityChecker { return gramAvailabilityChecker(key.allValues) }
      return !queryGrams([key]).isEmpty
    }

    /// 向辭典查詢 gram，並帶去重與快取。
    private func queryGrams(_ keys: [Yukuaki.PossibleKey]) -> [Yukuaki.Gram] {
      let cacheKey = QueryCacheKey(keys: keys)
      if let cached = gramQueryCache[cacheKey] { return cached }
      // 去重：同（讀音鍵, 詞值, 前文鏈）只留機率最高者——與引擎側 `consolidate` 同身分規則。
      // 舊制以 `Set<Gram>` 去重，而 `Gram` 之 `Hashable` 含 `probability`，故只砍「完全相同」的
      // 兩筆；同值不同分（如某字同時有 `@` 列與 `>7` 列）會並存進節點。
      var result = gramQuerier(keys).consolidated()
      result.sort(by: Yukuaki.Node.sortGram)
      if gramQueryCache.count >= Self.maxCachedQueries { gramQueryCache.removeAll(keepingCapacity: true) }
      gramQueryCache[cacheKey] = result
      return result
    }

    /// 建立整個節點格。
    private func assignNodes() throws {
      segments.removeAll()
      guard !keys.isEmpty else { throw Yukuaki.Exception.assemblerIsEmpty }
      let effectiveMaxSegLength = Self.effectiveMaxSegLength(keys: keys, maxSegLength: config.maxSegLength)
      var nodeCount = 0
      for position in 0 ..< keys.count {
        let upperbound = min(keys.count, position + effectiveMaxSegLength)
        guard upperbound > position else { continue }
        for length in 1 ... (upperbound - position) {
          let keySlice = Array(keys[position ..< (position + length)])
          let grams = queryGrams(keySlice)
          guard !grams.isEmpty else { continue }
          let node = Yukuaki.Node(keyArray4Query: keySlice.representativeKeys, grams: grams)
          segments[position, default: [:]][length] = node
          nodeCount += 1
        }
      }
      guard nodeCount > 0 else { throw Yukuaki.Exception.noNodesAssigned }
    }
  }
}
