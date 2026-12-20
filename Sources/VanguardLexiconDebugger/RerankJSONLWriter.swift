// (c) 2025 and onwards The vChewing Project (MulanPSL-2.0 License).
// ====================
// This code is released under the SPDX-License-Identifier: `MulanPSL-2.0`.

import Foundation
import Yukuaki

// MARK: - RerankJSONLCase

/// 一筆要交給 DOTF reranker 的組句候選資料。
struct RerankJSONLCase {
  // MARK: Lifecycle

  init(
    readingChain: [String],
    candidates: [Yukuaki.Assembler.CandidatePath],
    context: String = ""
  ) {
    self.readingChain = readingChain
    self.candidates = candidates
    self.context = context
  }

  // MARK: Internal

  let readingChain: [String]
  let candidates: [Yukuaki.Assembler.CandidatePath]
  let context: String
}

// MARK: - RerankJSONLWriter

/// 把 Yukuaki 的組句候選寫成可直接餵給 DOTF reranker 的 JSON Lines。
///
/// 每行都是一筆 JSON-RPC 2.0 訊息：先 `initialize` 與
/// `notifications/initialized`，再逐案例一筆 `tools/call`（tool：`rerank`）。
/// `arguments` 與宿主送給 DOTF helper 的欄位一致：`generation`、`context`、
/// `readingChain`、`candidates`（每條含 `text`、`score`、`readingKeys`）。
/// 每案例預設最多取前 16 條候選路徑（可由 `--rerankLimit` 調整），並保留 Yukuaki 的排序。
enum RerankJSONLWriter {
  // MARK: Internal

  static let maxCandidates = 16
  static let protocolVersion = "2025-06-18"

  static func makeLines(cases: [RerankJSONLCase], limit: Int = maxCandidates) throws -> [String] {
    var messages = [[String: Any]]()
    messages.append([
      "jsonrpc": "2.0",
      "id": 1,
      "method": "initialize",
      "params": ["protocolVersion": protocolVersion],
    ])
    messages.append([
      "jsonrpc": "2.0",
      "method": "notifications/initialized",
    ])
    for (index, item) in cases.enumerated() {
      let candidateLimit = max(1, limit)
      let candidates = item.candidates.prefix(candidateLimit).map { candidate -> [String: Any] in
        [
          "text": candidate.text,
          "score": candidate.score,
          "readingKeys": candidate.grams.map(\.keyArray),
        ]
      }
      let arguments: [String: Any] = [
        "generation": index + 1,
        "context": item.context,
        "readingChain": item.readingChain,
        "candidates": candidates,
      ]
      messages.append([
        "jsonrpc": "2.0",
        "id": index + 2,
        "method": "tools/call",
        "params": [
          "name": "rerank",
          "arguments": arguments,
        ],
      ])
    }
    return try messages.map(encodeLine)
  }

  @discardableResult
  static func write(
    cases: [RerankJSONLCase],
    limit: Int = maxCandidates,
    to path: String
  ) throws
    -> URL {
    let lines = try makeLines(cases: cases, limit: limit)
    let output = lines.joined(separator: "\n") + "\n"
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let parent = url.deletingLastPathComponent()
    do {
      if !FileManager.default.fileExists(atPath: parent.path) {
        try FileManager.default.createDirectory(
          at: parent,
          withIntermediateDirectories: true,
          attributes: nil
        )
      }
      try output.write(to: url, atomically: true, encoding: .utf8)
    } catch {
      throw DebuggerError.usage("無法寫入 `--rerankJSON` 檔案「\(url.path)」：\(error.localizedDescription)")
    }
    return url
  }

  // MARK: Private

  private static func encodeLine(_ message: [String: Any]) throws -> String {
    let data: Data
    do {
      data = try JSONSerialization.data(
        withJSONObject: message,
        options: [.sortedKeys, .withoutEscapingSlashes]
      )
    } catch {
      throw DebuggerError.usage("rerank JSON 編碼失敗：\(error.localizedDescription)")
    }
    guard let line = String(data: data, encoding: .utf8) else {
      throw DebuggerError.usage("rerank JSON 編碼失敗。")
    }
    return line
  }
}
