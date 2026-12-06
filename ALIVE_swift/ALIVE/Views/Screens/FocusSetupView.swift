import SwiftUI
import AliveCore

/// 集中設定：時間・種別・関連タスクを選んで AL!VE を寝かしつける。
struct FocusSetupView: View {
    @Environment(AppStore.self) private var app
    @Environment(AliveEngine.self) private var engine
    @Environment(Router.self) private var router

    enum Length: Hashable {
        case preset(Int)
        case custom
        case debug
    }

    private static let debugSeconds = 10

    @State private var kind: SessionKind
    @State private var length: Length
    @State private var custom = "45"
    @State private var taskId: String?

    init(initialKind: SessionKind) {
        _kind = State(initialValue: initialKind)
        // 休息は短め。勉強は設定の初期値（View の外から読めないので onAppear で合わせる）
        _length = State(initialValue: .preset(initialKind == .rest ? 15 : 25))
    }

    private var customMin: Int? {
        guard let v = Int(custom), (1...240).contains(v) else { return nil }
        return v
    }

    private var plannedMs: Ms? {
        switch length {
        case .preset(let m): return Ms(m) * 60_000
        case .custom: return customMin.map { Ms($0) * 60_000 }
        case .debug: return Ms(Self.debugSeconds) * 1000
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("なにをする？")
                FlowRow {
                    Chip(label: "勉強・作業", selected: kind == .study) { kind = .study }
                    Chip(label: "休息（目を休める）", selected: kind == .rest) { kind = .rest }
                }
                if kind == .rest {
                    note("スマホを置いて、遠くを見たり目を閉じたりしよう。休息は勉強時間には加算されません。")
                }

                SectionTitle("時間")
                FlowRow {
                    ForEach(Options.focusPresetsMin, id: \.self) { m in
                        Chip(label: "\(m)分", selected: length == .preset(m)) { length = .preset(m) }
                    }
                    Chip(label: "任意", selected: length == .custom) { length = .custom }
                    #if DEBUG
                    Chip(label: "\(Self.debugSeconds)秒(DBG)", selected: length == .debug) { length = .debug }
                    #endif
                }
                if length == .custom {
                    HStack(spacing: 8) {
                        TextField("", text: $custom)
                            .keyboardType(.numberPad)
                            .font(.system(size: 18))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 14)
                            .frame(width: 90, height: Metrics.minTouch)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metrics.radiusSm))
                            .accessibilityLabel("集中時間（分）")
                            .onChange(of: custom) { _, v in
                                let digits = String(v.filter(\.isNumber).prefix(3))
                                if digits != v { custom = digits }
                            }
                        Text("分（1〜240）").foregroundStyle(Palette.textDim)
                    }
                    .padding(.top, 10)
                }

                if kind == .study {
                    SectionTitle("取り組むタスク（任意）")
                    let open = app.tasks.filter { !$0.done }
                    if open.isEmpty {
                        note("未完了のタスクはありません。")
                    } else {
                        FlowRow {
                            Chip(label: "なし", selected: taskId == nil) { taskId = nil }
                            ForEach(open.prefix(12)) { t in
                                Chip(label: "? \(t.title)", selected: taskId == t.id) { taskId = t.id }
                            }
                        }
                    }
                }

                Card {
                    Text("スタートすると AL!VE が眠ります。机に置いたまま、そっとしておいてね。持ち上げると起きちゃうよ。")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.textDim)
                        .lineSpacing(4)
                }
                .padding(.top, 28)

                PrimaryButton(label: "おやすみ、スタート", disabled: plannedMs == nil, action: start)
                    .padding(.top, 20)
            }
            .padding(16)
            .padding(.bottom, 32)
        }
        .background(Palette.bgAwake)
        .onAppear {
            if kind == .study, case .preset = length {
                length = .preset(app.settings.defaultFocusMin)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Palette.textDim)
            .lineSpacing(4)
            .padding(.top, 8)
    }

    private func start() {
        guard let ms = plannedMs else { return }
        app.startFocus(kind: kind, plannedMs: ms, taskId: kind == .study ? taskId : nil)
        engine.dispatch(.sessionStart(kind))
        router.replaceTop(with: .session)
    }
}
