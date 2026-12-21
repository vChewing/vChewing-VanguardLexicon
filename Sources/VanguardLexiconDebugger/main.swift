// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Yukuaki

// MARK: - DebuggerError

enum DebuggerError: Error, LocalizedError {
  case usage(String)
  case malformedTextMap(String)
  case textMapNotFound([String])

  // MARK: Internal

  var errorDescription: String? {
    switch self {
    case let .usage(message):
      return "參數錯誤：\(message)"
    case let .malformedTextMap(message):
      return "詞庫格式無法辨識：\(message)"
    case let .textMapNotFound(candidates):
      return "找不到詞庫檔案。已嘗試：\n" + candidates.map { "  - \($0)" }.joined(separator: "\n")
    }
  }
}

// MARK: - DebuggerOptions

struct DebuggerOptions {
  // MARK: Lifecycle

  init(arguments: [String]) throws {
    var index = 0
    while index < arguments.count {
      let argument = arguments[index]
      let (flag, inlineValue) = Self.split(argument)
      func nextValue() throws -> String {
        if let inlineValue { return inlineValue }
        index += 1
        guard index < arguments.count else {
          throw DebuggerError.usage("`\(flag)` 之後缺少參數值。")
        }
        return arguments[index]
      }
      switch flag {
      case "--readingChain", "-k":
        readingChains.append(try nextValue())
      case "--expected", "-e":
        expecteds.append(try nextValue())
      case "--textMap", "-d":
        self.textMapPath = try nextValue()
      case "--dumpKey":
        self.dumpKey = try nextValue()
      case "--lang":
        let raw = try nextValue()
        guard let parsed = parseLocaleTag(raw) else {
          throw DebuggerError.usage("`--lang` 只接受 `zh-Hant` 或 `zh-Hans`。")
        }
        self.locale = parsed
      case "--cns":
        self.isCNSEnabled = true
      case "--no-eten-dos":
        self.isETenDOSEnabled = false
      case "--separator":
        let raw = try nextValue()
        guard raw.count == 1, let character = raw.first else {
          throw DebuggerError.usage("`--separator` 只能是一個字元。")
        }
        self.separator = character
      case "--top", "-n":
        let raw = try nextValue()
        guard let value = Int(raw), value > 0 else {
          throw DebuggerError.usage("`--top` 需要正整數。")
        }
        self.topPathCount = value
      case "--maxChunkLength":
        let raw = try nextValue()
        guard let value = Int(raw), value > 0 else {
          throw DebuggerError.usage("`--maxChunkLength` 需要正整數。")
        }
        self.maxChunkLength = value
      case "--verify":
        self.verifyPath = try nextValue()
      case "--corpus":
        self.corpusPath = try nextValue()
      case "--limit":
        let raw = try nextValue()
        guard let value = Int(raw), value > 0 else {
          throw DebuggerError.usage("`--limit` 需要正整數。")
        }
        self.verifyLimit = value
      case "--cases":
        let raw = try nextValue()
        guard let value = Int(raw), value > 0 else {
          throw DebuggerError.usage("`--cases` 需要正整數。")
        }
        self.verifyCases = value
      case "--context":
        rerankContexts.append(try nextValue())
      case "--rerankJSON":
        self.rerankJSONPath = try nextValue()
      case "--rerankLimit":
        let raw = try nextValue()
        guard let value = Int(raw), (1 ... 256).contains(value) else {
          throw DebuggerError.usage("`--rerankLimit` 需為 1...256 之整數。")
        }
        self.rerankLimit = value
      case "--coverageReport":
        self.coverageReportPath = try nextValue()
      case "--json", "-j":
        self.wantsJSON = true
      case "--verbose", "-v":
        self.isVerbose = true
      case "--noAdvice":
        self.wantsAdvice = false
      case "--help", "-h":
        self.showsHelp = true
      default:
        throw DebuggerError.usage("未知的參數 `\(argument)`。使用 `--help` 查閱用法。")
      }
      index += 1
    }
    if rerankJSONPath != nil, verifyPath != nil {
      throw DebuggerError.usage("`--rerankJSON` 只支援 `--readingChain` 模式，不可與 `--verify` 並用。")
    }
    if rerankJSONPath != nil, dumpKey != nil {
      throw DebuggerError.usage("`--rerankJSON` 不可與 `--dumpKey` 並用。")
    }
    if !rerankContexts.isEmpty, rerankJSONPath == nil {
      throw DebuggerError.usage("`--context` 需與 `--rerankJSON` 並用（Yukuaki 組句本身不使用前文）。")
    }
    if rerankLimit != 16, rerankJSONPath == nil {
      throw DebuggerError.usage("`--rerankLimit` 需與 `--rerankJSON` 並用。")
    }
    if coverageReportPath != nil {
      guard rerankJSONPath != nil else {
        throw DebuggerError.usage("`--coverageReport` 需與 `--rerankJSON` 並用。")
      }
      guard !expecteds.isEmpty else {
        throw DebuggerError.usage("`--coverageReport` 需與 `--expected` 並用。")
      }
    }
    if !rerankContexts.isEmpty, readingChains.count != 1,
       rerankContexts.count != 1, rerankContexts.count != readingChains.count {
      throw DebuggerError.usage("`--context` 可給 1 次（全部案例共用）或與 `--readingChain` 同數（逐案配對）。")
    }
  }

