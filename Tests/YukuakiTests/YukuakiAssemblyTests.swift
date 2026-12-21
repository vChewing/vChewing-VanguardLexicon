// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Testing
@testable import Yukuaki

// MARK: - StubLexicon

/// 給測試用的最小辭典：只按讀音回傳詞條。
private struct StubLexicon {
  let grams: [Yukuaki.Gram]

  func querier(_ keys: [Yukuaki.PossibleKey]) -> [Yukuaki.Gram] {
    let wanted = keys.representativeKeys
    return grams.filter { $0.keyArray == wanted }
  }

  func checker(_ keys: [String]) -> Bool {
    grams.contains { $0.keyArray == keys }
  }

  func assembler(maxSegLength: Int = 10) -> Yukuaki.Assembler {
    Yukuaki.Assembler(
      gramQuerier: querier,
      gramAvailabilityChecker: checker,
      config: Yukuaki.Config(maxSegLength: maxSegLength)
    )
  }
}

private func unigram(_ key: String, _ value: String, _ probability: Double) -> Yukuaki.Gram {
  Yukuaki.Gram(keyArray: [key], current: value, probability: probability)
}

private func multiGram(
  _ keys: [String],
  _ value: String,
  _ probability: Double,
  previous: String? = nil,
  anterior: String? = nil
)
  -> Yukuaki.Gram {
  Yukuaki.Gram(
    keyArray: keys,
    current: value,
    previous: previous,
    anterior: anterior,
    probability: probability
  )
}

// MARK: - YukuakiAssemblyTests

