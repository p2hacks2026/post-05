import SwiftUI
import AliveCore

struct SettingsView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine
    @Environment(Router.self) private var router

    @State private var confirmReset = false
    @State private var voiceMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("音・振動")
                toggleRow("鳴き声・効果音", binding(\.soundEnabled))
                FlowRow {
                    ForEach(Options.volumes, id: \.self) { v in
                        Chip(label: "音量 \(Int(v * 100))%", selected: app.settings.volume == v) {
                            app.updateSettings { $0.volume = v }
                        }
                    }
                }
                note("iPhoneのサイレントモード中は鳴きません。")
                toggleRow("振動", binding(\.hapticsEnabled))

                SectionTitle("センサー感度")
                FlowRow {
                    ForEach(Sensitivity.allCases, id: \.self) { s in
                        Chip(label: s.label, selected: app.settings.sensitivity == s) {
                            app.updateSettings { $0.sensitivity = s }
                        }
                    }
                }
                note(engine.sensorAvailable == false
                     ? "この環境ではモーションセンサーを利用できません（デバッグ画面で疑似イベントを送れます）。"
                     : "誤って起きやすい場合は「鈍感」に、持ち上げに気づかない場合は「敏感」にしてください。")

                SectionTitle("声で起こす")
                Toggle(isOn: Binding(
                    get: { app.settings.voiceWakeEnabled },
                    set: { on in setVoiceWake(on) }
                )) {
                    Text("呼びかけで起きる").foregroundStyle(Palette.text)
                }
                .frame(minHeight: 52)
                note("ONにすると、AL!VE が眠っている間だけマイクで「起きて」「終わったよ」などの呼びかけを待ちます。起きている間やアプリを閉じている間は聞きません。音声は端末の中だけで処理し、録音は保存しません。")
                if let msg = voiceStatusText {
                    note(msg)
                }

                SectionTitle("AL!VEが自分から眠くなる間隔")
                FlowRow {
                    ForEach(Options.drowsyIntervalMin, id: \.self) { m in
                        Chip(label: "\(m)分", selected: app.settings.drowsyIntervalMin == m) {
                            app.updateSettings { $0.drowsyIntervalMin = m }
                        }
                    }
                }

                SectionTitle("集中時間の初期値")
                FlowRow {
                    ForEach(Options.focusPresetsMin, id: \.self) { m in
                        Chip(label: "\(m)分", selected: app.settings.defaultFocusMin == m) {
                            app.updateSettings { $0.defaultFocusMin = m }
                        }
                    }
                }

                SectionTitle("画面")
                toggleRow("ホームでも画面を点けたままにする", binding(\.keepAwakeOnHome))
                note("OFFにすると自動ロックで AL!VE の感覚（センサー）も止まります。机の上で眠らせたいときはONにしてください。集中中は常に点灯します。")

                #if DEBUG
                SectionTitle("開発者向け")
                FlowRow {
                    ForEach([1.0, 10, 60], id: \.self) { k in
                        Chip(label: "時間 ×\(Int(k))", selected: app.settings.debugTimeScale == k) {
                            app.updateSettings { $0.debugTimeScale = k }
                        }
                    }
                }
                note("眠くなる・深く眠るまでの時間を短縮します（DEBUG ビルドのみ）。")
                PrimaryButton(label: "デバッグ画面を開く", variant: .ghost) { router.push(.debug) }
                    .padding(.top, 10)
                #endif

                SectionTitle("データ")
                PrimaryButton(label: confirmReset ? "もう一度押すと全データを消去" : "記録・育成をリセット", variant: .danger) {
                    if !confirmReset {
                        confirmReset = true
                        return
                    }
                    app.resetAll()
                    confirmReset = false
                }
            }
            .padding(16)
            .padding(.bottom, 32)
        }
        .background(Palette.bgAwake)
    }

    private var voiceStatusText: String? {
        if let voiceMessage { return voiceMessage }
        guard app.settings.voiceWakeEnabled else { return nil }
        switch engine.voiceStatus {
        case .listening: return "いま聞いています（AL!VE が眠っています）。"
        case .notAuthorized: return "マイクまたは音声認識が許可されていません。iPhoneの「設定」から許可してください。"
        case .unavailable: return "この端末は端末内の音声認識に対応していないため、声では起こせません。タップで起こしてください。"
        case .failed(let m): return "マイクを開けませんでした（\(m)）"
        case .off: return nil
        }
    }

    private func setVoiceWake(_ on: Bool) {
        voiceMessage = nil
        guard on else {
            app.updateSettings { $0.voiceWakeEnabled = false }
            return
        }
        Task {
            let ok = await engine.enableVoiceWake()
            if !ok { voiceMessage = "マイクと音声認識の許可が必要です。iPhoneの「設定」から許可してください。" }
        }
    }

    private func binding(_ kp: WritableKeyPath<Settings, Bool>) -> Binding<Bool> {
        Binding(
            get: { app.settings[keyPath: kp] },
            set: { v in app.updateSettings { $0[keyPath: kp] = v } }
        )
    }

    private func toggleRow(_ label: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            Text(label).font(.system(size: 16)).foregroundStyle(Palette.text)
        }
        .frame(minHeight: 52)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Palette.textDim)
            .lineSpacing(4)
            .padding(.top, 8)
    }
}