  // MARK: Internal

  static let usage = """
  VanguardLexiconDebugger — 在給定讀音的前提下驗證組句結果、並逆推需要追補的 n-gram 詞條。

  用法：
    VanguardLexiconDebugger --readingChain <讀音鏈> [--expected <期望結果>] [選項]

  必要參數：
    --readingChain, -k <字串>
        以 `-` 銜接的讀音鏈。支援兩種標記法：
          * 注音：`ㄉㄧㄢˋ-ㄋㄠˇ-ㄞˋ-ㄏㄠˋ-ㄓㄜˇ`
          * 漢語拼音（ASCII 數字標調）：`dian4-nao3-ai4-hao4-zhe3`
        混用會失敗；程式會自動判斷整條鏈屬於哪一種。
        可重複給定多次：每次一個案例，並依序與 `--expected` 配對。多案例
        之間會互相檢查提案是否衝突（見下）。

  批次驗證（不給 `--readingChain` 時）：
    --verify <path>        CorpusMiner 產出的 backlog.tsv。
    --corpus <path>        CorpusMiner 產出的 corpus.jsonl（與 --verify 併用）。
    --limit <n>            只驗前 n 列（預設 50）。
    --cases <n>            每列最多取幾句語料（預設 5）。

  選項：
    --expected, -e <字串>
        期望的組句結果。給定之後，程式會比對預設組句結果，並在兩者不符時
        逆推「還需要哪些 bigram／trigram、它們大約需要多高的出現頻次」。
        與 `--readingChain` 按序成對；也可只給一部份（少給的案例就只組句）。
        提案按「證據等級」排序，等級越高代表越容易成立：
          * 抬高既有詞條的頻次（unigram 的 count 只是零頻次預設值）
          * 調整既有詞條的頻次
          * 新增 bigram／trigram（語料裡最難補的一類）
          * 新增 unigram（詞庫裡根本沒有這個詞）
        多案例之間若甲的提案會讓乙偏離其 `--expected`，會列為衝突並以離開碼 2 結束。
    --textMap, -d <路徑>
        詞庫 .txtMap 路徑。預設依序尋找：
          Build/Release/vanguard-textmap/VanguardFactoryDict4Typing.txtMap
          ../Build/Release/vanguard-textmap/VanguardFactoryDict4Typing.txtMap
    --top, -n <正整數>
        額外顯示前 n 條候選組句路徑（預設 3）。
    --maxChunkLength <正整數>
        單一詞段的讀音上限（預設 10）。
    --separator <字元>
        讀音鏈的分隔符（預設 `-`）。
    --lang <zh-Hant|zh-Hans>
        詞條語系軌（預設 `zh-Hant`）。**只收本軌那一格**，與產品的
        `factoryUnigramsFor(entryType: isCHS ? .chs : .cht)` 一致：繁中模式之下，
        簡體軌獨有的詞條連候選都不是（那正是「凡補 cht 必補 chs」這條鏡像規則的由來）。
    --cns
        一併收 CNS／GBEX 之補充詞條（型別 7／11），對應產品之 CNS 模式。預設關閉：
        產品沒開 CNS 模式時，這些詞條不進候選池。
    --no-eten-dos
        不併入倚天中文 DOS 字序單字（各讀音 `-9.5`）。產品之
        `enforceETenDOSCandidateSequence` 預設開啟，故本工具預設併入。
    --dumpKey <讀音鏈>
        傾印某個讀音（可為多音節，以分隔符相連）在詞庫內的全部詞條，
        然後結束。查詢結果只含 `--lang` 那一軌的詞條（與產品的 typing 查詢一致），
        故亦可用來確認某個讀音在該軌究竟有沒有詞條。
    --json, -j
        以 JSON 輸出（便於 LLM 或其他工具消費）。
    --context <字串>
        選用；搭配 --rerankJSON 時寫入每個 rerank 請求的 context（前文）。
        可重複：給 1 次時全部案例共用；給與 --readingChain 同數時逐案配對。
        Yukuaki 組句本身不使用前文；未指定時為空字串。
    --rerankJSON <路徑>
        另存一份 JSON Lines（每行一個 JSON-RPC 2.0 訊息），可直接餵給 DOTF
        reranker 的 stdio MCP server：開頭為 initialize 與
        notifications/initialized，隨後每個 --readingChain 各一筆
        tools/call（tool：rerank）。readingChain 為解析後的注音鏈、
        candidates 取組句至多前 16 條路徑（含 text、score、readingKeys）；
        可用 `--rerankLimit <1...256>` 調整候選數上限（評測用）。
    --rerankLimit <整數>
        搭配 --rerankJSON 時覆寫每案候選數上限（預設 16）。
    --coverageReport <路徑>
        搭配 --rerankJSON 與 --expected：每案例輸出一行 JSON，含 inTop16／
        inTop24／inTop32 與辭典節點路徑存在性 inDictionary。
    --verbose, -v
        額外傾印節點格（每個起點、每個幅節長度底下的候選詞條）。
    --noAdvice
        只做組句，不做逆推。
    --help, -h
        顯示本說明。

  離開碼：
    0  正常結束（未給 `--expected`，或已命中）
    1  參數錯誤、詞庫讀不到或格式不認得
    2  給了 `--expected` 但組句結果與之不符，或案例之間存在提案衝突

  範例：
    VanguardLexiconDebugger -k dian4-nao3-ai4-hao4-zhe3
    VanguardLexiconDebugger -k dian4-nao3 -e 電腦 -v
    VanguardLexiconDebugger -k ㄨㄛˇ-ㄕˋ-ㄍㄨㄥ-ㄔㄥˊ-ㄕ -e 我是工程師 --json
  """