@Suite("Yukuaki：組句")
struct YukuakiAssemblyTests {
  @Test("單字詞時取分數最高的 unigram")
  func picksHighestUnigram() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    #expect(assembler.assembledText == "八八")
    #expect(abs(assembler.assembleWithScore().score - -6) < 1e-9)
  }

  @Test("多音節詞條會勝過逐字組句")
  func prefersMultiSyllableWord() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄉㄧㄢˋ", "電", -3),
      unigram("ㄋㄠˇ", "腦", -3),
      multiGram(["ㄉㄧㄢˋ", "ㄋㄠˇ"], "電腦", -5),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄉㄧㄢˋ", "ㄋㄠˇ"])
    #expect(assembler.assembledText == "電腦")
    #expect(assembler.assembledSentence.count == 1)
  }

  @Test("bigram 分數高於 unigram 基底時會改變組句")
  func bigramFlipsResult() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "八"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    #expect(assembler.assembledText == "八巴")
    #expect(abs(assembler.assembleWithScore().score - -5) < 1e-9)
  }

  @Test("同分時 trigram 優先於 bigram")
  func trigramWinsOnTie() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "八"),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "巴", anterior: "八"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ", "ㄅㄚ"])
    let path = assembler.assembledSentence
    #expect(path.count == 3)
    #expect(path[2].gram.isTrigram)
  }

  @Test("覆寫成 withSpecified 時直接採用覆寫分數")
  func explicitOverrideWins() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ"])
    let node = Yukuaki.Node(
      keyArray4Query: ["ㄅㄚ"],
      grams: [unigram("ㄅㄚ", "八", -3), unigram("ㄅㄚ", "巴", -5)]
    )
    var overridden = node
    try overridden.select(
      keyArray: ["ㄅㄚ"],
      value: "巴",
      previous: nil,
      anterior: nil,
      type: .withSpecified
    )
    #expect(overridden.evaluate(previous: nil).score == Yukuaki.Node.defaultOverridingScore)
    #expect(overridden.evaluate(previous: nil).gram?.current == "巴")
    #expect(assembler.assembledText == "八")
  }

  @Test("查無詞條的讀音會拋錯")
  func missingKeyThrows() {
    let lexicon = StubLexicon(grams: [unigram("ㄅㄚ", "八", -3)])
    let assembler = lexicon.assembler()
    #expect(throws: Yukuaki.Exception.self) {
      try assembler.insertKeys(["ㄅㄚ", "ㄅㄛ"])
    }
  }

  @Test("空讀音鏈會拋錯")
  func emptyChainThrows() {
    let lexicon = StubLexicon(grams: [unigram("ㄅㄚ", "八", -3)])
    let assembler = lexicon.assembler()
    #expect(throws: Yukuaki.Exception.self) {
      try assembler.insertKeys([String]())
    }
  }

  @Test("同分同音詞條維持供給端次序，與 Homa 之穩定排序一致")
  func equalScoreGramsPreserveProviderOrder() throws {
    let firstLa = StubLexicon(grams: [
      unigram("ㄌㄚ", "拉", -5.169),
      unigram("ㄌㄚ", "啦", -5.169),
    ]).assembler()
    try firstLa.insertKeys(["ㄌㄚ"])
    #expect(firstLa.assembledText == "拉")

    let firstLaParticle = StubLexicon(grams: [
      unigram("ㄌㄚ", "啦", -5.169),
      unigram("ㄌㄚ", "拉", -5.169),
    ]).assembler()
    try firstLaParticle.insertKeys(["ㄌㄚ"])
    #expect(firstLaParticle.assembledText == "啦")
  }

  @Test("topPaths 保留同節點多個無關單元圖（K-best 與 Homa 一致）")
  func topPathsKeepsMultipleIrrelevantUnigrams() throws {
    let chars = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
    let lexicon = StubLexicon(grams: chars.enumerated().map { index, char in
      unigram("ㄅㄚ", char, -Double(index + 1))
    })
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ"])
    let paths = assembler.topPaths(limit: 8)
    #expect(paths.first?.text == "甲")
    #expect(paths.map(\.text) == Array(chars.prefix(8)))
  }

  @Test("topPaths 會給出多條候選路徑")
  func topPathsReturnsAlternatives() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    let paths = assembler.topPaths(limit: 5)
    #expect(!paths.isEmpty)
    #expect(paths.first?.text == "八八")
    #expect(paths.allSatisfy { $0.keyArray == ["ㄅㄚ", "ㄅㄚ"] })
  }

  @Test("topPaths 第一條與 assemble 逐字、逐分相同")
  func topPathsFirstMatchesAssemble() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "八"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    let assembled = assembler.assembleWithScore()
    let paths = assembler.topPaths(limit: 8)
    #expect(paths.first?.text == assembled.path.joinedSentence)
    #expect(paths.first?.score == assembled.score)
    #expect(Set(paths.map(\.text)).count == paths.count)
    let single = assembler.topPaths(limit: 1)
    #expect(single.count == 1)
    #expect(single.first?.text == assembled.path.joinedSentence)
    #expect(single.first?.score == assembled.score)
  }

  @Test("topPaths 的局部候選不會被句首同音字塞滿")
  func topPathsCoversLateMerge() throws {
    let keys = [
      "ㄅㄚ", "ㄆㄚ", "ㄇㄚ", "ㄈㄚ", "ㄉㄚ", "ㄊㄚ", "ㄋㄚ", "ㄌㄚ", "ㄍㄚ", "ㄎㄚ",
      "ㄏㄚ", "ㄐㄧ", "ㄑㄧ", "ㄒㄧ", "ㄓ", "ㄔ", "ㄕ", "ㄖ", "ㄗ", "ㄘ",
    ]
    var grams = [Yukuaki.Gram]()
    var baselineChars = [String]()
    for (index, key) in keys.enumerated() {
      for order in 0 ..< 10 {
        let scalar = Unicode.Scalar(0x4E00 + index * 20 + order)!
        let char = String(Character(scalar))
        if order == 0 { baselineChars.append(char) }
        grams.append(unigram(key, char, -Double(order + 1)))
      }
    }
    let mergeChar = String(Character(Unicode.Scalar(0x5FFF)!))
    grams.append(multiGram([keys[18], keys[19]], mergeChar, -2.5))
    let assembler = StubLexicon(grams: grams).assembler()
    try assembler.insertKeys(keys)
    let paths = assembler.topPaths(limit: 16)
    #expect(paths.first?.text == baselineChars.joined())
    #expect(paths.contains { $0.text == baselineChars.dropLast(2).joined() + mergeChar })
  }

  @Test("topPaths 的跨位置與切段配額保留低分但不同位置／切段的候選")
  func topPathsKeepsDiversePositionsAndSegmentations() throws {
    let keys = ["ㄓ", "ㄒㄧㄣ", "ㄏㄠˇ", "ㄉㄜ˙"]
    var grams = [Yukuaki.Gram]()
    var baselineChars = [String]()
    for (index, key) in keys.enumerated() {
      let scalar = Unicode.Scalar(0x4E00 + index * 40)!
      let char = String(Character(scalar))
      baselineChars.append(char)
      grams.append(unigram(key, char, -1))
    }
    for order in 0 ..< 20 {
      let scalar = Unicode.Scalar(0x5000 + order)!
      grams.append(unigram(keys[0], String(Character(scalar)), -1.05 - Double(order) * 0.01))
    }
    let lastAlt = String(Character(Unicode.Scalar(0x5F00)!))
    grams.append(unigram(keys[3], lastAlt, -5.0))
    let assembler = StubLexicon(grams: grams).assembler()
    try assembler.insertKeys(keys)
    let paths = assembler.topPaths(limit: 16)
    #expect(paths.contains { $0.text == baselineChars.dropLast().joined() + lastAlt })

    var mergeGrams = [Yukuaki.Gram]()
    for (index, key) in keys.prefix(3).enumerated() {
      let scalar = Unicode.Scalar(0x6000 + index)!
      mergeGrams.append(unigram(key, String(Character(scalar)), -1))
    }
    for order in 0 ..< 10 {
      let scalar = Unicode.Scalar(0x6100 + order)!
      mergeGrams.append(multiGram(
        [keys[0], keys[1]], String(Character(scalar)), -2.1 - Double(order) * 0.05
      ))
    }
    let fullWord = String(Character(Unicode.Scalar(0x6200)!))
    mergeGrams.append(multiGram([keys[0], keys[1], keys[2]], fullWord, -10))
    let mergeAssembler = StubLexicon(grams: mergeGrams).assembler()
    try mergeAssembler.insertKeys(Array(keys.prefix(3)))
    let mergePaths = mergeAssembler.topPaths(limit: 16)
    #expect(mergePaths.contains { $0.text == fullWord && $0.grams.count == 1 })
  }

  @Test("topPaths 的局部候選含兩位置組合與語境元圖")
  func topPathsIncludesTwoPositionAndContextualCandidates() throws {
    let comboGrams = [
      unigram("ㄐㄧㄚˇ", "甲", -1), unigram("ㄧˇ", "乙", -1), unigram("ㄅㄧㄥˇ", "丙", -1),
      unigram("ㄐㄧㄚˇ", "加", -2), unigram("ㄧˇ", "以", -2), unigram("ㄅㄧㄥˇ", "秉", -2),
    ]
    let comboAssembler = StubLexicon(grams: comboGrams).assembler()
    try comboAssembler.insertKeys(["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
    let comboPaths = comboAssembler.topPaths(limit: 16)
    let baseline = try #require(comboPaths.first)
    let doubleChanged = comboPaths.contains { path in
      let diff = zip(path.text, baseline.text).filter { $0 != $1 }.count
      return diff == 2
    }
    #expect(doubleChanged)

    let contextualGrams = [
      unigram("ㄐㄧㄚˇ", "甲", -1),
      unigram("ㄧˇ", "乙", -1),
      unigram("ㄧˇ", "丙", -2),
      multiGram(["ㄧˇ"], "乙", -0.5, previous: "甲"),
      multiGram(["ㄧˇ"], "丙", -0.6, previous: "甲"),
    ]
    let contextualAssembler = StubLexicon(grams: contextualGrams).assembler()
    try contextualAssembler.insertKeys(["ㄐㄧㄚˇ", "ㄧˇ"])
    let contextualPaths = contextualAssembler.topPaths(limit: 8)
    #expect(contextualPaths.contains { $0.text == "甲丙" })
  }

  @Test("hasDictionaryPath 能分辨辭典路徑是否存在")
  func dictionaryPathPresence() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄉㄧㄢˋ", "電", -3),
      unigram("ㄋㄠˇ", "腦", -3),
      multiGram(["ㄉㄧㄢˋ", "ㄋㄠˇ"], "電腦", -5),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄉㄧㄢˋ", "ㄋㄠˇ"])
    #expect(assembler.hasDictionaryPath(matching: "電腦"))
    #expect(assembler.hasDictionaryPath(matching: "店腦") == false)
    #expect(assembler.hasDictionaryPath(matching: "電腦子") == false)
  }

  @Test("topPaths 不改動已定案的組句")
  func topPathsDoesNotMutateAssembledSentence() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    _ = assembler.assembleWithScore()
    let sentence = assembler.assembledSentence
    _ = assembler.topPaths(limit: 8)
    #expect(assembler.assembledSentence == sentence)
  }

  @Test("節點格的幅節長度上限會被 Cartesian 預算壓低")
  func cartesianBudgetShrinksSegLength() throws {
    let keys = (0 ..< 12).map { "ㄅ\($0)" }
    var grams = [Yukuaki.Gram]()
    for key in keys {
      grams.append(Yukuaki.Gram(keyArray: [key], current: "字", probability: -3))
    }
    let lexicon = StubLexicon(grams: grams)
    let assembler = lexicon.assembler(maxSegLength: 10)
    try assembler.insertKeys(keys)
    #expect(assembler.assembledText == String(repeating: "字", count: 12))
  }

  @Test("雙元圖在「前前驗詞在場」時仍須命中")
  func bigramSurvivesNonEmptyAnterior() throws {
    // `anterior == nil` 的語義是「不限前前驗詞」，不是「前前驗詞必須為空」。
    // 若把雙元圖與三元圖併成同一個 (previous, anterior) 桶，走到第三個詞時
    // 狀態的前前驗詞非空，雙元圖即整批失配（丙只能以 -9 的單元圖參賽）。
    let lexicon = StubLexicon(grams: [
      unigram("ㄐㄧㄚˇ", "甲", -1),
      unigram("ㄧˇ", "乙", -1),
      unigram("ㄅㄧㄥˇ", "丙", -9),
      unigram("ㄅㄧㄥˇ", "餅", -1),
      multiGram(["ㄅㄧㄥˇ"], "丙", -0.5, previous: "乙"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄐㄧㄚˇ", "ㄧˇ", "ㄅㄧㄥˇ"])
    #expect(assembler.assembledText == "甲乙丙")
  }

  @Test("逐鍵插入時，重複讀音節點不會誤用前一位置的前文過濾索引")
  func incrementalInsertKeepsPerNodePlanCache() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "八"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKey("ㄅㄚ")
    try assembler.insertKey("ㄅㄚ")
    let outcome = assembler.assembleWithScore()
    #expect(outcome.path.joinedSentence == "八巴")
    #expect(outcome.score == -5)
  }

  @Test("一次 insertKeys 的前文過濾與 Homa 同序")
  func singleShotInsertFiltersContextByTokenOrder() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "八"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    let outcome = assembler.assembleWithScore()
    #expect(outcome.path.joinedSentence == "八巴")
    #expect(outcome.score == -5)
  }

  @Test("候選索引快取不改變重複組句的結果")
  func repeatedAssemblyIsIdempotentWithPlanCache() throws {
    let lexicon = StubLexicon(grams: [
      unigram("ㄅㄚ", "八", -3),
      unigram("ㄅㄚ", "巴", -5),
      multiGram(["ㄅㄚ"], "巴", -2, previous: "八"),
    ])
    let assembler = lexicon.assembler()
    try assembler.insertKeys(["ㄅㄚ", "ㄅㄚ"])
    let first = assembler.assembleWithScore()
    let second = assembler.assembleWithScore()
    #expect(first.path.joinedSentence == second.path.joinedSentence)
    #expect(first.score == second.score)
  }
}
