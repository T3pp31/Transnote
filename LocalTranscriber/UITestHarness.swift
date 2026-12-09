#if DEBUG
    import Foundation

    /// UI テスト専用の in-memory UserDefaults。実ユーザーの設定領域へ書き込まない。
    private final class UITestUserDefaults: UserDefaults {
        private let lock = NSLock()
        private var storage: [String: Any] = [:]

        override func object(forKey defaultName: String) -> Any? {
            lock.lock()
            defer { lock.unlock() }
            return storage[defaultName]
        }

        override func set(_ value: Any?, forKey defaultName: String) {
            lock.lock()
            defer { lock.unlock() }
            if let value {
                storage[defaultName] = value
            } else {
                storage.removeValue(forKey: defaultName)
            }
        }

        override func removeObject(forKey defaultName: String) {
            lock.lock()
            defer { lock.unlock() }
            storage.removeValue(forKey: defaultName)
        }
    }

    /// UI テスト用のシナリオ配線。launch argument `-uiTestScenario <name>` で fake 依存を有効化し、
    /// `-uiTestDataRoot YES` で実データと隔離された永続化 root を使用する。
    /// 実モデルのダウンロードなしに UI 経路全体を検証できるようにする。
    /// リリースビルドには `#if DEBUG` で除外されるため含まれない。
    ///
    /// シナリオ:
    /// - transcriptionSuccess: 決定論的な複数セグメントの結果を返す fake と fixture 音声の自動選択
    /// - transcriptionStall: 完了しない文字起こしでキャンセル経路を検証する
    /// - crashRecovery: 起動時に復旧用データを仕込み、復旧アラートを検証する
    @MainActor
    enum UITestHarness {
        enum Scenario: String {
            case transcriptionSuccess
            case transcriptionStall
            case crashRecovery
        }

        static var scenario: Scenario? {
            guard let raw = UserDefaults.standard.string(forKey: "uiTestScenario") else { return nil }
            return Scenario(rawValue: raw)
        }

        static var isEnabled: Bool {
            scenario != nil || UserDefaults.standard.bool(forKey: AppDirectories.uiTestDataRootKey)
        }

        private static var isResetRequested: Bool {
            UserDefaults.standard.bool(forKey: "uiTestResetState")
        }

        /// テスト用の設定は in-memory にし、実ユーザーの UserDefaults を変更しない。
        static func makeUserDefaults() -> UserDefaults {
            let defaults = UITestUserDefaults()
            defaults.set(false, forKey: "updateCheckEnabled")
            return defaults
        }

        static func shouldResetState(
            usesIsolatedDataRoot: Bool,
            resetRequested: Bool,
            applicationSupportRootName: String
        ) -> Bool {
            usesIsolatedDataRoot
                && resetRequested
                && applicationSupportRootName == AppDirectories.uiTestDataRootDirectoryName
        }

        /// テスト間の独立性を確保するため、隔離 root 内の履歴・音声コピーを起動時に除去する。
        /// scenario だけでは実データ root を消せないよう、隔離 root の利用を必須にする。
        /// composition root の依存生成より前に呼ぶこと。
        static func resetStateIfNeeded() {
            let usesIsolatedDataRoot = UserDefaults.standard.bool(forKey: AppDirectories.uiTestDataRootKey)
            guard
                shouldResetState(
                    usesIsolatedDataRoot: usesIsolatedDataRoot,
                    resetRequested: isResetRequested,
                    applicationSupportRootName: AppDirectories.applicationSupport.lastPathComponent
                )
            else { return }
            _ = AppDirectories.clearDirectory(AppDirectories.historyDirectory)
            _ = AppDirectories.clearDirectory(AppDirectories.tempTranscriptsDirectory)
            _ = AppDirectories.clearDirectory(AppDirectories.importsDirectory)
        }

        static func makeTranscriber(scenario: Scenario, sleepClock: any SleepClock) -> any Transcriber {
            switch scenario {
            case .transcriptionSuccess:
                return UITestFakeTranscriber(mode: .succeed, sleepClock: sleepClock)
            case .transcriptionStall:
                return UITestFakeTranscriber(mode: .stall, sleepClock: sleepClock)
            case .crashRecovery:
                return UITestFakeTranscriber(mode: .succeed, sleepClock: sleepClock)
            }
        }

        /// 生成直後の ViewModel にシナリオの初期状態を適用する。
        static func applyScenarioIfNeeded(
            viewModel: MainWindowViewModel,
            historyStore: HistoryStore
        ) {
            guard let scenario else { return }
            switch scenario {
            case .transcriptionSuccess, .transcriptionStall:
                if let fixtureURL = prepareFixtureAudio() {
                    viewModel.selectFile(url: fixtureURL, preferredFileName: nil)
                }
            case .crashRecovery:
                seedRecoveryTranscript(historyStore: historyStore)
            }
        }

        /// 12秒の正弦波 WAV を合成してアプリ管理領域に配置する。
        /// コンテナ内に置くことで sandbox の security scope なしに本番と同じ取り込み経路を通せる。
        static func prepareFixtureAudio() -> URL? {
            let directory = AppDirectories.applicationSupport
                .appendingPathComponent("UITestFixtures", isDirectory: true)
            let url = directory.appendingPathComponent("uitest-fixture.wav")
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try makeFixtureWAVData().write(to: url, options: .atomic)
                return url
            } catch {
                AppLogger.error("UITest fixture creation failed: \(error)", logger: AppLogger.general)
                return nil
            }
        }

        /// 復旧アラート検証用に、保存済みの復旧データを仕込む。
        private static func seedRecoveryTranscript(historyStore: HistoryStore) {
            let transcript = Transcript(
                sourceFileName: "recovered-audio.wav",
                language: "ja",
                createdAt: Date(),
                fullText: UITestFakeTranscriber.fixtureFullText,
                segments: UITestFakeTranscriber.fixtureSegments()
            )
            do {
                try historyStore.saveTemporary(transcript)
            } catch {
                AppLogger.error("UITest recovery seed failed: \(error)", logger: AppLogger.general)
            }
        }

        /// 8000Hz・16bit PCM・モノラルの正弦波 WAV を生成する。
        /// 実際にデコード可能な形式にすることで、再生経路も実物の AVAudioPlayer で検証できる。
        static func makeFixtureWAVData(durationSeconds: Double = 12.0, sampleRate: Int = 8000) -> Data {
            let frameCount = Int(durationSeconds * Double(sampleRate))
            let dataSize = frameCount * 2
            var data = Data()
            data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
            appendLE32(&data, UInt32(36 + dataSize))
            data.append(contentsOf: [0x57, 0x41, 0x56, 0x45])
            data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])
            appendLE32(&data, 16)
            appendLE16(&data, 1)
            appendLE16(&data, 1)
            appendLE32(&data, UInt32(sampleRate))
            appendLE32(&data, UInt32(sampleRate * 2))
            appendLE16(&data, 2)
            appendLE16(&data, 16)
            data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
            appendLE32(&data, UInt32(dataSize))
            for frame in 0..<frameCount {
                let time = Double(frame) / Double(sampleRate)
                let sample = Int16(sin(2 * .pi * 440 * time) * 12000)
                appendLE16(&data, UInt16(bitPattern: sample))
            }
            return data
        }

        private static func appendLE32(_ data: inout Data, _ value: UInt32) {
            data.append(UInt8(value & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
            data.append(UInt8((value >> 16) & 0xFF))
            data.append(UInt8((value >> 24) & 0xFF))
        }

        private static func appendLE16(_ data: inout Data, _ value: UInt16) {
            data.append(UInt8(value & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
        }
    }

    /// 決定論的な結果を返す UI テスト用 Transcriber。
    /// 進捗イベントを実際に発火させることで、進捗表示の UI 経路も検証対象に含める。
    struct UITestFakeTranscriber: Transcriber {
        enum Mode: Sendable {
            case succeed
            case stall
        }

        let mode: Mode
        let sleepClock: any SleepClock

        static let fixtureSegmentsText = [
            "こんにちは、これはテスト音声です。",
            "文字起こしの結果が表示されています。",
            "セグメントをタップすると再生できます。",
        ]

        static let fixtureFullText = fixtureSegmentsText.joined(separator: "\n")

        static func fixtureSegments() -> [TranscriptSegment] {
            // 再生中状態の検証が終わるまで再生が終わらないよう、セグメント長は長めに取る。
            fixtureSegmentsText.enumerated().map { index, text in
                TranscriptSegment(
                    startTime: TimeInterval(index * 4),
                    endTime: TimeInterval((index + 1) * 4),
                    text: text
                )
            }
        }

        func transcribe(
            _ job: TranscriptionJob,
            progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
        ) async throws -> Transcript {
            progressHandler?(.make(phase: .loadingModel, fraction: 0, modelDisplayName: job.modelDisplayName))
            progressHandler?(
                .make(
                    phase: .transcribing,
                    fraction: 0.4,
                    modelDisplayName: job.modelDisplayName,
                    partialText: Self.fixtureSegmentsText[0]
                )
            )

            if mode == .stall {
                progressHandler?(
                    .make(
                        phase: .transcribing,
                        fraction: 0.7,
                        modelDisplayName: job.modelDisplayName,
                        partialText: Self.fixtureSegmentsText[0]
                    )
                )
                // キャンセル検証用に完了しない待機を行う。SleepClock 経由なので
                // Task キャンセルで CancellationError が伝播する。
                try await sleepClock.sleep(nanoseconds: 3_600_000_000_000)
                throw CancellationError()
            }

            return Transcript(
                sourceFileName: job.sourceFileName,
                language: job.languageID,
                createdAt: Date(),
                fullText: Self.fixtureFullText,
                segments: Self.fixtureSegments(),
                modelID: job.modelID
            )
        }

        func cancel(jobID: UUID) async {}
    }

    /// 全モデルがダウンロード済みとして振る舞う UI テスト用の可用性チェッカー。
    /// 実モデルなしで文字起こし開始ボタンを有効化するために使う。
    struct UITestFakeModelAvailability: ModelAvailabilityChecking {
        func isDownloaded(whisperKitModelName: String) -> Bool { true }
        func diskUsage(whisperKitModelName: String) -> Int64 { 1_000_000 }
    }

    /// Save panel のモーダル操作を介さず、アプリ管理の Exports ディレクトリへの保存先を返す。
    /// 実際の書き込み・トースト表示は本物の exportService が行うため、UI 経路の検証になる。
    struct UITestFakeSavePanelPresenter: SavePanelPresenting {
        func presentSavePanel(
            defaultFileName: String,
            allowedFileExtensions: [String],
            initialDirectoryURL: URL?
        ) -> URL? {
            let directory = AppDirectories.exportsDirectory
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(defaultFileName)
            try? FileManager.default.removeItem(at: url)
            return url
        }
    }
#endif