  var readingChains = [String]()
  var expecteds = [String]()
  var textMapPath: String?
  var dumpKey: String?
  var locale: VanguardTextMapReader.Locale = .cht
  var isCNSEnabled = false
  var isETenDOSEnabled = true

  var separator: Character?
  var topPathCount = 3
  var maxChunkLength = 10
  var rerankContexts = [String]()
  var rerankJSONPath: String?
  var rerankLimit = 16
  var coverageReportPath: String?
  var wantsJSON = false
  var isVerbose = false
  var wantsAdvice = true
  var showsHelp = false
  var verifyPath: String?
  var corpusPath: String?
  var verifyLimit = 50
  var verifyCases = 5

  /// 對外的語系標籤。
  var langTag: String {
    switch locale {
    case .cht: return "zh-Hant"
    case .chs: return "zh-Hans"
    case .both: return "both"
    }
  }

  var helpRequested: Bool { showsHelp }
  var usesPinyin: Bool {
    guard let first = readingChains.first else { return false }
    return Yukuaki.PinyinConverter.looksLikePinyin(first)
  }

  // MARK: Private

  private static func split(_ argument: String) -> (flag: String, value: String?) {
    guard argument.hasPrefix("-"), let separatorIndex = argument.firstIndex(of: "=") else {
      return (argument, nil)
    }
    let flag = String(argument[..<separatorIndex])
    let value = String(argument[argument.index(after: separatorIndex)...])
    return (flag, value.isEmpty ? nil : value)
  }
}

// MARK: - ReadingChainResolver

