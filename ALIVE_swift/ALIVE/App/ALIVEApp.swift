import SwiftUI
import AliveCore

@main
struct ALIVEApp: App {
    @State private var app: AppStore
    @State private var engine: AliveEngine
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = AppStore()
        _app = State(initialValue: store)
        _engine = State(initialValue: AliveEngine(app: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(engine)
                .preferredColorScheme(.dark)
                .onAppear { engine.start() }
                .onChange(of: scenePhase) { _, phase in
                    engine.handle(scenePhase: phase)
                }
        }
    }
}

/// 画面の行き先
enum Route: Hashable {
    case focus(SessionKind)
    case session
    case tasks
    case records
    case settings
    case debug
}

@MainActor
@Observable
final class Router {
    var path: [Route] = []

    func push(_ r: Route) { path.append(r) }

    /// 今の画面を置き換える（集中の準備 → 睡眠画面）
    func replaceTop(with r: Route) {
        if !path.isEmpty { path.removeLast() }
        path.append(r)
    }

    func goHome() { path.removeAll() }
}

struct RootView: View {
    @State private var router = Router()

    var body: some View {
        NavigationStack(path: $router.path) {
            HomeView()
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                        .toolbarBackground(Palette.bgAwake, for: .navigationBar)
                        .toolbarBackground(.visible, for: .navigationBar)
                        .toolbarColorScheme(.dark, for: .navigationBar)
                }
        }
        .environment(router)
        .tint(Palette.text)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .focus(let kind):
            FocusSetupView(initialKind: kind).navigationTitle("集中の準備")
        case .session:
            SessionView()
        case .tasks:
            TasksView().navigationTitle("タスク")
        case .records:
            RecordsView().navigationTitle("記録")
        case .settings:
            SettingsView().navigationTitle("設定")
        case .debug:
            DebugView().navigationTitle("デバッグ")
        }
    }
}
