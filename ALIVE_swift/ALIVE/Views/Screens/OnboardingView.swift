import SwiftUI
import AliveCore

/// スタート画面（はじめて起動したとき）。
///
///   1. 「静かな場所ですか？」→ ✓（この間に、日本語の認識モデルを裏で用意しておく）
///   2. ユーザのニックネームを入力する（みんなで作業するときに、近くの人の画面に浮かぶ。仕様書にない手順）
///   3. 眠っている AL!VE が登場し、名前を入力する（最初は「AL!VE」）
///   4. 読み方を確かめる（名前から推測した読み方が入っている。間違っていれば直す）
///   5. マイクの許可を求める
///   6. 「『◯◯』と呼んで起こしましょう」：読み方で聞き分け、合えば AL!VE がゆっくり起きて喜ぶ
///   7. 基本画面へ
///
/// 呼んでも何度か合わなければ、「読み方を直す」「このまま始める」を出す。
/// マイクの許可がないとき・音声の準備ができないとき・呼ばずに始めたときは、そのまま基本画面へ
/// （基本画面に移ってから喜ぶ。あとでマイクを許可すれば、その読み方で呼んで起こせる）。
///
/// スタート画面の AL!VE は見た目だけで、AliveEngine の状態は動かさない
/// （揺らしても反応せず、眠っていた時間や起こしたことは今日の睡眠画面に記録しない）。
struct OnboardingView: View {
    enum Step: Equatable {
        case quiet
        /// ユーザのニックネームを入力している
        case nickname
        /// 名前を入力している
        case naming
        /// 読み方を確かめている
        case reading
        /// マイクの許可を求めている
        case asking
        /// 名前を呼んで起こしてもらうのを待っている
        case listen
        /// 呼ばれて起きているところ（起きる → 喜ぶ → 基本画面へ）
        case waking
        /// マイクの許可がない
        case denied
        /// 音声の準備ができなかった（認識モデルを入れられない・マイクを開けない）
        case failed
    }

    @Environment(AliveEngine.self) private var engine
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var step: Step = .quiet
    /// 入力中のニックネーム
    @State private var nickname = ""
    /// 入力中の名前。最初は既定の名前（AL!VE）
    @State private var typed = CallName.standard.display
    /// 入力中の読み方。名前を決めたときに推測して入れる
    @State private var reading = ""
    @FocusState private var focused: Field?
    /// 聞き始めたときの、確定した言葉の数（それより後に確定した言葉を数える）
    @State private var finalSeen = 0
    /// 呼んでも読み方と合わなかった回数
    @State private var misses = 0
    /// 見た目だけの AL!VE の様子
    @State private var asleep = true
    @State private var emotion: Emotion = .neutral

    enum Field { case nickname, name, reading }

    /// 目がゆっくり開いて画面が明るくなるまで
    private static let wakeSec = 1.4
    /// この回数合わなければ、読み方を直すか、このまま始めるかを選べるようにする
    private static let missesBeforeHelp = 3
    /// ニックネームと名前の長さの上限（近くの人の画面に浮かべるため）
    private static let nameLimit = Flock.nameLimit
    /// 読み方の長さの上限（漢字の名前は読みが長くなる）
    private static let readingLimit = 16

    /// 読み方がかな（ひらがな・カタカナ・ー）だけで書かれているか
    private var readingIsKana: Bool { CallName.isKanaReading(reading) }
    /// 決めた名前と読み方。読み方がかなでなければ nil
    private var callName: CallName? {
        readingIsKana ? CallName.make(display: typed, spoken: reading) : nil
    }

