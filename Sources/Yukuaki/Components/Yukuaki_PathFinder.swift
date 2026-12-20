// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

// MARK: - Yukuaki.PathFinder

extension Yukuaki {
  /// 動態規劃求最佳路徑。與 Homa 的 `Homa.PathFinder` 邏輯相同：
  /// 逐格推進，同一個「狀態」只保留分數最高的前驅。
  ///
  /// 這裡的狀態不是單純的「位置」，而是「位置＋前文」：到達某一格時，除了「走到哪裡」
  /// 之外還得記住「前面兩個詞分別是什麼」，因為同一個節點在不同前文下的分數不同
  /// （n-gram 加成只在命中前文時才生效）。
  ///
  /// 本引擎稱已讀入的前驗詞鏈為「負向文脈（rear context）」、稱尚未讀入而將用以定案的
  /// 後續詞為「正向文脈（front context）」。
  ///
  /// 若只用「位置」當狀態（P324 之前的做法），就會在「負向文脈還不足以定案」的格子提早
  /// 丟掉之後可能翻盤的候選：例如「要 ㄗㄞˋ ㄓㄜˋㄧㄤˋ」在走到「再」時只看得到
  /// 「要」，「再這樣」的加成要等到「這樣」被加入時才知道，於是「在」那條路早已被砍，
  /// 正向文脈的 n-gram 永遠沒有機會生效。把「前文」納入狀態之後，「在」與「再」兩條
  /// 假設都會活到「這樣」被評分的那一刻，再一起比較。
  ///
  /// ## 為何要「先編索引、再推導」
  ///
  /// 每個節點底下可能掛著為數可觀的帶前文元圖（同一讀音之下，每個前驗詞各一條）。
  /// 若每一筆 DP 狀態都把整個節點的元圖陣列掃一遍、逐條比對字串，成本即
  /// 「狀態數 × 節點元圖數」；且字串雜湊在推導期間會反覆發生。故：
  ///
  /// 1. 推導期間的狀態鍵只碰 `ContextToken`（字串＋預先算好的 UTF-8 FNV-1a 雜湊），
  ///    不觸發標準字串雜湊的正規化檢查——那是本路徑上最貴的單一操作。
  /// 2. 每個節點只編一次候選索引（`NodePlan`）：帶前文元圖按 (previous, anterior) 分桶、
  ///    單元圖只記索引。任一狀態只要一次查表即可取出**同一批、同次序**的候選。
  /// 3. 候選索引只取決於節點的元圖內容，故按節點的讀音陣列放進組句器的
  ///    `pathFinderPlanCache`；同一個讀音陣列在同一份辭典下只編一次。
  public enum PathFinder {
    // MARK: Public

    /// 求解最佳路徑，並把沿途選定的 gram 寫回節點格。
    /// - Parameters:
    ///   - segments: 節點格。會被就地寫回（節點的當前 gram 會同步成路徑上的選擇）。
    ///   - keyCount: 讀音總數。
    /// - Returns: 最佳路徑與其總分。無解時回傳空路徑與 0。
    public static func run(
      segments: inout [Int: Yukuaki.Segment],
      keyCount: Int
    )
      -> (path: [Yukuaki.GramInPath], score: Double) {
      var cache = [QueryKey: NodePlan]()
      return run(segments: &segments, keyCount: keyCount, keys: nil, cache: &cache)
    }

    // MARK: Internal

    /// 節點候選索引之快取鍵：實際送進辭典查詢的那段按鍵（含替代讀音）。
    ///
    /// 不可只用「代表讀音」：同一段代表讀音在不同位置可能有不同的替代讀音集合，
    /// 查出的元圖因此不同。整段按鍵才是查詢的身分。
    struct QueryKey: Hashable {
      let keys: ArraySlice<Yukuaki.PossibleKey>
    }

    /// 一筆 DP 狀態：到達 `position` 時，前兩詞分別是 `previous` 與 `anterior`。
    struct State {
      let position: Int
      let previous: ContextToken?
      let anterior: ContextToken?
      let score: Double
      let parentID: Int
      let gram: Yukuaki.Gram?
      let gramOrder: Int32
      let isExplicit: Bool
      let segLength: Int
    }

    /// DP 狀態鍵當中的前文部分；`nil` 代表「無」。
    struct Ctxt: Hashable {
      let previous: ContextToken?
      let anterior: ContextToken?
    }

    /// 文脈詞值。自家雜湊只讀 UTF-8 bytes，不觸發字串正規化檢查。
    struct ContextToken: Hashable {
      // MARK: Lifecycle