enum ReadingChainResolver {
  /// 把使用者給的讀音鏈轉成注音音節陣列。
  static func resolve(_ raw: String, separator: Character?) throws -> (chain: [String], notation: String) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw DebuggerError.usage("`--readingChain` 不可為空。")
    }
    let actualSeparator: Character = separator ?? (trimmed.contains("-") ? "-" : " ")
    if Yukuaki.PinyinConverter.looksLikePinyin(trimmed) {
      do {
        return (try Yukuaki.PinyinConverter.readingChain(from: trimmed, separator: actualSeparator), "hanyu-pinyin")
      } catch {
        throw DebuggerError.usage(error.localizedDescription)
      }
    }
    let chain = trimmed.split(separator: actualSeparator).map(String.init)
    guard !chain.isEmpty else { throw DebuggerError.usage("`--readingChain` 不可為空。") }
    return (chain, "bopomofo")
  }
}

// MARK: - ReportPrinter

/// 逐條印出一條 n-gram 提案的兩種落點：使用者辭典列與原廠多字圖列。
private func printSpecRows(_ spec: Yukuaki.GramSpec, indent: String) {
  if let row = spec.userDataRow {
    print("\(indent)→ 使用者辭典列：\(row)")
  }
  if let row = spec.factoryRow() {
    print("\(indent)→ 原廠列（phrases-ngram；讀音 -、前文鏈 |）：\(row)")
  }
  if let floor = spec.nominalFloor(), spec.isBelowNominalFloor() {
    var message = "\(indent)  ⚠︎ 分數弱於名義分母 D=1000 之下限 \(ReportPrinter.format(floor, places: 3))：匯出時會被抬成 1 次、實際等效該下限"
    if let needed = spec.minimalNominalDenominator() {
      message += String(format: "；要以整數次數表達此分數，D 至少需 %.1e", needed)
    }
    print(message + "。")
  }
}

// MARK: - ReportPrinter

enum ReportPrinter {
  static func format(_ value: Double, places: Int = 4) -> String {
    String(format: "%.\(places)f", value)
  }

  static func formatCount(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "無法逆推" }
    if value >= 1e9 { return String(format: "%.3e", value) }
    if value >= 1 { return String(format: "%.0f", value.rounded()) }
    return String(format: "%.2e", value)
  }

  static func header(_ title: String) -> String {
    "=== \(title) ==="
  }
}

// MARK: - DebuggerRunner

struct DebuggerRunner {
  // MARK: Internal

  /// 一次執行的單句結果。
  struct CaseRun {
    let raw: String
    let resolved: (chain: [String], notation: String)
    let assembler: Yukuaki.Assembler
    let outcome: (path: [Yukuaki.GramInPath], score: Double)
    let advice: Yukuaki.Advisor.Report?
  }

  /// 一句的提案套到另一句上所造成的破壞。
  struct Conflict {
    let source: Int
    let target: Int
    let expected: String
    let actual: String
    let specs: [Yukuaki.GramSpec]
  }

  let options: DebuggerOptions
  let reader: VanguardTextMapReader

