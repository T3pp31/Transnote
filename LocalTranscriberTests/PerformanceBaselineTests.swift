import AVFoundation
import WhisperKit
import XCTest

@testable import LocalTranscriber

/// 調査用の速度計測プローブ（回帰テスト／閾値アサーションではない）。
/// - 結果は print するだけで、環境差に依存する閾値は設けない
/// - テスト用 wav または実行可能な ffmpeg が無い環境（CI 含む）では XCTSkip する
/// - フィクスチャの追加候補は環境変数 TRANSNOTE_BENCH_FIXTURE で上書きできる
final class PerformanceBaselineTests: XCTestCase {
    private let modelsRoot = AppDirectories.modelsDirectory

    private var fixtureWAVURL: URL?
    private var longAudioURL: URL?
    private var generatedAudioURLs: [URL] = []

    override func setUpWithError() throws {
        // WhisperKit リポジトリ内のテスト用 wav を探す（相対パス優先）
        var candidates = [
            URL(
                fileURLWithPath:
                    "DerivedData/SourcePackages/checkouts/argmax-oss-swift/Tests/WhisperKitTests/Resources/ja_test_clip.wav"
            )
        ]
        if let overridePath = ProcessInfo.processInfo.environment["TRANSNOTE_BENCH_FIXTURE"], !overridePath.isEmpty {
            candidates.insert(URL(fileURLWithPath: overridePath), at: 0)
        }
        fixtureWAVURL = candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    override func tearDownWithError() throws {
        for url in generatedAudioURLs {
            try? FileManager.default.removeItem(at: url)
        }
        generatedAudioURLs.removeAll()
        longAudioURL = nil
    }

    /// 現在の WhisperKitTranscriber パイプラインでの速度計測。
    func testBaselineTranscriptionSpeed() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_PERFORMANCE_BASELINE"] == "1",
            "Set RUN_PERFORMANCE_BASELINE=1 to run the performance baseline probe."
        )
        guard let whisperWAV = fixtureWAVURL else {
            throw XCTSkip("no whisper test wav")
        }

        // 約3分の音声に加工（同一クリップの実長から反復数を決める）
        longAudioURL = try await Self.makeLongAudio(from: whisperWAV, targetSeconds: 180)
        generatedAudioURLs.append(longAudioURL!)

        let transcriber = WhisperKitTranscriber()
        let config = AppConfig()
        let benchmarkModelID = ProcessInfo.processInfo.environment["TRANSNOTE_BENCH_MODEL_ID"] ?? "large-v3-turbo"
        let turboModel = try XCTUnwrap(config.models.first { $0.id == benchmarkModelID })

        let job = TranscriptionJob(
            audioFileURL: longAudioURL!,
            sourceFileName: "long-baseline.wav",
            modelID: turboModel.id,
            whisperKitModelName: turboModel.whisperKitModelName,
            modelDisplayName: turboModel.displayName,
            languageID: "ja"
        )

        let start = Date()
        let transcript = try await transcriber.transcribe(job)
        let elapsed = Date().timeIntervalSince(start)

        print("=== BASELINE (current code) ===")
        print("audio: \(longAudioURL!.lastPathComponent)")
        print("elapsed: \(String(format: "%.2f", elapsed))s")
        print("text length: \(transcript.fullText.count)")
        print("segments: \(transcript.segments.count)")
        XCTAssertFalse(transcript.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// #1066/#1067/#1069 の比較計測用プローブ。実行には RUN_PERFORMANCE_BASELINE=1 と
    /// 対象モデルの事前ダウンロードが必要。モデルは TRANSNOTE_BENCH_MODEL_ID で切り替えられる。
    func testDecodePipelinePerformanceComparison() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_PERFORMANCE_BASELINE"] == "1",
            "Set RUN_PERFORMANCE_BASELINE=1 to run the performance comparison probe."
        )
        guard let whisperWAV = fixtureWAVURL else {
            throw XCTSkip("no whisper test wav")
        }

