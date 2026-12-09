import AVFoundation
import Speech
import Observation
import AliveCore

/// 名前を聞き取る音声認識（SpeechAnalyzer、iOS 26 以降）。
///
/// チームで決めた方針：
///   - アプリが前面にある間は、マイクを常に開いておく（裏に回ったら止める）
///   - 文字に変えるのは、人の声がした区間だけ（SpeechDetector）。静かな間の電池の消費を抑える
///   - 端末の中だけで認識する。録音は保存しない
///   - マイクの許可がない・日本語の認識モデルを用意できないときは、聞かずに動く（呼び名は「AL!VE」のまま）
///
/// 聞こえた言葉は onHeard で渡す（名前の判定は AliveEngine）。
/// スタート画面は、確定した言葉（finalText / finalCount）を見て名前を登録する。
@MainActor
@Observable
final class VoiceService {
    enum Status: Equatable {
        /// まだ何もしていない（マイクの許可を求める前など）
        case idle
        /// 日本語の認識モデルを確かめている・ダウンロードしている
        case preparing
        /// 聞ける状態だが、今は聞いていない（裏に回っているなど）
        case ready
        case listening
        /// マイクの許可がない
        case denied
        /// 日本語の認識が使えない・モデルを用意できなかった・マイクを開けなかった
        case unavailable
    }

    private(set) var status: Status = .idle
    /// 今聞こえている言葉（確定前を含む）
    private(set) var heardText = ""
    /// 最後に確定した言葉と、確定した回数（同じ言葉が続いても変化に気づけるように数える）
    private(set) var finalText = ""
    private(set) var finalCount = 0

    /// 聞こえるたび（確定前を含む）。反応したら markHandled を呼ぶ
    @ObservationIgnored var onHeard: (@MainActor (_ text: String) -> Void)?