      init(_ raw: String) {
        self.raw = raw
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in raw.utf8 {
          hash ^= UInt64(byte)
          hash = hash &* 0x0000_0100_0000_01B3
        }
        self.precomputedHash = hash
      }

      // MARK: Internal

      let raw: String
      let precomputedHash: UInt64

      static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.precomputedHash == rhs.precomputedHash && lhs.raw == rhs.raw
      }

      func hash(into hasher: inout Hasher) {
        hasher.combine(precomputedHash)
      }
    }

    /// 一筆候選：節點元圖陣列內的位置與其計分。
    struct ContextEntry {
      let order: Int32
      let score: Double
    }

    /// 一筆單元圖之暫存資料：供按文脈表取捨。
    struct UnigramRef {
      let order: Int32
      let current: String
      let probability: Double
    }

    /// 節點層級的候選索引。只取決於節點的元圖內容，故可跨組句器重用。
    ///
    /// 以參考型別存放：快取內的同一份索引會先後交給多個組句器使用，
    /// 若用值型別，每次取用都得逐欄複製（三份字典、兩份陣列、一份集合）。
    final class NodePlan {
      // MARK: Lifecycle

      init(
        fallbackOrder: Int32?,
        topUnigramOrder: Int32?,
        unigramBaseline: Double?,
        unigramRefs: [UnigramRef],
        hasUnigram: Bool
      ) {
        self.fallbackOrder = fallbackOrder
        self.topUnigramOrder = topUnigramOrder
        self.unigramBaseline = unigramBaseline
        self.unigramRefs = unigramRefs
        self.hasUnigram = hasUnigram
      }

      // MARK: Internal

      /// 節點連一條單元圖都沒有時，各狀態共用的退路（元圖陣列之首條）。
      let fallbackOrder: Int32?
      /// 陣列順序上的第一條單元圖之位置與機率；兩者同為 nil 即「本節點無單元圖」。
      let topUnigramOrder: Int32?
      let unigramBaseline: Double?
      var unigramRefs: [UnigramRef]
      let hasUnigram: Bool
      /// 雙元圖（anterior 為空）：只管 previous。anterior 為空者對任何 anterior 都成立，
      /// 故不可與三元圖同桶——否則前前驗詞在場時雙元圖會整批失配。
      var bigrams: [ContextToken: [ContextEntry]] = [:]
      /// 三元圖：previous 與 anterior 皆指定。
      var trigrams: [Ctxt: [ContextEntry]] = [:]
      /// 缺口列且 anterior 為空：previous 與 anterior 皆不拘。
      var wildcardAny: [ContextEntry] = []
      /// 缺口列且 anterior 指定：previous 不拘、anterior 須相符。
      var wildcardByAnterior: [ContextToken: [ContextEntry]] = [:]
      /// 本節點所有被當作前驗詞／前前驗詞使用過的詞值。
      var contextTokens: Set<ContextToken> = []
    }

    /// 候選路徑上的一格；與 Homa 的 `PathStep` 同義，但不跨 package 共用型別。
    struct PathStep: Hashable, Sendable {
      let position: Int
      let segLength: Int
      let gramOrder: Int32
    }

    /// 內部求解結果：公開的 `CandidatePath` 不含座標，故另存一份供 `run` 寫回節點。
    struct SolvedPath: Hashable, Sendable {
      let steps: [PathStep]
      let grams: [Yukuaki.GramInPath]
      let score: Double

      var text: String { grams.joinedSentence }
    }

    /// 求解最佳路徑（可帶入節點候選索引之快取）。
    /// - Parameters:
    ///   - segments: 節點格。會被就地寫回。
    ///   - keyCount: 讀音總數。
    ///   - cache: 節點候選索引之快取（以節點讀音陣列為鍵）。
    /// - Returns: 最佳路徑與其總分。無解時回傳空路徑與 0。
    static func run(
      segments: inout [Int: Yukuaki.Segment],
      keyCount: Int,
      keys: [Yukuaki.PossibleKey]?,
      cache: inout [QueryKey: NodePlan]
    )
      -> (path: [Yukuaki.GramInPath], score: Double) {
      let paths = findPaths(
        segments: segments,
        keyCount: keyCount,
        keys: keys,
        cache: &cache,
        limit: 1
      )
      guard let best = paths.first else { return ([], 0) }
      for step in best.steps {
        segments[step.position]?[step.segLength]?.adopt(gramIndex: Int(step.gramOrder))
      }
      return (best.grams, best.score)
    }