  /// 回傳 `false` 表示「有給 `--expected` 但組句結果與之不符」，或有跨句衝突。
  @discardableResult
  func run() throws -> Bool {
    if let dumpKey = options.dumpKey {
      try dump(key: dumpKey)
      return true
    }
    guard !options.readingChains.isEmpty else {
      throw DebuggerError.usage("需要 `--readingChain`；使用 `--help` 查閱用法。")
    }
    guard options.expecteds.isEmpty || options.expecteds.count == options.readingChains.count else {
      throw DebuggerError.usage("`--expected` 必須與 `--readingChain` 成對（數量相同），或完全不給。")
    }

    let advisor = Yukuaki.Advisor(
      gramQuerier: gramQuerier,
      norm: reader.norm,
      options: {
        var options = Yukuaki.Advisor.Options()
        options.maxChunkLength = self.options.maxChunkLength
        return options
      }()
    )

    var cases = [CaseRun]()
    for (index, rawChain) in options.readingChains.enumerated() {
      let resolved = try ReadingChainResolver.resolve(rawChain, separator: options.separator)
      let assembler = Yukuaki.Assembler(
        gramQuerier: gramQuerier,
        gramAvailabilityChecker: { [reader] keys in reader.hasGrams(forKeys: keys) },
        config: Yukuaki.Config(maxSegLength: options.maxChunkLength)
      )
      do {
        for key in resolved.chain {
          try assembler.insertKey(Yukuaki.PossibleKey.singleKey(key))
        }
      } catch {
        throw DebuggerError.usage(error.localizedDescription)
      }
      let expected = options.expecteds.indices.contains(index) ? options.expecteds[index] : nil
      var advice: Yukuaki.Advisor.Report?
      if let expected, options.wantsAdvice {
        advice = try advisor.analyze(readingChain: resolved.chain, expected: expected)
      }
      cases.append(
        CaseRun(
          raw: rawChain,
          resolved: resolved,
          assembler: assembler,
          outcome: assembler.assembleWithScore(),
          advice: advice
        )
      )
    }

    /// 跨句交叉驗證：甲句的提案套到乙句上，會不會把乙句弄壞。
    let conflicts = detectConflicts(cases, advisor: advisor)

    if let rerankJSONPath = options.rerankJSONPath {
      let payloadCases = cases.enumerated().map { index, item in
        let context: String
        if options.rerankContexts.isEmpty {
          context = ""
        } else if options.rerankContexts.count == 1 {
          context = options.rerankContexts[0]
        } else {
          context = options.rerankContexts[index]
        }
        return RerankJSONLCase(
          readingChain: item.resolved.chain,
          candidates: item.assembler.topPaths(limit: options.rerankLimit),
          context: context
        )
      }
      try RerankJSONLWriter.write(
        cases: payloadCases,
        limit: options.rerankLimit,
        to: rerankJSONPath
      )
      if let coverageReportPath = options.coverageReportPath {
        try writeCoverageReport(
          cases: cases,
          options: options,
          to: coverageReportPath
        )
      }
    }

    if options.wantsJSON {
      try printJSON(cases: cases, conflicts: conflicts)
    } else {
      for (index, item) in cases.enumerated() {
        if cases.count > 1 {
          print(ReportPrinter.header("案例 \(index + 1)／\(cases.count)"))
        }
        printText(item: item, separator: String(reader.readingSeparator))
      }
      printConflicts(conflicts)
    }

    let isMatched = cases.allSatisfy { $0.advice?.isMatched ?? true }
    return isMatched && conflicts.isEmpty
  }

  // MARK: Private

  /// 組句器使用的詞庫查詢閉包。
  private var gramQuerier: Yukuaki.GramQuerier {
    { [reader] possibleKeys in
      reader.grams(forKeys: possibleKeys.representativeKeys)
    }
  }

  private func writeCoverageReport(
    cases: [CaseRun],
    options: DebuggerOptions,
    to path: String
  ) throws {
    guard options.expecteds.count == cases.count else {
      throw DebuggerError.usage("`--coverageReport` 需要每個案例都有對應的 `--expected`。")
    }
    var lines = [String]()
    for (index, item) in cases.enumerated() {
      let expected = options.expecteds[index]
      func covers(_ limit: Int) -> Bool {
        item.assembler.topPaths(limit: limit).contains { $0.text == expected }
      }
      let row: [String: Any] = [
        "index": index,
        "expected": expected,
        "inTop16": covers(16),
        "inTop24": covers(24),
        "inTop32": covers(32),
        "inDictionary": item.assembler.hasDictionaryPath(matching: expected),
        "rerankLimit": options.rerankLimit,
        "candidateCountAtLimit": item.assembler.topPaths(limit: options.rerankLimit).count,
      ]
      let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
      guard let line = String(data: data, encoding: .utf8) else {
        throw DebuggerError.usage("coverage report 編碼失敗。")
      }
      lines.append(line)
    }
    let url = URL(fileURLWithPath: path).standardizedFileURL
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
  }

  private func detectConflicts(_ cases: [CaseRun], advisor: Yukuaki.Advisor) -> [Conflict] {
    guard cases.count > 1 else { return [] }
    var result = [Conflict]()
    for (sourceIndex, source) in cases.enumerated() {
      guard let advice = source.advice, !advice.proposals.isEmpty else { continue }
      for (targetIndex, target) in cases.enumerated() where targetIndex != sourceIndex {
        guard let targetAdvice = target.advice, targetAdvice.isMatched else { continue }
        guard let predicted = advisor.assembling(readingChain: target.resolved.chain, specs: advice.proposals)
        else { continue }
        guard predicted.text != targetAdvice.expected else { continue }
        result.append(
          Conflict(
            source: sourceIndex,
            target: targetIndex,
            expected: targetAdvice.expected,
            actual: predicted.text,
            specs: advice.proposals
          )
        )
      }
    }
    return result
  }