    var body: some View {
        let voice = engine.voice
        let face = FaceDeriver.derive(emotion: emotion, sleep: asleep ? .light : .awake)
        let bg = face.asleep ? Palette.bgSleep : Palette.bgAwake

        // キーボードが出たら、その上に収まるように縮める
        GeometryReader { geo in
            let faceWidth = min((geo.size.width - 32) * 0.7, geo.size.height * 0.36, 420)
            VStack(spacing: 0) {
                Spacer(minLength: 16)
                if showsFace {
                    // スタート画面では揺らしても反応しないよう、仮想的な身体（物理）も止める
                    AliveFaceView(spec: face, width: faceWidth, bg: bg, physicsEnabled: false)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    Spacer(minLength: 16)
                }
                content
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 24)
                Spacer(minLength: 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(bg.ignoresSafeArea())
        .animation(.spring(response: 0.6, dampingFraction: 0.75), value: step)
        // 起きるときは、ゆっくり明るくなる
        .animation(.easeInOut(duration: Self.wakeSec), value: face.asleep)
        .onAppear {
            // ダウンロードが要るかもしれないので、静かな場所を探してもらっている間に始めておく
            Task { await voice.prepareModel() }
        }
        // 確定前の言葉でも、読み方と合えばすぐ起きる
        .onChange(of: voice.heardText) { _, text in
            if step == .listen, isCalled(text) { wake() }
        }
        // 言葉が確定しても読み方と合わなければ、合わなかったと数える
        .onChange(of: voice.finalCount) { _, count in
            guard step == .listen, count > finalSeen, !voice.finalText.isEmpty else { return }
            finalSeen = count
            if isCalled(voice.finalText) { wake() } else { misses += 1 }
        }
        .onChange(of: voice.status) { _, status in
            if step == .listen, status == .unavailable { step = .failed }
        }
        .onChange(of: scenePhase) { _, phase in
            // 「設定」アプリでマイクを許可して戻ってきた
            if phase == .active, step == .denied, VoiceService.micPermission == .granted {
                startListening()
            }
        }
    }

    private var showsFace: Bool {
        switch step {
        case .naming, .reading, .asking, .listen, .waking: return true
        default: return false
        }
    }

    // MARK: 各ステップ

    @ViewBuilder private var content: some View {
        switch step {
        case .quiet:
            VStack(spacing: 28) {
                title("静かな場所ですか？")
                message("AL!VE に名前を教えます。\nまわりが静かなところで始めてください。")
                Button { step = .nickname } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Palette.bgAwake)
                        .frame(width: 76, height: 76)
                        .background(Circle().fill(Palette.joy))
                }
                .accessibilityLabel("静かな場所です")
            }

        case .nickname:
            VStack(spacing: 20) {
                title("あなたのニックネームを\n教えてください")
                field($nickname, prompt: "ニックネーム", focus: .nickname, limit: Self.nameLimit, onSubmit: decideNickname)
                message("みんなで作業するときに、近くの人の画面に出ます。\nあとから設定画面で変えられます。")
                primaryButton("決定", action: decideNickname)
                    .disabled(trimmedNickname.isEmpty)
                    .opacity(trimmedNickname.isEmpty ? 0.4 : 1)
            }
            .onAppear { focused = .nickname }

        case .naming:
            VStack(spacing: 20) {
                title("名前をつけてください")
                field($typed, prompt: "名前", focus: .name, limit: Self.nameLimit, onSubmit: decideName)
                primaryButton("決定", action: decideName)
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(typed.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            }
            .onAppear { focused = .name }

        case .reading, .asking:
            VStack(spacing: 20) {
                title("「\(typed)」の読み方")
                field($reading, prompt: "よみがな", focus: .reading, limit: Self.readingLimit, onSubmit: decideReading)
                if !reading.isEmpty && !readingIsKana {
                    // 打った文字は消さない（日本語入力で漢字に変換した瞬間に消えると混乱するため）
                    Text("ひらがなかカタカナで入力してください")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.surprise)
                } else {
                    message("間違っていたら直してください。\nこの読み方で呼ぶと起きます。")
                }
                HStack(spacing: 12) {
                    secondaryButton("名前を直す") { step = .naming }
                    primaryButton("決定", action: decideReading)
                        .disabled(callName == nil)
                        .opacity(callName == nil ? 0.4 : 1)
                }
                .disabled(step == .asking)
            }
            .onAppear { focused = .reading }

        case .listen:
            VStack(spacing: 20) {
                title("「\(reading)」と呼んで起こしましょう")
                listeningStatus
                if misses >= Self.missesBeforeHelp {
                    message("うまく聞き取れないようです。")
                    HStack(spacing: 12) {
                        secondaryButton("読み方を直す") { step = .reading }
                        primaryButton("このまま始める") { finish(wokeHere: false) }
                    }
                } else {
                    skipButton("呼ばずに始める")
                }
            }

        case .waking:
            // 起きる様子を見てもらう間は、何も出さない
            Color.clear.frame(height: 120)

        case .denied:
            VStack(spacing: 20) {
                Image(systemName: "mic.slash")
                    .font(.system(size: 36))
                    .foregroundStyle(Palette.textDim)
                title("マイクが使えません")
                message("マイクを許可すると、「\(reading)」と呼んで起こせるようになります。")
                VStack(spacing: 12) {
                    primaryButton("設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    secondaryButton("このまま始める") { finish(wokeHere: false) }
                }
            }

        case .failed:
            VStack(spacing: 20) {
                Image(systemName: "waveform.slash")
                    .font(.system(size: 36))
                    .foregroundStyle(Palette.textDim)
                title("音声の準備ができませんでした")
                message("はじめて使うときは、通信できる場所で試してください。")
                VStack(spacing: 12) {
                    primaryButton("もう一度") {
                        engine.voice.retry()
                        startListening()
                    }
                    secondaryButton("このまま始める") { finish(wokeHere: false) }
                }
            }
        }
    }

    /// 聞いている様子。準備中ならそう伝える
    @ViewBuilder private var listeningStatus: some View {
        let voice = engine.voice
        if voice.status == .listening {
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .foregroundStyle(Palette.joy)
                    .symbolEffect(.pulse)
                Text(voice.heardText.isEmpty ? "聞いています…" : voice.heardText)
                    .foregroundStyle(voice.heardText.isEmpty ? Palette.textDim : Palette.text)
                    .lineLimit(1)
            }
            .font(.system(size: 17))
            .frame(minHeight: 28)
        } else {
            HStack(spacing: 10) {
                ProgressView().tint(Palette.textDim)
                Text("準備しています…")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.textDim)
            }
            .frame(minHeight: 28)
        }
    }

    // MARK: 動き

    /// 聞こえた言葉に、決めた読み方が含まれるか（基本画面と同じ判定）
    private func isCalled(_ text: String) -> Bool {
        guard let name = callName, !text.isEmpty else { return false }
        return NameMatcher(reading: NameReading.romaji(name.spoken)).matches(NameReading.romaji(text))
    }

    private var trimmedNickname: String {
        nickname.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// ニックネームを決めたら、AL!VE に名前をつける
    private func decideNickname() {
        guard step == .nickname, !trimmedNickname.isEmpty else { return }
        nickname = trimmedNickname
        step = .naming
    }

    /// 名前を決めたら、読み方を推測して確かめてもらう
    private func decideName() {
        guard step == .naming, !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        reading = NameReading.guessKana(typed)
        step = .reading
    }

    /// 読み方を決めたら、マイクの許可を求めて呼んでもらう
    private func decideReading() {
        guard step == .reading, callName != nil else { return }
        focused = nil
        step = .asking
        Task {
            switch VoiceService.micPermission {
            case .granted:
                startListening()
            case .denied:
                step = .denied
            default:
                if await VoiceService.requestMic() {
                    startListening()
                } else {
                    step = .denied
                }
            }
        }
    }

    private func startListening() {
        let voice = engine.voice
        voice.clearHeard()
        finalSeen = voice.finalCount
        misses = 0
        step = .listen
        voice.update()
        if voice.status == .unavailable { step = .failed }
    }

    /// 名前を呼ばれた：ゆっくり起きて、続けて喜んでから、基本画面へ
    private func wake() {
        step = .waking
        asleep = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.wakeSec * 1_000_000_000))
            emotion = .joy
            engine.express(.joy)
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            finish(wokeHere: true)
        }
    }

    /// wokeHere：スタート画面で呼んで起こしたか。起こしていなければ、基本画面に移ってから喜ぶ
    private func finish(wokeHere: Bool) {
        guard let name = callName else { return }
        let engine = engine
        engine.register(callName: name, nickname: trimmedNickname)
        guard !wokeHere else { return }
        // 基本画面に切り替わってから、名前を呼ばれて喜ぶ（切り替えの最中に反応すると動きが詰まって見える）
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            engine.dispatch(.calledByName)
        }
    }

    // MARK: 部品

    private func field(_ text: Binding<String>, prompt: String, focus: Field, limit: Int,
                       onSubmit: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundStyle(Palette.textFaint))
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Palette.text)
            .multilineTextAlignment(.center)
            .submitLabel(.done)
            .autocorrectionDisabled()
            .focused($focused, equals: focus)
            .onSubmit(onSubmit)
            .onChange(of: text.wrappedValue) { _, value in
                if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Palette.textFaint).frame(height: 1)
            }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(Palette.text)
            .multilineTextAlignment(.center)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Palette.textDim)
            .multilineTextAlignment(.center)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func primaryButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.bgAwake)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().fill(Palette.text))
        }
    }

    private func secondaryButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 17))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Capsule().stroke(Palette.textFaint, lineWidth: 1))
        }
    }

    private func skipButton(_ label: String) -> some View {
        Button(label) { finish(wokeHere: false) }
            .font(.system(size: 14))
            .foregroundStyle(Palette.textFaint)
            .padding(.top, 8)
    }
}
