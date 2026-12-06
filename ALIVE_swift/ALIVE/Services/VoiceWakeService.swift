import AVFoundation
import Speech
import AliveCore

/// 眠っている AL!VE を声で起こす（呼びかけ語の待ち受け）。
///
/// チームで決めた方針：
///   - マイクを開くのは「AL!VE が眠っている間」かつ「アプリが前面」かつ「設定で ON」のときだけ
///   - 端末内の音声認識だけを使う（端末が対応していなければ待ち受けない。音声を外部に送らない）
///   - 録音は保存しない。全文は使わず、決まった言葉が含まれるかだけを見る
///
/// iOS 26 以降では SpeechAnalyzer / SpeechTranscriber に置き換えると、
/// 長時間の連続認識を再起動なしで扱える（下の restart の処理が不要になる）。
@MainActor
final class VoiceWakeService {
    enum Status: Equatable {
        case off
        case listening
        case notAuthorized
        /// 端末内認識に対応していない・認識器が使えない
        case unavailable
        case failed(String)
    }

    var onWake: (@MainActor () -> Void)?
    private(set) var status: Status = .off {
        didSet { if oldValue != status { onStatusChange?(status) } }
    }
    var onStatusChange: (@MainActor (Status) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let matcher = WakeWordMatcher()
    /// 待ち受けを続けたいか（認識が途切れたら自動で再開する）
    private var wanted = false
    private var restartTask: Task<Void, Never>?

    // MARK: 権限

    static var isAuthorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVAudioApplication.shared.recordPermission == .granted
    }

    /// 設定で ON にしたときに一度だけ呼ぶ
    static func requestAuthorization() async -> Bool {
        let speech = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    // MARK: 開始・停止

    /// 待ち受けるべきかどうかを渡す。状態が変わったときだけ実際に開始・停止する
    func setWanted(_ v: Bool) {
        wanted = v
        if v { start() } else { stop() }
    }

    private func start() {
        guard wanted, task == nil else { return }
        guard Self.isAuthorized else {
            status = .notAuthorized
            return
        }
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            status = .unavailable
            return
        }

        do {
            try AudioService.useRecordSession()

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            req.requiresOnDeviceRecognition = true
            req.contextualStrings = matcher.contextualStrings
            request = req

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString ?? ""
                let isFinal = result?.isFinal ?? false
                let failed = error != nil
                Task { @MainActor in
                    self?.handle(text: text, isFinal: isFinal, failed: failed)
                }
            }
            status = .listening
        } catch {
            teardown()
            status = .failed(error.localizedDescription)
        }
    }

    private func stop() {
        restartTask?.cancel()
        restartTask = nil
        let wasRunning = task != nil
        teardown()
        if wasRunning { AudioService.useAmbientSession() }
        status = .off
    }

    private func teardown() {
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
    }

    private func handle(text: String, isFinal: Bool, failed: Bool) {
        guard wanted else { return }
        if matcher.matches(text) {
            // 呼ばれた：待ち受けをやめてから知らせる（起きた後の鳴き声を拾わないように）
            wanted = false
            stop()
            onWake?()
            return
        }
        if isFinal || failed {
            // 認識は一定時間で区切られるので、少し待ってから聞き直す
            teardown()
            restartTask?.cancel()
            restartTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, self.wanted else { return }
                self.start()
            }
        }
    }
}
