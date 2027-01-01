// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors
//
// macOS 上の自前ビルド実行ファイルから NativeAOT の MeltypeNative.dylib を dlopen し、
// Swift <-> C ABI <-> Meltype.Core の結合動作を検証するスモークランナー。
// (Apple 署名の swiftpm-testing-helper プロセスは Library Validation により未公証 dylib の dlopen を拒否するため独立バイナリで実行する)

import Foundation
import MeltypeCoreKit

@MainActor
private final class SmokeTextProxy: TextDocumentProxyControlling {
    var before: String = ""
    var after: String = ""
    var marked: String?
    var markedSelectedRange: NSRange = NSRange(location: 0, length: 0)
    var selection: String?

    var documentContextBeforeInput: String? {
        if let marked { return before + marked }
        return before
    }
    var documentContextAfterInput: String? { after }
    var selectedText: String? { selection }

    func insertText(_ text: String) { before += text }
    func deleteBackward() { if !before.isEmpty { before.removeLast() } }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {
        marked = markedText.isEmpty ? nil : markedText
        markedSelectedRange = selectedRange
    }
    func unmarkText() {
        if let marked {
            before += marked
            self.marked = nil
        }
        markedSelectedRange = NSRange(location: 0, length: 0)
    }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
}

private func writeStderr(_ text: String) {
    if let data = text.data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

@main
struct MeltypeCoreSmokeRunner {
    @MainActor
    static func main() throws {
        guard let libPath = ProcessInfo.processInfo.environment["MELTYPE_NATIVE_LIB"],
              !libPath.isEmpty else {
            writeStderr("MELTYPE_NATIVE_LIB is not set\n")
            Foundation.exit(1)
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("meltype-ios-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try "{\"FileLog\":true,\"LiveConversion\":false}".write(
            to: tempDir.appendingPathComponent("config.json"),
            atomically: true,
            encoding: .utf8
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }

        func dumpLog() {
            let logURL = tempDir.appendingPathComponent("meltype.log")
            if let logText = try? String(contentsOf: logURL, encoding: .utf8), !logText.isEmpty {
                writeStderr("--- meltype.log ---\n\(logText)\n-------------------\n")
            }
        }

        guard MeltypeCoreSession.initializeProcessIfNeeded(
            dataDirectoryURL: tempDir,
            dictionaryDirectoryURL: nil,
            explicitLibraryPath: libPath
        ) else {
            writeStderr("Failed to initialize MeltypeCoreSession: \(MeltypeCoreSession.lastLoadError)\n")
            dumpLog()
            Foundation.exit(1)
        }

        let session = MeltypeCoreSession()
        guard session.isAvailable else {
            writeStderr("MeltypeCoreSession handle is unavailable\n")
            dumpLog()
            Foundation.exit(1)
        }

        let proxy = SmokeTextProxy()
        let adapter = CoreInputAdapter()
        // nn -> ん, ni -> に なので「こんにちは」は konnnichiha
        for scalar in "konnnichiha".unicodeScalars {
            let facts = adapter.fieldFacts(from: proxy)
            let event = ImeEventFactory.characterKey(scalar, shift: false, field: facts)
            guard let reply = session.handle(eventJSON: event) else {
                writeStderr("handle() returned nil for event: \(event)\n")
                dumpLog()
                Foundation.exit(1)
            }
            try adapter.apply(json: reply, to: proxy)
        }

        guard adapter.shownComposing == "こんにちは" && proxy.marked == nil else {
            writeStderr("Unexpected composing text: \(String(describing: adapter.shownComposing))\n")
            Foundation.exit(1)
        }

        let dict = UserDictionaryClient(dataDirectoryURL: tempDir)
        let hiragana = dict.toHiragana("nihongo")
        guard hiragana == "にほんご" else {
            writeStderr("Unexpected typed reading: \(hiragana)\n")
            Foundation.exit(1)
        }

        let addRes = dict.add(reading: "nihongo", word: "日本語")
        guard addRes.error == nil,
              addRes.words?.contains(where: { $0.reading == "にほんご" && $0.word == "日本語" }) == true else {
            writeStderr("User dictionary add failed: \(String(describing: addRes.error))\n")
            Foundation.exit(1)
        }

        print("MeltypeCoreSmokeRunner passed (composing='\(adapter.shownComposing)', userdict=\(addRes.words?.count ?? 0) words)")
    }
}