  private func printConflicts(_ conflicts: [Conflict]) {
    guard !conflicts.isEmpty else {
      guard options.readingChains.count > 1 else { return }
      print("")
      print(ReportPrinter.header("交叉驗證"))
      print("結果：各句的提案互不衝突。")
      return
    }
    print("")
    print(ReportPrinter.header("交叉驗證"))
    for conflict in conflicts {
      print(
        "衝突：案例 \(conflict.source + 1) 的提案套到案例 \(conflict.target + 1) 之後，"
          + "組句變成「\(conflict.actual)」，與該句期望「\(conflict.expected)」不符。"
      )
      for spec in conflict.specs {
        print("  - \(spec.summary())")
      }
    }
  }

  private func dump(key rawKey: String) throws {
    let resolved = try ReadingChainResolver.resolve(rawKey, separator: options.separator)
    let key = resolved.chain
    let grams = reader.grams(forKeys: key)
    print(ReportPrinter.header("讀音詞條"))
    print("讀音：\(key.joined(separator: String(reader.readingSeparator)))")
    print("詞條數：\(grams.count)")
    for gram in grams.sorted(by: Yukuaki.Node.sortGram) {
      var line = "  \(gram.current)\t\(ReportPrinter.format(gram.probability))"
      if let previous = gram.previous {
        line += "\t前文：\(previous)"
        if let anterior = gram.anterior { line += "｜前前文：\(anterior)" }
      }
      print(line)
    }
  }