    /// 前面にあって、聞きたいか
    @ObservationIgnored private var wanted = false
    /// 電話などで音声が止められている間 true
    @ObservationIgnored private var interrupted = false
    /// 聞き取りやすくするための言葉（呼び名）
    @ObservationIgnored private var hints: [String] = []
    @ObservationIgnored private var locale: Locale?
    @ObservationIgnored private var modelTask: Task<Bool, Never>?
    /// モデルを用意できなかった。自動ではやり直さない（前面に戻ったときと retry でやり直す）
    @ObservationIgnored private var modelFailed = false
    /// 開始・停止を順番に行うための列
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var session: ListenSession?
    @ObservationIgnored private var restartPending = false
    /// 最後に届いた言葉の終わりの時刻（秒。マイクを開いてからの音声の時刻）
    @ObservationIgnored private var lastHeardEnd: Double = 0
    /// ここまでの音声には反応済み。同じ呼びかけの「確定前」と「確定」で2回反応しないように、
    /// 始まりがこれより前の言葉は onHeard に渡さない
    @ObservationIgnored private var handledUntil: Double = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        observeAudioSession()
    }

    // MARK: マイクの許可

    static var micPermission: AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    static func requestMic() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: 外から呼ぶもの

    /// 前面にあるか（AliveEngine がアプリの状態に合わせて呼ぶ）
    func setWanted(_ v: Bool) {
        // 前面に戻ったら、前に失敗したモデルの用意もやり直す（通信できる場所に移ったかもしれない）
        if v && !wanted { modelFailed = false }
        wanted = v
        update()
    }

    /// うまくいかなかったときに、もう一度試す
    func retry() {
        modelFailed = false
        if status == .unavailable { status = .idle }
        update()
    }

    /// 聞き取りやすくする言葉を変える（名前を登録したとき）。
    /// 聞いている最中なら、マイクを開き直さずに差し替える（開き直すと一瞬止まるため）
    func setHints(_ words: [String]) {
        guard words != hints else { return }
        hints = words
        if let session {
            Task { await session.setHints(words) }
        }
    }

    /// 今届いている言葉に反応した。この言葉の続き（確定した結果など）では、もう反応させない
    func markHandled() {
        handledUntil = max(handledUntil, lastHeardEnd)
    }

    /// スタート画面で聞き直すとき、前の言葉を消す
    func clearHeard() {
        heardText = ""
        finalText = ""
    }

    /// 許可・モデル・前面かどうかを見て、聞くか止めるかを決め直す。
    /// マイクの許可を「設定」アプリで変えて戻ってきたときや、やり直すときにも呼ぶ
    func update() {
        let mic = Self.micPermission
        if mic == .denied {
            status = .denied
        } else if status == .denied {
            status = .idle
        }
        if wanted, mic == .granted, locale == nil, modelTask == nil, !modelFailed {
            Task { await prepareModel() }
        }
        schedule()
    }

    /// 日本語の認識モデルを用意する（無ければダウンロード。通信が必要）。マイクの許可は要らない
    @discardableResult
    func prepareModel() async -> Bool {
        if locale != nil { return true }
        if let running = modelTask { return await running.value }
        if status != .listening && status != .denied { status = .preparing }
        let task = Task<Bool, Never> { @MainActor in
            let found = await Self.installModel()
            self.modelTask = nil
            self.locale = found
            self.modelFailed = found == nil
            if found == nil {
                if self.status != .denied { self.status = .unavailable }
            } else if self.status == .preparing || self.status == .unavailable {
                self.status = .ready
            }
            self.update()
            return found != nil
        }
        modelTask = task
        return await task.value
    }

    // MARK: 開始・停止

    private var shouldListen: Bool {
        wanted && !interrupted && locale != nil && Self.micPermission == .granted
    }

    /// 開始・停止を、前の処理が終わってから行う
    private func schedule() {
        let previous = transition
        transition = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            if self.restartPending {
                self.restartPending = false
                await self.stopSession()
            }
            if self.shouldListen {
                if self.session == nil { await self.startSession() }
            } else if self.session != nil {
                await self.stopSession()
            }
        }
    }

    private func startSession() async {
        guard let locale else { return }
        let hints = hints
        let onResult: @Sendable (String, Double, Double, Bool) -> Void = { [weak self] text, start, end, isFinal in
            Task { @MainActor in self?.heard(text, start: start, end: end, isFinal: isFinal) }
        }
        // 音声の時刻はマイクを開くたびに 0 から数え直す
        lastHeardEnd = 0
        handledUntil = 0
        do {
            do {
                session = try await ListenSession.start(locale: locale, hints: hints, detectSpeech: true, onResult: onResult)
            } catch {
                // 声の区間の検出が使えない端末・OS でも、認識だけは動かす
                print("[voice] start with speech detector failed: \(error)")
                session = try await ListenSession.start(locale: locale, hints: hints, detectSpeech: false, onResult: onResult)
            }
            status = .listening
        } catch {
            print("[voice] start failed: \(error)")
            await ListenSession.releaseAudio()
            status = .unavailable
        }
    }

    private func stopSession() async {
        guard let s = session else { return }
        session = nil
        await s.stop()
        heardText = ""
        if status == .listening { status = .ready }
    }

    private func heard(_ text: String, start: Double, end: Double, isFinal: Bool) {
        guard session != nil else { return }
        heardText = text
        if isFinal {
            finalText = text
            finalCount += 1
        }
        lastHeardEnd = max(lastHeardEnd, end)
        guard start >= handledUntil else { return }
        onHeard?(text)
    }

    // MARK: 電話・ほかのアプリによる中断

    private func observeAudioSession() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                guard let self, let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                self.interrupted = type == .began
                if type == .ended { self.restartPending = true }
                self.schedule()
            }
        })
        // マイク・スピーカーの切り替えやメディアサービスの再起動のあとは、開き直す
        for name in [Notification.Name.AVAudioEngineConfigurationChange, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.session != nil else { return }
                    self.restartPending = true
                    self.schedule()
                }
            })
        }
    }

    // MARK: モデル

    nonisolated static func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
        // 確定前の言葉も早めに出す（名前を呼ばれてからの反応を速くする）
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    private nonisolated static func installModel() async -> Locale? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "ja-JP")) else {
            print("[voice] Japanese transcription is not supported")
            return nil
        }
        do {
            // すでに入っていれば nil が返る
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber(locale)]) {
                try await request.downloadAndInstall()
            }
            return locale
        } catch {
            print("[voice] model install failed: \(error)")
            return nil
        }
    }
}