    /// 求解至多 `limit` 條互異的完整路徑，不寫回任何節點狀態。
    static func findPaths(
      segments: [Int: Yukuaki.Segment],
      keyCount: Int,
      keys: [Yukuaki.PossibleKey]?,
      cache: inout [QueryKey: NodePlan],
      limit: Int
    )
      -> [SolvedPath] {
      guard limit > 0, !segments.isEmpty, keyCount > 0 else { return [] }
      let width = max(1, limit)

      // 先替每個節點取得（或補編）候選索引，同時收集「會被當作前文引用」的詞值。
      // 只有這些詞值才可能影響之後的估值；其餘詞值即使被記進狀態，也永遠命不中任何
      // n-gram，對未來等價於「沒有前文」。這讓「沒有 n-gram 資料」的普通句子永遠
      // 只有一個狀態（與 P324 之前的 1D DP 完全等價），真的有 n-gram 資料時才會分裂。
      var relevantTokens = Set<ContextToken>()
      var plans = [[Int: NodePlan]](repeating: [:], count: keyCount + 1)
      var unigramPlans = [[Int: [ContextEntry]]](repeating: [:], count: keyCount + 1)
      for (position, segment) in segments where position <= keyCount {
        for (segLength, node) in segment {
          let queryKey: QueryKey? = keys.flatMap { keys in
            let upperbound = position + segLength
            guard position >= 0, upperbound <= keys.count else { return nil }
            return QueryKey(keys: keys[position ..< upperbound])
          }
          let plan: NodePlan
          if let queryKey, let cached = cache[queryKey] {
            plan = cached
          } else {
            let built = buildPlan(for: node)
            if let queryKey { cache[queryKey] = built }
            plan = built
          }
          plans[position][segLength] = plan
          if !plan.contextTokens.isEmpty { relevantTokens.formUnion(plan.contextTokens) }
        }
      }
      if cache.count > 1_024 { cache.removeAll(keepingCapacity: true) }

      // 第二遍只走單元圖：文脈表至此已齊，故可以按「該詞值是否會被之後的 n-gram 引用」
      // 取捨。單元圖為數不多，這一步與節點元圖總量脫鉤。
      for position in plans.indices {
        for segLength in plans[position].keys {
          guard let plan = plans[position][segLength], plan.hasUnigram else { continue }
          var bestRelevant = [String: (order: Int32, current: String, score: Double)]()
          var bestIrrelevant: (order: Int32, current: String, score: Double)?
          for ref in plan.unigramRefs {
            if relevantTokens.contains(ContextToken(ref.current)) {
              if let existing = bestRelevant[ref.current], existing.score >= ref.probability { continue }
              bestRelevant[ref.current] = (ref.order, ref.current, ref.probability)
            } else if ref.probability > (bestIrrelevant?.score ?? -.infinity) {
              bestIrrelevant = (ref.order, ref.current, ref.probability)
            }
          }
          var unigrams = bestRelevant.values
            .sorted { $0.current < $1.current }
            .map { ContextEntry(order: $0.order, score: $0.score) }
          if let bestIrrelevant {
            unigrams.append(ContextEntry(order: bestIrrelevant.order, score: bestIrrelevant.score))
          }
          unigramPlans[position][segLength] = unigrams
        }
      }

      var states = [State]()
      var layers = [[Int]](repeating: [], count: keyCount + 1)
      var buckets = [[Ctxt: [Int]]](repeating: [:], count: keyCount + 1)

      states.append(.init(
        position: 0,
        previous: nil,
        anterior: nil,
        score: 0,
        parentID: -1,
        gram: nil,
        gramOrder: 0,
        isExplicit: false,
        segLength: 0
      ))
      layers[0].append(0)
      buckets[0][Ctxt(previous: nil, anterior: nil)] = [0]

      /// 分數高者先；同分按狀態 ID（即插入序）先者先。
      func ordered(_ lhs: Int, _ rhs: Int) -> Bool {
        if states[lhs].score != states[rhs].score { return states[lhs].score > states[rhs].score }
        return lhs < rhs
      }

      /// 把一筆候選接到 `parentID` 之後；同一 (位置, 前文) 保留至多 `width` 條。
      /// 桶未滿時追加；桶已滿時只有嚴格更高分才就地替換最差的一條，同分首見者勝。
      func expand(
        order: Int32,
        score: Double,
        parentID: Int,
        segLength: Int,
        nextStart: Int,
        isExplicit: Bool,
        node: Yukuaki.Node
      ) {
        let parent = states[parentID]
        let gram = node.grams[Int(order)]
        let candidateScore = parent.score + score
        let currentToken = ContextToken(gram.current)
        let ctxt = Ctxt(
          previous: relevantTokens.contains(currentToken) ? currentToken : nil,
          anterior: parent.previous
        )
        let candidate = State(
          position: nextStart - segLength,
          previous: ctxt.previous,
          anterior: ctxt.anterior,
          score: candidateScore,
          parentID: parentID,
          gram: gram,
          gramOrder: order,
          isExplicit: isExplicit,
          segLength: segLength
        )
        var bucket = buckets[nextStart][ctxt] ?? []
        if bucket.count < width {
          let newID = states.count
          states.append(candidate)
          layers[nextStart].append(newID)
          bucket.append(newID)
          bucket.sort(by: ordered)
          buckets[nextStart][ctxt] = bucket
          return
        }
        guard let worstID = bucket.last, candidateScore > states[worstID].score else { return }
        states[worstID] = candidate
        bucket.sort(by: ordered)
        buckets[nextStart][ctxt] = bucket
      }

      for currentStart in 0 ..< keyCount {
        guard !layers[currentStart].isEmpty else { continue }
        guard let segment = segments[currentStart], !segment.isEmpty else { continue }
        let lengths = segment.keys.sorted()
        for stateID in layers[currentStart] {
          let state = states[stateID]
          for segLength in lengths {
            let nextStart = currentStart + segLength
            guard segLength > 0, nextStart <= keyCount,
                  let plan = plans[currentStart][segLength],
                  let node = segment[segLength]
            else { continue }
            let isExplicit = node.isExplicitlyOverridden
            // `currentGramIndex` 於正常路徑恆在界內；此處仍先驗一次，免得任何未來的
            // 狀態改動把它弄成越界索引（`grams[order]` 會直接崩潰）。
            let currentOrder: Int32? = node.grams.indices.contains(node.currentGramIndex)
              ? Int32(node.currentGramIndex) : nil
            switch node.currentOverrideType {
            case .withSpecified:
              // 舊制：取不到 `currentGram` 時退回 `topUnigramGram`；兩者皆無即無候選。
              guard let order = currentOrder ?? plan.topUnigramOrder else { continue }
              expand(
                order: order,
                score: node.overridingScore,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
              continue
            case .withTopGramScore:
              // 舊制：取不到 `currentGram` 時退回元圖陣列之首條，分數取單元圖基線。
              let order = currentOrder ?? 0
              let fallback = plan.unigramBaseline ?? node.grams[Int(order)].probability
              expand(
                order: order,
                score: fallback,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
              continue
            case nil:
              break
            }
            let matched = Self.contextualCandidates(
              of: plan,
              ctxt: Ctxt(previous: state.previous, anterior: state.anterior)
            )
            if matched.isEmpty, !plan.hasUnigram {
              if let fallbackOrder = plan.fallbackOrder {
                expand(
                  order: fallbackOrder,
                  score: node.grams[Int(fallbackOrder)].probability,
                  parentID: stateID,
                  segLength: segLength,
                  nextStart: nextStart,
                  isExplicit: isExplicit,
                  node: node
                )
              }
              continue
            }
            for entry in matched {
              expand(
                order: entry.order,
                score: entry.score,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
            }
            for entry in unigramPlans[currentStart][segLength] ?? [] {
              expand(
                order: entry.order,
                score: entry.score,
                parentID: stateID,
                segLength: segLength,
                nextStart: nextStart,
                isExplicit: isExplicit,
                node: node
              )
            }
          }
        }
      }

      // 終點可能有多條；按分數與插入序排序，再按 text 去重，取前 limit 條。
      let terminalIDs = layers[keyCount].sorted(by: ordered)
      var result = [SolvedPath]()
      var seenTexts = Set<String>()
      for stateID in terminalIDs {
        var steps = [PathStep]()
        var grams = [Yukuaki.GramInPath]()
        var cursor = stateID
        while cursor >= 0 {
          let state = states[cursor]
          if let gram = state.gram {
            steps.append(.init(
              position: state.position, segLength: state.segLength, gramOrder: state.gramOrder
            ))
            grams.append(.init(gram: gram, isExplicit: state.isExplicit))
          }
          cursor = state.parentID
        }
        let candidate = SolvedPath(
          steps: Array(steps.reversed()),
          grams: Array(grams.reversed()),
          score: states[stateID].score
        )
        guard seenTexts.insert(candidate.text).inserted else { continue }
        result.append(candidate)
        if result.count == width { break }
      }
      return result
    }

    /// 由 base 路徑產生局部鄰近候選：同節點替代單元圖、多字詞拆分、跨幅節整併。
    ///
    /// 與 Homa 的重排候選擴充同構：三類候選各分預算，於各位置之間輪流取用，
    /// 避免句首眾多同音字吃光配額而令句尾替代字或整併切段永遠進不了候選池。
    static func localNeighborPaths(
      around base: SolvedPath,
      segments: [Int: Yukuaki.Segment],
      keyCount: Int,
      budget: Int
    )
      -> [SolvedPath] {
      guard budget > 0, base.steps.count == base.grams.count, !base.steps.isEmpty else {
        return []
      }
      var neighbors = [SolvedPath]()
      var seen = Set<String>([base.text])
      let baseSteps = base.steps
      let baseGrams = base.grams

      func validated(_ steps: [PathStep], _ grams: [Yukuaki.GramInPath]) -> SolvedPath? {
        guard steps.count == grams.count, !steps.isEmpty else { return nil }
        var expectedStart = 0
        var total = 0.0
        var previous: String?
        var anterior: String?
        for (step, gramInPath) in zip(steps, grams) {
          guard step.position == expectedStart,
                step.segLength > 0,
                step.position + step.segLength <= keyCount,
                let node = segments[step.position]?[step.segLength],
                node.currentOverrideType == nil,
                !node.isExplicitlyOverridden,
                node.grams.indices.contains(Int(step.gramOrder))
          else { return nil }
          let gram = node.grams[Int(step.gramOrder)]
          guard gram.current == gramInPath.value, gram.keyArray == gramInPath.keyArray else {
            return nil
          }
          if gram.isUnigram {
            total += gram.probability
          } else {
            let baseline = node.unigramScore
            guard gram.probability > baseline else { return nil }
            if gram.hasWildcardPrevious {
              if let requiredAnterior = gram.anterior, !requiredAnterior.isEmpty,
                 anterior != requiredAnterior { return nil }
            } else {
              guard let previous, !previous.isEmpty, gram.previous == previous else {
                return nil
              }
              if let requiredAnterior = gram.anterior, !requiredAnterior.isEmpty,
                 anterior != requiredAnterior { return nil }
            }
            total += gram.weightedScore(against: baseline)
          }
          expectedStart += step.segLength
          anterior = previous
          previous = gram.current
        }
        guard expectedStart == keyCount, total.isFinite else { return nil }
        return SolvedPath(steps: steps, grams: grams, score: total)
      }

      func consider(_ steps: [PathStep], _ grams: [Yukuaki.GramInPath]) {
        guard neighbors.count < budget,
              let candidate = validated(steps, grams),
              seen.insert(candidate.text).inserted
        else { return }
        neighbors.append(candidate)
      }

      func unigramOrders(of node: Yukuaki.Node) -> [Int] {
        node.grams.indices
          .filter { node.grams[$0].isUnigram }
          .sorted {
            let lhs = node.grams[$0].probability
            let rhs = node.grams[$1].probability
            if lhs != rhs { return lhs > rhs }
            return $0 < $1
          }
      }

      let splitBudget = max(1, budget / 4)
      let substitutionBudget = max(1, budget / 4)
      let comboBudget = max(1, budget / 4)
      let mergeBudget = max(1, budget - splitBudget - substitutionBudget - comboBudget)

      // 多字詞拆分：每格保留多條 unigram 選項，各 step 輪流取用。
      var splitQueues = [[([PathStep], [Yukuaki.GramInPath])]]()
      for (index, step) in baseSteps.enumerated() where step.segLength > 1 {
        var options = [[(order: Int, gram: Yukuaki.Gram)]]()
        var possible = true
        for position in step.position ..< (step.position + step.segLength) {
          guard let node = segments[position]?[1] else {
            possible = false
            break
          }
          let orders = unigramOrders(of: node)
          guard !orders.isEmpty else {
            possible = false
            break
          }
          options.append(orders.prefix(6).map { (order: $0, gram: node.grams[$0]) })
        }
        guard possible else { continue }
        let best = options.map { $0[0] }
        func replacement(_ choices: [(order: Int, gram: Yukuaki.Gram)]) -> (
          [PathStep], [Yukuaki.GramInPath]
        ) {
          let replacementSteps = choices.enumerated().map { offset, choice in
            PathStep(
              position: step.position + offset,
              segLength: 1,
              gramOrder: Int32(choice.order)
            )
          }
          let replacementGrams = choices.map { choice in
            Yukuaki.GramInPath(gram: choice.gram, isExplicit: false)
          }
          return (
            Array(baseSteps[..<index]) + replacementSteps + Array(baseSteps[(index + 1)...]),
            Array(baseGrams[..<index]) + replacementGrams + Array(baseGrams[(index + 1)...])
          )
        }
        var queue = [(steps: [PathStep], grams: [Yukuaki.GramInPath])]()
        queue.append(replacement(best))
        for offset in options.indices {
          for alternative in options[offset].dropFirst() {
            var choices = best
            choices[offset] = alternative
            queue.append(replacement(choices))
          }
        }
        splitQueues.append(queue)
      }
      if !splitQueues.isEmpty {
        var cursors = [Int](repeating: 0, count: splitQueues.count)
        var accepted = 0
        var progressed = true
        while progressed, accepted < splitBudget, neighbors.count < budget {
          progressed = false
          for queueIndex in splitQueues.indices where accepted < splitBudget {
            guard cursors[queueIndex] < splitQueues[queueIndex].count else { continue }
            let item = splitQueues[queueIndex][cursors[queueIndex]]
            cursors[queueIndex] += 1
            progressed = true
            let before = neighbors.count
            consider(item.0, item.1)
            if neighbors.count > before { accepted += 1 }
          }
        }
      }

      func contextMatches(
        _ gram: Yukuaki.Gram,
        previous: String?,
        anterior: String?
      )
        -> Bool {
        if gram.hasWildcardPrevious {
          guard let requiredAnterior = gram.anterior, !requiredAnterior.isEmpty
          else { return true }
          return anterior == requiredAnterior
        }
        guard let previous, !previous.isEmpty, gram.previous == previous else { return false }
        if let requiredAnterior = gram.anterior, !requiredAnterior.isEmpty {
          return anterior == requiredAnterior
        }
        return true
      }

      // 同節點其他單元圖與語境／POM 元圖：各位置輪流取用；語境詞優先。
      var substitutionQueues = [[([PathStep], [Yukuaki.GramInPath])]]()
      var comboSeeds = [(index: Int, order: Int, gram: Yukuaki.Gram)]()
      var previousValue: String?
      var anteriorValue: String?
      for (index, step) in baseSteps.enumerated() {
        defer {
          anteriorValue = previousValue
          previousValue = baseGrams[index].value
        }
        guard let node = segments[step.position]?[step.segLength] else { continue }
        var choices = [(order: Int, gram: Yukuaki.Gram)]()
        for order in node.grams.indices where !node.grams[order].isUnigram {
          guard order != Int(step.gramOrder) else { continue }
          let gram = node.grams[order]
          guard gram.probability > node.unigramScore,
                contextMatches(gram, previous: previousValue, anterior: anteriorValue)
          else { continue }
          choices.append((order, gram))
        }
        choices.append(
          contentsOf: unigramOrders(of: node)
            .filter { $0 != Int(step.gramOrder) }
            .map { ($0, node.grams[$0]) }
        )
        var queue = [([PathStep], [Yukuaki.GramInPath])]()
        for choice in choices {
          var steps = baseSteps
          var grams = baseGrams
          steps[index] = .init(
            position: step.position, segLength: step.segLength, gramOrder: Int32(choice.order)
          )
          grams[index] = .init(gram: choice.gram, isExplicit: false)
          queue.append((steps, grams))
        }
        if !queue.isEmpty {
          substitutionQueues.append(queue)
          if let first = choices.first {
            comboSeeds.append((index: index, order: first.order, gram: first.gram))
          }
        }
      }
      if !substitutionQueues.isEmpty {
        var cursors = [Int](repeating: 0, count: substitutionQueues.count)
        var accepted = 0
        var progressed = true
        while progressed, accepted < substitutionBudget, neighbors.count < budget {
          progressed = false
          for queueIndex in substitutionQueues.indices where accepted < substitutionBudget {
            guard cursors[queueIndex] < substitutionQueues[queueIndex].count else { continue }
            let item = substitutionQueues[queueIndex][cursors[queueIndex]]
            cursors[queueIndex] += 1
            progressed = true
            let before = neighbors.count
            consider(item.0, item.1)
            if neighbors.count > before { accepted += 1 }
          }
        }
      }

      // 兩位置同時替換：取各位置首選替代（語境詞優先）兩兩配對。
      if comboSeeds.count >= 2 {
        let seeds = comboSeeds
          .sorted {
            if $0.gram.probability != $1.gram.probability {
              return $0.gram.probability > $1.gram.probability
            }
            return $0.index < $1.index
          }
          .prefix(8)
        let seedArray = Array(seeds)
        var accepted = 0
        outer: for i in seedArray.indices {
          for j in seedArray.indices where j > i {
            var steps = baseSteps
            var grams = baseGrams
            for seed in [seedArray[i], seedArray[j]] {
              guard steps.indices.contains(seed.index) else { continue }
              let step = baseSteps[seed.index]
              steps[seed.index] = .init(
                position: step.position, segLength: step.segLength, gramOrder: Int32(seed.order)
              )
              grams[seed.index] = .init(gram: seed.gram, isExplicit: false)
            }
            let before = neighbors.count
            consider(steps, grams)
            if neighbors.count > before {
              accepted += 1
              if accepted >= comboBudget || neighbors.count >= budget { break outer }
            }
          }
        }
      }

      // 以基準路徑的 step 邊界為界，將連續若干 step 換成同一座標上的一個節點（整併／替代切段）。
      var mergeQueues = [[([PathStep], [Yukuaki.GramInPath])]]()
      for startIndex in baseSteps.indices {
        let startPosition = baseSteps[startIndex].position
        guard let segment = segments[startPosition] else { continue }
        var queue = [([PathStep], [Yukuaki.GramInPath])]()
        for segLength in segment.keys.sorted() {
          guard let node = segment[segLength] else { continue }
          let endPosition = startPosition + segLength
          guard endPosition <= keyCount else { continue }
          let endIndex: Int
          if let found = baseSteps.firstIndex(where: { $0.position == endPosition }) {
            endIndex = found
          } else if endPosition == keyCount {
            endIndex = baseSteps.count
          } else {
            continue
          }
          guard endIndex > startIndex else { continue }
          let prefixSteps = Array(baseSteps[..<startIndex])
          let suffixSteps = Array(baseSteps[endIndex...])
          let prefixGrams = Array(baseGrams[..<startIndex])
          let suffixGrams = Array(baseGrams[endIndex...])
          for order in unigramOrders(of: node) {
            if endIndex == startIndex + 1, order == Int(baseSteps[startIndex].gramOrder),
               segLength == baseSteps[startIndex].segLength { continue }
            let steps = prefixSteps + [
              PathStep(position: startPosition, segLength: segLength, gramOrder: Int32(order)),
            ] + suffixSteps
            let grams = prefixGrams + [
              Yukuaki.GramInPath(gram: node.grams[order], isExplicit: false),
            ] + suffixGrams
            queue.append((steps, grams))
          }
        }
        if !queue.isEmpty { mergeQueues.append(queue) }
      }
      if !mergeQueues.isEmpty {
        var cursors = [Int](repeating: 0, count: mergeQueues.count)
        var accepted = 0
        var progressed = true
        while progressed, accepted < mergeBudget, neighbors.count < budget {
          progressed = false
          for queueIndex in mergeQueues.indices where accepted < mergeBudget {
            guard cursors[queueIndex] < mergeQueues[queueIndex].count else { continue }
            let item = mergeQueues[queueIndex][cursors[queueIndex]]
            cursors[queueIndex] += 1
            progressed = true
            let before = neighbors.count
            consider(item.0, item.1)
            if neighbors.count > before { accepted += 1 }
          }
        }
      }

      return neighbors
    }

    /// 替節點編一份候選索引。只掃一遍元圖陣列。
    ///
    /// 候選的取捨（皆為精確規則，不是 beam）：
    /// - 每個「會被之後的 n-gram 引用到的詞值」各留一條假設（同詞值取機率最高的那條）。
    /// - 其餘單元圖對未來而言彼此等價（都不會命中任何 n-gram），只留機率最高者。
    /// - 命中前文的雙元／三元圖只要原始分數高過該節點的單元圖基底，就是候選
    ///   （沿用 P324 既有的「加成須高於基底」門檻，避免低分的 junk n-gram 反客為主）；
    ///   其計分則按鏈長計次（`Gram.weightedScore(against:)`，P326 計分模型）：
    ///   雙元圖的增益算一次（與舊行為相同）、三元圖算兩次。
    /// - 整個節點連一條單元圖都沒有時，退回排序後的第一條元圖，與
    ///   `Yukuaki.Node.evaluate` 的無前文分支一致。
    static func buildPlan(for node: Yukuaki.Node) -> NodePlan {
      guard !node.grams.isEmpty else {
        return NodePlan(
          fallbackOrder: nil,
          topUnigramOrder: nil,
          unigramBaseline: nil,
          unigramRefs: [],
          hasUnigram: false
        )
      }
      let baseline = node.topUnigramGram?.probability
      let baselineScore = baseline ?? -.infinity
      var topUnigramOrder: Int32?
      var unigramRefs = [UnigramRef]()
      var hasUnigram = false
      var bigrams = [ContextToken: [ContextEntry]]()
      var trigrams = [Ctxt: [ContextEntry]]()
      var wildcardAny = [ContextEntry]()
      var wildcardByAnterior = [ContextToken: [ContextEntry]]()
      var contextTokens = Set<ContextToken>()
      for (order, gram) in node.grams.enumerated() {
        guard gram.isUnigram else {
          // 前文兩格都得先進文脈表——即使這條元圖最後因分數過低而不成為候選：
          // 「某詞值是否被當成前文引用過」是節點層級的性質，與該條之分數無關。
          // 空字串一律視同 nil：舊制之 `contextValues` 與候選比對都把它當成「沒有這一格」。
          let anteriorToken = gram.anterior.flatMap { $0.isEmpty ? nil : ContextToken($0) }
          if let anteriorToken { contextTokens.insert(anteriorToken) }
          let previousToken: ContextToken?
          if gram.hasWildcardPrevious {
            // 缺口列：`previous` 是萬用符，不進文脈表。
            previousToken = nil
          } else if let previous = gram.previous, !previous.isEmpty {
            let token = ContextToken(previous)
            contextTokens.insert(token)
            previousToken = token
          } else {
            // 沒有前驗詞可匹配者，在任何狀態下都不會入選。
            continue
          }
          guard gram.probability > baselineScore else { continue }
          let entry = ContextEntry(
            order: Int32(order),
            score: gram.weightedScore(against: baselineScore)
          )
          switch (previousToken, anteriorToken) {
          case (nil, nil):
            wildcardAny.append(entry)
          case (nil, let anteriorToken?):
            wildcardByAnterior[anteriorToken, default: []].append(entry)
          case (let previousToken?, nil):
            bigrams[previousToken, default: []].append(entry)
          case let (previousToken?, anteriorToken?):
            trigrams[Ctxt(previous: previousToken, anterior: anteriorToken), default: []].append(entry)
          }
          continue
        }
        if topUnigramOrder == nil { topUnigramOrder = Int32(order) }
        hasUnigram = true
        unigramRefs.append(
          UnigramRef(order: Int32(order), current: gram.current, probability: gram.probability)
        )
      }
      let plan = NodePlan(
        fallbackOrder: hasUnigram ? nil : 0,
        topUnigramOrder: topUnigramOrder,
        unigramBaseline: baseline,
        unigramRefs: unigramRefs,
        hasUnigram: hasUnigram
      )
      plan.bigrams = bigrams
      plan.trigrams = trigrams
      plan.wildcardAny = wildcardAny
      plan.wildcardByAnterior = wildcardByAnterior
      plan.contextTokens = contextTokens
      return plan
    }

    /// 取出某一狀態在此節點下命中的帶前文候選，並按元圖在節點陣列內的次序合流。
    ///
    /// 四路來源（皆已按原陣列次序排列）：雙元圖、三元圖、兩類缺口列。
    /// 之所以把雙元圖獨立於三元圖之外：`anterior == nil` 在原始判準裡是「不限前前驗詞」，
    /// 不是「前前驗詞必須為空」——兩者混用會讓雙元圖在更長的前文鏈下整批失配。
    @inline(__always)
    static func contextualCandidates(of plan: NodePlan, ctxt: Ctxt) -> [ContextEntry] {
      var sources = [[ContextEntry]]()
      if let previous = ctxt.previous, let entries = plan.bigrams[previous] { sources.append(entries) }
      if let entries = plan.trigrams[ctxt] { sources.append(entries) }
      if !plan.wildcardAny.isEmpty { sources.append(plan.wildcardAny) }
      if let anterior = ctxt.anterior, let entries = plan.wildcardByAnterior[anterior] {
        sources.append(entries)
      }
      switch sources.count {
      case 0:
        return []
      case 1:
        return sources[0]
      default:
        var merged = sources[0]
        for index in 1 ..< sources.count {
          merged.append(contentsOf: sources[index])
        }
        merged.sort { $0.order < $1.order }
        return merged
      }
    }
  }
}

extension Yukuaki.Assembler {
  /// 重新求解一次最佳路徑，並把結果寫進組態。
  @discardableResult
  public func assemble() -> [Yukuaki.GramInPath] {
    let outcome = assembleWithScore()
    config.assembledSentence = outcome.path
    return outcome.path
  }

  /// 求解最佳路徑與其總分。
  public func assembleWithScore() -> (path: [Yukuaki.GramInPath], score: Double) {
    let outcome = Yukuaki.PathFinder.run(
      segments: &segments,
      keyCount: keys.count,
      keys: keys,
      cache: &pathFinderPlanCache
    )
    return (outcome.path, outcome.score)
  }
}