  private func printJSON(cases: [CaseRun], conflicts: [Conflict]) throws {
    struct AssemblyPayload: Codable {
      let input: String
      let notation: String
      let readingChain: [String]
      let text: String
      let score: Double
      let path: [Yukuaki.GramInPath]
      let topPaths: [Yukuaki.Assembler.CandidatePath]
    }
    struct ConflictPayload: Codable {
      let sourceCase: Int
      let targetCase: Int
      let expected: String
      let actual: String
      let proposals: [Yukuaki.GramSpec]
    }
    struct Envelope: Codable {
      let textMap: String
      let lang: String
      let cnsEnabled: Bool
      let norm: Double?
      let keyCount: Int
      let entryLineCount: Int
      let hasContextualEntries: Bool
      let assembly: AssemblyPayload
      let advice: Yukuaki.Advisor.Report?
    }
    struct MultiEnvelope: Codable {
      let cases: [Envelope]
      let conflicts: [ConflictPayload]
    }
    let envelopes = cases.map { item in
      Envelope(
        textMap: reader.url.path,
        lang: options.langTag,
        cnsEnabled: reader.isCNSEnabled,
        norm: reader.norm,
        keyCount: reader.keyCount,
        entryLineCount: reader.entryLineCount,
        hasContextualEntries: reader.hasContextualEntries,
        assembly: AssemblyPayload(
          input: item.raw,
          notation: item.resolved.notation,
          readingChain: item.resolved.chain,
          text: item.outcome.path.joinedSentence,
          score: item.outcome.score,
          path: item.outcome.path,
          topPaths: item.assembler.topPaths(limit: options.topPathCount)
        ),
        advice: item.advice
      )
    }
    let payloads = conflicts.map { conflict in
      ConflictPayload(
        sourceCase: conflict.source + 1,
        targetCase: conflict.target + 1,
        expected: conflict.expected,
        actual: conflict.actual,
        proposals: conflict.specs
      )
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data: Data
    if envelopes.count == 1, payloads.isEmpty {
      data = try encoder.encode(envelopes[0])
    } else {
      data = try encoder.encode(MultiEnvelope(cases: envelopes, conflicts: payloads))
    }
    guard let text = String(data: data, encoding: .utf8) else {
      throw DebuggerError.usage("JSON 輸出編碼失敗。")
    }
    print(text)
  }

  private func printText(item: CaseRun, separator: String) {
    let resolved = item.resolved
    let outcome = item.outcome
    let assembler = item.assembler
    let advice = item.advice
    let separator = String(reader.readingSeparator)
    print(ReportPrinter.header("詞庫"))
    print("檔案：\(reader.url.path)")
    print("語系：\(options.langTag)（只收本軌詞條；CNS／GBEX：\(reader.isCNSEnabled ? "已併入" : "未併入")）")
    print("詞條行數：\(reader.entryLineCount)｜讀音數：\(reader.keyCount)")
    print("正規化基準：\(reader.norm.map { ReportPrinter.format($0, places: 3) } ?? "（未提供）")")
    print("前文詞條（bigram／trigram）：\(reader.hasContextualEntries ? "有" : "無（本資料集僅有 unigram）")")
    print("")

    print(ReportPrinter.header("組句"))
    if resolved.notation == "hanyu-pinyin" {
      print("輸入：\(item.raw)（漢語拼音，ASCII 數字標調）")
    }
    print("讀音鏈（\(resolved.chain.count) 音節）：\(resolved.chain.joined(separator: separator))")
    print("組句結果：\(outcome.path.joinedSentence)")
    print("總分：\(ReportPrinter.format(outcome.score))")
    print("分節：")
    for (index, section) in outcome.path.enumerated() {
      var line = String(format: "  %02d. ", index + 1)
      line += "\(section.joinedCurrentKey(by: separator)) → \(section.value)"
      line += "（\(ReportPrinter.format(section.score))"
      line += section.isUnigram ? "，unigram）" : "，前文「\(section.previous ?? "")」）"
      print(line)
    }

    let topPaths = assembler.topPaths(limit: options.topPathCount)
    if topPaths.count > 1 {
      print("候選路徑：")
      for (index, candidate) in topPaths.enumerated() {
        let segments = candidate.grams.map(\.value).joined(separator: "｜")
        let detail = segments == candidate.text ? "" : "；分詞 \(segments)"
        print("  \(index + 1). \(candidate.text)（\(ReportPrinter.format(candidate.score))\(detail)）")
      }
    }

    if options.isVerbose {
      print("")
      print(ReportPrinter.header("節點格"))
      for node in assembler.dumpNodes() {
        print("  起點 \(node.position)｜幅節 \(node.segLength)｜\(node.keyArray.joined(separator: separator))")
        print("    詞條 \(node.gramCount) 條（unigram \(node.unigramCount)、含前文 \(node.contextualCount)）")
        for candidate in node.candidates {
          print("      - \(candidate.value)（\(ReportPrinter.format(candidate.probability))）")
        }
      }
    }

    guard let advice else { return }
    print("")
    print(ReportPrinter.header("逆推"))
    print("期望結果：\(advice.expected)")
    if advice.isMatched {
      print("結果：已命中，無需追補任何詞條。")
    } else {
      print("結果：未命中（預設組句為「\(advice.assembledText)」）")
      print("候選分詞數：\(advice.alignmentCount)")
      print("取用分詞：\(advice.alignment.map(\.value).joined(separator: " | "))")
      if advice.proposals.isEmpty {
        print("建議追補：無法靠追補詞條解決。")
      } else {
        print("建議追補（\(advice.proposals.count) 條）：")
        for (index, spec) in advice.proposals.enumerated() {
          print("  \(index + 1). \(spec.summary(separator: separator))")
          if let count = spec.requiredCount {
            print(
              "     → 需要的 count 形態：約 \(ReportPrinter.formatCount(count))\(spec.isCountExpressive ? "" : "（低於 1，現行正規化基準無法達成）")"
            )
            if let norm = spec.norm {
              print("     → 依正規化基準 \(ReportPrinter.format(norm, places: 3)) 逆推")
            }
          }
          printSpecRows(spec, indent: "     ")
        }
      }
      if !advice.alternatives.isEmpty {
        print("替代方案（未採用，共 \(advice.alternatives.count) 條）：")
        for spec in advice.alternatives {
          print("  - \(spec.summary(separator: separator))")
          printSpecRows(spec, indent: "    ")
        }
      }
      if let validation = advice.validation {
        print(
          "模擬驗證：\(validation.isSatisfied ? "已達成" : "未達成")（邊距 \(ReportPrinter.format(validation.margin, places: 4))，最終組句「\(validation.finalText)」）"
        )
      }
    }
    if !advice.notes.isEmpty {
      print("備註：")
      for note in advice.notes {
        print("  - \(note)")
      }
    }
  }
}

// MARK: - LocaleTag

/// CLI 只認 BCP 47 的語系標籤：`zh-Hant`（繁）與 `zh-Hans`（簡）。
///
/// 記憶體內的取捨模型仍是 `VanguardTextMapReader.Locale`（`cht`／`chs`／`both`），
/// 這裡只做標籤到該模型的映射。
private func parseLocaleTag(_ rawTag: String) -> VanguardTextMapReader.Locale? {
  switch rawTag.lowercased() {
  case "zh_hant", "zh-hant": return .cht
  case "zh_hans", "zh-hans": return .chs
  default: return nil
  }
}

// MARK: - 進入點

do {
  let options = try DebuggerOptions(arguments: Array(CommandLine.arguments.dropFirst()))
  if options.showsHelp {
    print(DebuggerOptions.usage)
    exit(0)
  }
  let url = try TextMapLocator.locate(override: options.textMapPath)
  let reader = try VanguardTextMapReader(
    url: url,
    locale: options.locale,
    isCNSEnabled: options.isCNSEnabled,
    isETenDOSEnabled: options.isETenDOSEnabled
  )
  if let verifyPath = options.verifyPath {
    guard let corpusPath = options.corpusPath else {
      throw DebuggerError.usage("`--verify` 需要同時給 `--corpus`。")
    }
    var verifyOptions = VerifyRunner.Options(
      backlogURL: URL(fileURLWithPath: verifyPath).standardizedFileURL,
      corpusURL: URL(fileURLWithPath: corpusPath).standardizedFileURL
    )
    verifyOptions.limit = options.verifyLimit
    verifyOptions.caseLimit = options.verifyCases
    verifyOptions.maxChunkLength = options.maxChunkLength
    verifyOptions.showsJSON = options.wantsJSON
    verifyOptions.isVerbose = options.isVerbose
    let reports = try VerifyRunner.run(verifyOptions, reader: reader)
    printVerifyReports(reports, showsJSON: options.wantsJSON)
    exit(reports.contains { $0.verdict == .fixed } ? 0 : 2)
  }
  let isMatched = try DebuggerRunner(options: options, reader: reader).run()
  exit(isMatched ? 0 : 2)
} catch {
  let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
  FileHandle.standardError.write(Data("錯誤：\(message)\n".utf8))
  exit(1)
}

// MARK: - TextMapLocator

enum TextMapLocator {
  static let defaultRelativePaths = [
    "Build/Release/vanguard-textmap/VanguardFactoryDict4Typing.txtMap",
    "../Build/Release/vanguard-textmap/VanguardFactoryDict4Typing.txtMap",
    "../../Build/Release/vanguard-textmap/VanguardFactoryDict4Typing.txtMap",
  ]

