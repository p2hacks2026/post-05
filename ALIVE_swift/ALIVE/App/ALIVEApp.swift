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

struct RootView: View {
    var body: some View {
        HomeView()
            .tint(Palette.text)
    }
}
