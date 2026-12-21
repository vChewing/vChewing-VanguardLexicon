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
      contextWordTokens.removeAll()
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

    /// 追加單一讀音鍵，對應輸入法逐音節落鍵的增量語義。
    ///
    /// 與 `insertKeys([...])` 一次填入不同：既有節點保留其落成時的前文過濾結果，
    /// 只有新出現的節點以當下已累積的候選詞集合過濾，與 Homa 的 `insertKey`／
    /// `assignNodes(.fillVacancies)` 同步。
    public func insertKey(_ key: Yukuaki.PossibleKey) throws {
      guard key.isValid else { throw Yukuaki.Exception.givenKeyIsEmpty }
      guard isKeyAvailable(key) else { throw Yukuaki.Exception.givenKeyHasNoResults(key.allValues) }
      let backup = (
        keys: keys,
        segments: segments,
        sentence: config.assembledSentence,
        tokens: contextWordTokens
      )
      let cursor = keys.count
      keys.append(key)
      do {
        try assignNodesIncrementally(oldCursor: cursor)
        config.assembledSentence = assemble()
      } catch {
        keys = backup.keys
        segments = backup.segments
        config.assembledSentence = backup.sentence
        contextWordTokens = backup.tokens
        throw error
      }
    }

    /// 追加單一讀音字串。
    public func insertKey(_ key: String) throws {
      try insertKey(Yukuaki.PossibleKey.singleKey(key))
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

    // MARK: Internal

    /// 依節點讀音陣列快取的組句候選索引。
    ///
    /// 只取決於節點的元圖內容；同一份辭典下同一個讀音陣列的候選索引不會變，
    /// 故可跨多次組句重用。`clear()` 時隨 `gramQueryCache` 一併清空。
    internal var pathFinderPlanCache = [Yukuaki.PathFinder.NodeCacheKey: Yukuaki.PathFinder.NodePlan]()

    // MARK: Private

    private struct QueryCacheKey: Hashable {
      let keys: [Yukuaki.PossibleKey]
    }

    private static let maxCachedQueries = 512

    private let gramQuerier: Yukuaki.GramQuerier
    private let gramAvailabilityChecker: Yukuaki.GramAvailabilityChecker?
    private var gramQueryCache = [QueryCacheKey: [Yukuaki.Gram]]()
    /// 前文過濾用之候選詞 token 集合（與 Homa `contextWordTokens` 同步）。
    private var contextWordTokens = Set<Yukuaki.PathFinder.ContextToken>()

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

    /// 追加單鍵時的增量節點收治（對應 Homa `assignNodes(.fillVacancies)`，僅追加）。
    private func assignNodesIncrementally(oldCursor: Int) throws {
      let lowerbound = Swift.max(0, oldCursor - config.maxSegLength)
      let upperbound = Swift.min(oldCursor + config.maxSegLength, keys.count)
      let rangeOfPositions = lowerbound ..< upperbound
      var maxSegLength = config.maxSegLength
      if maxSegLength > 4 {
        var product = 1
        var budgetExceeded = false
        for position in rangeOfPositions {
          guard keys.indices.contains(position) else { continue }
          let count = keys[position].count
          guard count > 1 else { continue }
          if product > Self.cartesianBudgetLimit / count {
            budgetExceeded = true
            break
          }
          product *= count
        }
        if budgetExceeded { maxSegLength = 4 }
      }
      var nodesChanged = false
      for position in rangeOfPositions {
        let rangeOfLengths = 1 ... Swift.min(maxSegLength, rangeOfPositions.upperBound - position)
        for theLength in rangeOfLengths {
          guard position + theLength <= keys.count, position >= 0 else { continue }
          let keySlice = Array(keys[position ..< (position + theLength)])
          let grams = queryGrams(keySlice, filter: contextWordTokens)
          for gram in grams {
            contextWordTokens.insert(.init(gram.current))
          }
          // 既有節點維持落成時的內容；僅新出現的節點以此時的過濾結果收治。
          if segments[position]?[theLength] != nil { continue }
          guard !grams.isEmpty else { continue }
          let node = Yukuaki.Node(keyArray4Query: keySlice.representativeKeys, grams: grams)
          segments[position, default: [:]][theLength] = node
          nodesChanged = true
        }
      }
      guard nodesChanged else { throw Yukuaki.Exception.noNodesAssigned }
    }

    /// 向辭典查詢 gram，並帶去重與快取。
    ///
    /// 帶 `filter` 時比照 Homa 的「前文過濾」：剔除 `previous` 不可能被選為前驗詞的
    /// 帶前文元圖；萬用符與無前文者保留。過濾結果取決於當下累積的候選詞集合，故不進快取。
    private func queryGrams(
      _ keys: [Yukuaki.PossibleKey],
      filter: Set<Yukuaki.PathFinder.ContextToken>? = nil
    )
      -> [Yukuaki.Gram] {
      let cacheKey = QueryCacheKey(keys: keys)
      if filter == nil, let cached = gramQueryCache[cacheKey] { return cached }
      var raw = gramQuerier(keys)
      if let filter {
        raw.removeAll { gram in
          guard let previous = gram.previous else { return false }
          if gram.hasWildcardPrevious { return false }
          return !filter.contains(.init(previous))
        }
      }
      // 與 Homa 之 `queryGrams` 同序：先以穩定排序排定元圖，再就地去重
      // （同讀音鍵、詞值、前文鏈只留排序在前者，即機率最高者）。
      let result = raw.sorted(by: Yukuaki.Node.sortGram).consolidated()
      if filter == nil {
        if gramQueryCache.count >= Self.maxCachedQueries {
          gramQueryCache.removeAll(keepingCapacity: true)
        }
        gramQueryCache[cacheKey] = result
      }
      return result
    }

    /// 建立整個節點格。
    private func assignNodes() throws {
      segments.removeAll()
      pathFinderPlanCache.removeAll()
      guard !keys.isEmpty else { throw Yukuaki.Exception.assemblerIsEmpty }
      let effectiveMaxSegLength = Self.effectiveMaxSegLength(keys: keys, maxSegLength: config.maxSegLength)
      var nodeCount = 0
      // 與 Homa 的 `assignNodes` 同步：由左至右、由短至長查詢節點，並以當下已見的
      // 詞值集合過濾「前文不可能成立」的帶前文元圖（Homa 的 context filter）。
      // 這會影響 DP 的文脈狀態分桶，進而影響 K-best 候選池；CLI 必須對齊同一批候選。
      contextWordTokens.removeAll()
      for position in 0 ..< keys.count {
        let upperbound = min(keys.count, position + effectiveMaxSegLength)
        guard upperbound > position else { continue }
        for length in 1 ... (upperbound - position) {
          let keySlice = Array(keys[position ..< (position + length)])
          let grams = queryGrams(keySlice, filter: contextWordTokens)
          for gram in grams {
            contextWordTokens.insert(.init(gram.current))
          }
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