  static func locate(override: String?) throws -> URL {
    let fileManager = FileManager.default
    if let override, !override.isEmpty {
      let url = URL(fileURLWithPath: override).standardizedFileURL
      guard fileManager.fileExists(atPath: url.path) else {
        throw DebuggerError.textMapNotFound([url.path])
      }
      return url
    }
    var candidates = [String]()
    for relative in defaultRelativePaths {
      let url = URL(fileURLWithPath: relative).standardizedFileURL
      candidates.append(url.path)
      if fileManager.fileExists(atPath: url.path) { return url }
    }
    throw DebuggerError.textMapNotFound(candidates)
  }
}

// MARK: - 批次驗證輸出

func printVerifyReports(_ reports: [VerifyRunner.RowReport], showsJSON: Bool) {
  if showsJSON {
    let payload: [[String: Any]] = reports.map { report in
      [
        "candidate": report.context + [report.value],
        "verdict": report.verdict.rawValue,
        "cases": report.cases.map { item in
          [
            "expected": item.expected,
            "before": item.before,
            "after": item.after,
            "verdict": item.verdict.rawValue,
          ]
        },
      ]
    }
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
       let text = String(data: data, encoding: .utf8) {
      print(text)
    }
    return
  }
  var counts = [VerifyRunner.Verdict: Int]()
  for report in reports {
    counts[report.verdict, default: 0] += 1
    print(
      "\((report.context + [report.value]).joined(separator: "·"))\t\(report.verdict.rawValue)\t\(report.cases.count) 句"
    )
    for item in report.cases where item.verdict != .unnecessary {
      print("    \(item.verdict.rawValue)：\(item.before) → \(item.after)（期望 \(item.expected)）")
    }
  }
  let order: [VerifyRunner.Verdict] = [.fixed, .affected, .regressed, .unnecessary, .ineffective]
  let summary = order.compactMap { verdict in
    counts[verdict].map { "\(verdict.rawValue) \($0)" }
  }.joined(separator: "、")
  print("—— 裁決：\(summary)")
}
