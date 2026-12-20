// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Testing
@testable import VanguardLexiconDebugger
import Yukuaki

// MARK: - RerankJSONLWriterTests

@Suite("Debugger：DOTF reranker JSONL 輸出")
struct RerankJSONLWriterTests {
  // MARK: Internal

  @Test("前 16 名候選與 MCP JSON-RPC 訊息形狀")
  func writesTop16MCPJSONL() throws {
    let fixture = try Self.makeReader()
    defer { try? FileManager.default.removeItem(at: fixture.url) }
    let assembler = Self.makeAssembler(reader: fixture.reader)
    try assembler.insertKeys(["ㄅㄚ", "ㄉㄚ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let candidates = assembler.topPaths(limit: 20)
    #expect(candidates.count == 20)

    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("VanguardLexiconDebuggerTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("nested/rerank.jsonl")

    try RerankJSONLWriter.write(
      cases: [
        RerankJSONLCase(readingChain: ["ㄅㄚ", "ㄉㄚ"], candidates: candidates, context: "前文"),
      ],
      to: output.path
    )

    let lines = try String(contentsOf: output, encoding: .utf8)
      .split(separator: "\n")
      .map(String.init)
    #expect(lines.count == 3)

    let initialize = try #require(Self.jsonObject(lines[0]))
    #expect(initialize["jsonrpc"] as? String == "2.0")
    #expect(initialize["id"] as? Int == 1)
    #expect(initialize["method"] as? String == "initialize")
    let initParams = try #require(initialize["params"] as? [String: Any])
    #expect(initParams["protocolVersion"] as? String == RerankJSONLWriter.protocolVersion)

    let notification = try #require(Self.jsonObject(lines[1]))
    #expect(notification["jsonrpc"] as? String == "2.0")
    #expect(notification["method"] as? String == "notifications/initialized")
    #expect(notification["id"] == nil)

    let call = try #require(Self.jsonObject(lines[2]))
    #expect(call["jsonrpc"] as? String == "2.0")
    #expect(call["id"] as? Int == 2)
    #expect(call["method"] as? String == "tools/call")
    let callParams = try #require(call["params"] as? [String: Any])
    #expect(callParams["name"] as? String == "rerank")
    let arguments = try #require(callParams["arguments"] as? [String: Any])
    #expect(arguments["generation"] as? Int == 1)
    #expect(arguments["context"] as? String == "前文")
    #expect(arguments["readingChain"] as? [String] == ["ㄅㄚ", "ㄉㄚ"])
    let payloadCandidates = try #require(arguments["candidates"] as? [[String: Any]])
    #expect(payloadCandidates.count == 16)
    #expect(Set(payloadCandidates[0].keys) == ["text", "score", "readingKeys"])
    #expect(payloadCandidates.map { $0["text"] as? String } == Array(candidates.prefix(16)).map(\.text))
    #expect(payloadCandidates[0]["readingKeys"] as? [[String]] == [["ㄅㄚ"], ["ㄉㄚ"]])
  }

  @Test("rerankLimit 可覆寫輸出候選數，coverageReport 區分 topK 與辭典存在性")
  func writesCustomLimitAndCoverageReport() throws {
    let fixture = try Self.makeReader()
    defer { try? FileManager.default.removeItem(at: fixture.url) }
    let assembler = Self.makeAssembler(reader: fixture.reader)
    try assembler.insertKeys(["ㄅㄚ", "ㄉㄚ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let expected = assembler.assembleWithScore().path.joinedSentence
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("VanguardLexiconDebuggerTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("rerank.jsonl")
    let report = directory.appendingPathComponent("coverage.jsonl")
    let options = try DebuggerOptions(arguments: [
      "-k", "ㄅㄚ-ㄉㄚ", "--expected", expected, "--noAdvice",
      "--rerankJSON", output.path, "--rerankLimit", "24",
      "--coverageReport", report.path,
    ])
    let didSucceed = try DebuggerRunner(options: options, reader: fixture.reader).run()
    #expect(didSucceed)
    let lines = try String(contentsOf: output, encoding: .utf8)
      .split(separator: "\n")
      .map(String.init)
    let call = try #require(Self.jsonObject(lines[2]))
    let arguments = try #require(
      (call["params"] as? [String: Any])?["arguments"] as? [String: Any]
    )
    let candidates = try #require(arguments["candidates"] as? [[String: Any]])
    #expect(candidates.count == min(24, assembler.topPaths(limit: 24).count))
    let reportLines = try String(contentsOf: report, encoding: .utf8)
      .split(separator: "\n")
      .map(String.init)
    let reportLine = try #require(reportLines.first)
    let row = try #require(Self.jsonObject(reportLine))
    #expect(row["expected"] as? String == expected)
    #expect(row["inTop16"] as? Bool == true)
    #expect(row["inTop24"] as? Bool == true)
    #expect(row["inTop32"] as? Bool == true)
    #expect(row["inDictionary"] as? Bool == true)
    #expect(row["rerankLimit"] as? Int == 24)

    #expect(throws: (any Error).self) {
      try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--rerankLimit", "24"])
    }
    #expect(throws: (any Error).self) {
      try DebuggerOptions(arguments: ["-k", "ㄅㄚ", "--rerankJSON", output.path, "--coverageReport", report.path])
    }
  }

  @Test("多案例逐一輸出且 id 與 generation 各自遞增")
  func writesMultipleCases() throws {
    let fixture = try Self.makeReader()
    defer { try? FileManager.default.removeItem(at: fixture.url) }
    let assembler = Self.makeAssembler(reader: fixture.reader)
    try assembler.insertKeys(["ㄅㄚ", "ㄉㄚ"].map { Yukuaki.PossibleKey.singleKey($0) })
    let candidates = assembler.topPaths(limit: 2)
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("VanguardLexiconDebuggerTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("multi.jsonl")

    try RerankJSONLWriter.write(
      cases: [
        RerankJSONLCase(readingChain: ["ㄅㄚ", "ㄉㄚ"], candidates: candidates),
        RerankJSONLCase(readingChain: ["ㄅㄚ", "ㄉㄚ", "ㄅㄚ"], candidates: candidates),
      ],
      to: output.path
    )

    let lines = try String(contentsOf: output, encoding: .utf8)
      .split(separator: "\n")
      .map(String.init)
    #expect(lines.count == 4)
    let firstCall = try #require(Self.jsonObject(lines[2]))
    let secondCall = try #require(Self.jsonObject(lines[3]))
    #expect(firstCall["id"] as? Int == 2)
    #expect(secondCall["id"] as? Int == 3)
    let firstArguments = try #require(
      (firstCall["params"] as? [String: Any])?["arguments"] as? [String: Any]
    )
    let secondArguments = try #require(
      (secondCall["params"] as? [String: Any])?["arguments"] as? [String: Any]
    )
    #expect(firstArguments["generation"] as? Int == 1)
    #expect(secondArguments["generation"] as? Int == 2)
    #expect(firstArguments["readingChain"] as? [String] == ["ㄅㄚ", "ㄉㄚ"])
    #expect(secondArguments["readingChain"] as? [String] == ["ㄅㄚ", "ㄉㄚ", "ㄅㄚ"])
  }

  @Test("DebuggerRunner 會依 --rerankJSON 寫出可餵給 reranker 的檔案")
  func debuggerRunnerWritesRerankJSON() throws {
    let fixture = try Self.makeReader()
    defer { try? FileManager.default.removeItem(at: fixture.url) }
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("VanguardLexiconDebuggerTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("rerank.jsonl")
    let options = try DebuggerOptions(arguments: [
      "-k", "ㄅㄚ-ㄉㄚ", "--rerankJSON", output.path, "--context", "既存前文", "--noAdvice",
    ])
    let didSucceed = try DebuggerRunner(options: options, reader: fixture.reader).run()
    #expect(didSucceed)
    let lines = try String(contentsOf: output, encoding: .utf8)
      .split(separator: "\n")
      .map(String.init)
    #expect(lines.count == 3)
    let call = try #require(Self.jsonObject(lines[2]))
    #expect((call["params"] as? [String: Any])?["name"] as? String == "rerank")
    let arguments = try #require(
      (call["params"] as? [String: Any])?["arguments"] as? [String: Any]
    )
    #expect(arguments["context"] as? String == "既存前文")
  }

  @Test("重複 --context 會逐案寫入各案例的 context")
  func debuggerRunnerPairsContexts() throws {
    let fixture = try Self.makeReader()
    defer { try? FileManager.default.removeItem(at: fixture.url) }
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("VanguardLexiconDebuggerTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = directory.appendingPathComponent("paired.jsonl")
    let options = try DebuggerOptions(arguments: [
      "-k", "ㄅㄚ-ㄉㄚ", "-k", "ㄅㄚ-ㄉㄚ",
      "--rerankJSON", output.path,
      "--context", "甲前文", "--context", "乙前文",
      "--noAdvice",
    ])
    let didSucceed = try DebuggerRunner(options: options, reader: fixture.reader).run()
    #expect(didSucceed)
    let lines = try String(contentsOf: output, encoding: .utf8)
      .split(separator: "\n")
      .map(String.init)
    #expect(lines.count == 4)
    let first = try #require(Self.jsonObject(lines[2]))
    let second = try #require(Self.jsonObject(lines[3]))
    let firstArgs = try #require(
      (first["params"] as? [String: Any])?["arguments"] as? [String: Any]
    )
    let secondArgs = try #require(
      (second["params"] as? [String: Any])?["arguments"] as? [String: Any]
    )
    #expect(firstArgs["context"] as? String == "甲前文")
    #expect(secondArgs["context"] as? String == "乙前文")
  }

  // MARK: Private

  private static let values: [String] = "甲乙丙丁戊己庚辛壬癸子丑寅卯辰巳午未申酉".map(String.init)

  private static func makeReader() throws -> (url: URL, reader: VanguardTextMapReader) {
    let unigrams = values.enumerated().map { index, value in
      String(format: "@-%.3f\t%@\t%@", 3.0 + Double(index) * 0.1, value, value)
    }
    let bigrams = values.enumerated().map { index, value in
      String(format: "甲\t-%.3f\t6\t%@", 2.5 + Double(index) * 0.01, value)
    }
    let valueLines = unigrams + ["@-3\t甲\t甲"] + bigrams
    let fixture = """
    #PRAGMA:VANGUARD_HOMA_LEXICON_HEADER
    VERSION\t2.0
    TYPE\tTYPING
    READING_SEPARATOR\t-
    ENTRY_COUNT\t41
    KEY_COUNT\t2
    DEFAULT_PROB_9\t-13
    #PRAGMA:VANGUARD_HOMA_LEXICON_VALUES
    \(valueLines.joined(separator: "\n"))
    _NORM\t1000\t2
    #PRAGMA:VANGUARD_HOMA_LEXICON_KEY_LINE_MAP
    ㄅㄚ\t0\t20
    ㄉㄚ\t20\t21
    """
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("VanguardLexiconDebuggerTests-\(UUID().uuidString).txtMap")
    try fixture.write(to: url, atomically: true, encoding: .utf8)
    let reader = try VanguardTextMapReader(url: url, locale: .cht)
    return (url, reader)
  }

  private static func makeAssembler(reader: VanguardTextMapReader) -> Yukuaki.Assembler {
    Yukuaki.Assembler(
      gramQuerier: { [reader] keys in reader.grams(forKeys: keys.representativeKeys) },
      gramAvailabilityChecker: { [reader] keys in reader.hasGrams(forKeys: keys) },
      config: Yukuaki.Config(maxSegLength: 10)
    )
  }

  private static func jsonObject(_ line: String) -> [String: Any]? {
    guard let data = line.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }
}
