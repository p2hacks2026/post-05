import SwiftUI
import AliveCore

@main
struct ALIVEApp: App {
    @State private var app: AppStore
    @State private var engine: AliveEngine
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = AppStore()
        #if DEBUG
        // 開発中だけ：-debugChoose YES なら、登録を済ませた端末でも顔を選ぶところから始める（実機で確かめるため）
        if UserDefaults.standard.bool(forKey: "debugChoose") { store.debugRestartOnboarding() }
        #endif
        _app = State(initialValue: store)
        _engine = State(initialValue: AliveEngine(app: store))
    }

    var body: some Scene {
        WindowGroup {
            // はじめて起動したときはスタート画面で名前を登録してから、基本画面へ
            Group {
                if app.onboarded {
                    RootView()
                        .transition(.opacity)
                } else {
                    OnboardingView()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.5), value: app.onboarded)
            .statusBarHidden(true)
            .environment(app)
            .environment(engine)
            // ユーザ固有の見た目（表情パーツの種類）
            .environment(\.faceLook, app.look)
            .preferredColorScheme(.dark)
            .onAppear { engine.start() }
            .onChange(of: scenePhase) { _, phase in
                engine.handle(scenePhase: phase)
            }
        }
    }
}