/// マイクを開いて SpeechAnalyzer に流している1回分（開始から停止まで）。
/// マイクの音は別のスレッドで届くので、メインスレッドには置かない。
final class ListenSession: @unchecked Sendable {
    private let engine: AVAudioEngine
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let results: Task<Void, Never>

    private init(engine: AVAudioEngine, analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, results: Task<Void, Never>) {
        self.engine = engine
        self.analyzer = analyzer
        self.input = input
        self.results = results
    }

    enum Failure: Error { case noMicrophone, noFormat }

    static func start(
        locale: Locale,
        hints: [String],
        detectSpeech: Bool,
        onResult: @escaping @Sendable (_ text: String, _ start: Double, _ end: Double, _ isFinal: Bool) -> Void
    ) async throws -> ListenSession {
        // オーディオセッションの切り替えは時間がかかることがあるので、メインスレッドの外で行う
        try AudioService.useRecordSession()
        let transcriber = VoiceService.makeTranscriber(locale)
        var modules: [any SpeechModule] = [transcriber]
        if detectSpeech {
            // 人の声がした区間だけを文字に変える
            modules.insert(SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: false), at: 0)
        }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .processLifetime))

        let engine = AVAudioEngine()
        let node = engine.inputNode
        let micFormat = node.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0, micFormat.channelCount > 0 else { throw Failure.noMicrophone }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules, considering: micFormat) else {
            throw Failure.noFormat
        }
        try await analyzer.prepareToAnalyze(in: format)
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try await analyzer.setContext(context)
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        let converter = BufferConverter(from: micFormat, to: format)
        node.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buffer, _ in
            if let converted = converter.convert(buffer) {
                continuation.yield(AnalyzerInput(buffer: converted))
            }
        }
        engine.prepare()
        do {
            try engine.start()
            try await analyzer.start(inputSequence: stream)
        } catch {
            node.removeTap(onBus: 0)
            engine.stop()
            continuation.finish()
            await analyzer.cancelAndFinishNow()
            AudioService.useAmbientSession()
            throw error
        }

        let results = Task.detached {
            do {
                for try await r in transcriber.results {
                    onResult(String(r.text.characters), r.range.start.seconds, r.range.end.seconds, r.isFinal)
                }
            } catch {
                print("[voice] results ended: \(error)")
            }
        }
        return ListenSession(engine: engine, analyzer: analyzer, input: continuation, results: results)
    }

    func stop() async {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input.finish()
        await analyzer.cancelAndFinishNow()
        results.cancel()
        AudioService.useAmbientSession()
    }

    /// 聞き取りやすくする言葉を、聞いたまま差し替える
    func setHints(_ hints: [String]) async {
        let context = AnalysisContext()
        context.contextualStrings[.general] = hints
        do {
            try await analyzer.setContext(context)
        } catch {
            print("[voice] set context failed: \(error)")
        }
    }

    /// マイクを使わない間は、サイレントスイッチを尊重する設定に戻す（メインスレッドの外で）
    static func releaseAudio() async {
        AudioService.useAmbientSession()
    }
}

/// マイクの音を、認識に合う形式（サンプリング周波数など）に変える。マイクのスレッドで使う
private final class BufferConverter: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let output: AVAudioFormat

    init(from: AVAudioFormat, to: AVAudioFormat) {
        converter = from == to ? nil : AVAudioConverter(from: from, to: to)
        output = to
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0 else { return nil }
        return out
    }
}