        longAudioURL = try await Self.makeLongAudio(from: whisperWAV, targetSeconds: 60)
        generatedAudioURLs.append(longAudioURL!)
        var inputURLs = ["wav": longAudioURL!]
        for (format, codec) in [("m4a", "aac"), ("mp3", "libmp3lame"), ("flac", "flac")] {
            let converted = FileManager.default.temporaryDirectory
                .appendingPathComponent("transnote-bench-\(UUID().uuidString).\(format)")
            try Self.convertAudio(input: longAudioURL!, output: converted, codec: codec)
            generatedAudioURLs.append(converted)
            inputURLs[format] = converted
        }

        let config = AppConfig()
        let benchmarkModelID = ProcessInfo.processInfo.environment["TRANSNOTE_BENCH_MODEL_ID"] ?? "large-v3-turbo"
        let turboModel = try XCTUnwrap(config.models.first { $0.id == benchmarkModelID })
        let variants: [(name: String, vadEnabled: Bool, workers: Int, fallbacks: Int)] = [
            ("legacy-settings", false, 1, 5),
            (
                "optimized-settings", true, config.transcriptionConcurrentWorkerCount,
                config.transcriptionTemperatureFallbackCount
            ),
        ]

        var legacyTranscriptsByFormat: [String: String] = [:]
        for (format, inputURL) in inputURLs.sorted(by: { $0.key < $1.key }) {
            for variant in variants {
                let job = TranscriptionJob(
                    audioFileURL: inputURL,
                    sourceFileName: "long-\(format)-\(variant.name).\(format)",
                    modelID: turboModel.id,
                    whisperKitModelName: turboModel.whisperKitModelName,
                    modelDisplayName: turboModel.displayName,
                    languageID: "auto",
                    vadEnabled: variant.vadEnabled,
                    concurrentWorkerCount: variant.workers,
                    temperatureFallbackCount: variant.fallbacks
                )
                let transcriber = WhisperKitTranscriber()
                let firstPartial = FirstPartialTimestamp()
                let start = Date()
                let transcript = try await transcriber.transcribe(job) { update in
                    if update.partialText != nil {
                        firstPartial.record()
                    }
                }
                let elapsed = Date().timeIntervalSince(start)
                let duration = try await AVURLAsset(url: inputURL).load(.duration).seconds
                let firstPartialElapsed = firstPartial.elapsed(since: start)
                let firstPartialDescription = firstPartialElapsed.map { String(format: "%.2f", $0) + "s" } ?? "none"
                print("=== PIPELINE COMPARISON \(format) \(variant.name) ===")
                print("elapsed: \(String(format: "%.2f", elapsed))s")
                print("rtf: \(String(format: "%.3f", elapsed / duration))")
                print("first_partial: \(firstPartialDescription)")
                print("text_length: \(transcript.fullText.count)")
                print("segments: \(transcript.segments.count)")
                if variant.name == "legacy-settings" {
                    legacyTranscriptsByFormat[format] = transcript.fullText
                } else if let legacyText = legacyTranscriptsByFormat[format] {
                    let similarity = Self.bigramSimilarity(legacyText, transcript.fullText)
                    print("quality_bigram_similarity: \(String(format: "%.3f", similarity))")
                }
                XCTAssertFalse(transcript.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// 日本語のように空白分かち書きできない本文でも劣化の有無を記録できるよう、
    /// 文字 bigram の Jaccard 類似度を簡易指標に使う。
    static func bigramSimilarity(_ lhs: String, _ rhs: String) -> Double {
        func bigrams(_ text: String) -> Set<String> {
            let characters = Array(text)
            guard characters.count >= 2 else { return text.isEmpty ? [] : [text] }
            var result = Set<String>()
            for index in 0..<(characters.count - 1) {
                result.insert(String(characters[index]) + String(characters[index + 1]))
            }
            return result
        }
        let lhsBigrams = bigrams(lhs)
        let rhsBigrams = bigrams(rhs)
        guard !lhsBigrams.isEmpty || !rhsBigrams.isEmpty else { return 1 }
        let intersection = lhsBigrams.intersection(rhsBigrams).count
        let union = lhsBigrams.union(rhsBigrams).count
        return Double(intersection) / Double(union)
    }

    static func requiredRepeats(sourceDuration: TimeInterval, targetSeconds: Int) -> Int {
        guard sourceDuration.isFinite, sourceDuration > 0 else {
            return 1
        }
        return max(1, Int((Double(targetSeconds) / sourceDuration).rounded(.up)))
    }

    private static func convertAudio(input: URL, output: URL, codec: String) throws {
        let ffmpegPath = try requiredFFmpegPath()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = ["-y", "-i", input.path, "-c:a", codec, output.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
            FileManager.default.fileExists(atPath: output.path)
        else {
            throw NSError(domain: "bench", code: 2, userInfo: [NSLocalizedDescriptionKey: "ffmpeg conversion failed"])
        }
    }

    private static func requiredFFmpegPath(
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) throws -> String {
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg",
        ]
        guard let ffmpegPath = candidates.first(where: isExecutableFile) else {
            throw XCTSkip("ffmpeg not found or not executable")
        }
        return ffmpegPath
    }

    private static func makeLongAudio(from sourceURL: URL, targetSeconds: Int) async throws -> URL {
        let ffmpegPath = try requiredFFmpegPath()
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("transnote-bench-\(UUID().uuidString).wav")
        let sourceDuration = CMTimeGetSeconds(try await AVURLAsset(url: sourceURL).load(.duration))
        let repeats = requiredRepeats(sourceDuration: sourceDuration, targetSeconds: targetSeconds)
        var args: [String] = []
        for _ in 0..<repeats {
            args.append("-i")
            args.append(sourceURL.path)
        }
        let filter = (0..<repeats).map { "[\($0):a]" }.joined() + "concat=n=\(repeats):v=0:a=1[out]"
        var filterArgs = ["-y"]
        for a in args {
            filterArgs.append(a)
        }
        filterArgs += [
            "-filter_complex", filter,
            "-map", "[out]",
            tmp.path,
        ]
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpegPath)
        p.arguments = filterArgs
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
            FileManager.default.fileExists(atPath: tmp.path)
        else {
            try? FileManager.default.removeItem(at: tmp)
            throw NSError(domain: "bench", code: 1, userInfo: [NSLocalizedDescriptionKey: "ffmpeg failed"])
        }
        return tmp
    }

    func testRequiredFFmpegPathSkipsWhenNoCandidateIsExecutable() {
        XCTAssertThrowsError(try Self.requiredFFmpegPath(isExecutableFile: { _ in false })) { error in
            XCTAssertTrue(error is XCTSkip, "Expected XCTSkip, got \(error)")
        }
    }

    func testRequiredFFmpegPathUsesFirstExecutableCandidate() throws {
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg",
        ]
        for (index, expectedPath) in candidates.enumerated() {
            var checkedPaths: [String] = []
            let path = try Self.requiredFFmpegPath { candidate in
                checkedPaths.append(candidate)
                // この候補以降を実行可能とし、最初の実行可能ファイルを選ぶことを確認する。
                return candidates[index...].contains(candidate)
            }
            XCTAssertEqual(path, expectedPath)
            XCTAssertEqual(checkedPaths, Array(candidates[...index]))
        }
    }

    func testRequiredRepeatsUsesMeasuredSourceDuration() {
        XCTAssertEqual(Self.requiredRepeats(sourceDuration: 4, targetSeconds: 180), 45)
        XCTAssertEqual(Self.requiredRepeats(sourceDuration: 2, targetSeconds: 180), 90)
        XCTAssertEqual(Self.requiredRepeats(sourceDuration: 8, targetSeconds: 180), 23)
        XCTAssertEqual(Self.requiredRepeats(sourceDuration: .infinity, targetSeconds: 180), 1)
        XCTAssertEqual(Self.requiredRepeats(sourceDuration: 0, targetSeconds: 180), 1)
    }
}

private final class FirstPartialTimestamp: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date?

    func record() {
        lock.lock()
        if date == nil {
            date = Date()
        }
        lock.unlock()
    }

    func elapsed(since start: Date) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return date?.timeIntervalSince(start)
    }
}
