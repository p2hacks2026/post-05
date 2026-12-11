import SwiftUI
import AliveCore

/// 基本画面の上に、設定画面と今日の睡眠画面を重ねる。
///
/// 位置や方向はすべて「顔の座標」（AL!VE の顔にとっての上下左右）で考える。
/// 端末を横にして顔が向きを直したら、スワイプの方向も、開く画面の向きも顔に合わせて回る。
/// アプリ自体は縦向きに固定したままで、iOS の画面回転は使わない。
///
/// 設定画面は「端末の上端の側」から出てくる。今日の睡眠画面はその反対側から。
/// | 端末の向き | 設定画面（ユーザから見て） | 今日の睡眠画面 |
/// |---|---|---|
/// | 縦・逆さ | 上から（上から下へスワイプ） | 下から（下から上へ） |
/// | 左に倒す | 左から（左から右へ） | 右から（右から左へ） |
/// | 右に倒す | 右から（右から左へ） | 左から（左から右へ） |
/// 閉じるときは、開くときと逆向きにスワイプする。
/// （逆さのときは上端が下を向くが、縦と同じく顔にとっての上から出す）
///
/// 開いた画面は画面の6割ほどにとどめ、残りに AL!VE が見える。
/// AL!VE は画面に押されて反対側へずれ、出てきた画面のほうを見る（FacePeek）。
///
/// 設定画面・今日の睡眠画面を開いている間は、顔も画面も回らない。閉じたら今の向きに合わせて回る。
/// そのため顔の向き（AliveFaceView）は engine から直接ではなく、ここから faceOrientation で渡す。
///
/// 画面に下地は付けず、文字とトグルだけが滑り込んでくる。画面が出てくる辺の側には
/// 矢印とマーク（設定画面は歯車、今日の睡眠画面は Zzz）があり、開いている間は矢印が閉じる向きを指す。
/// 閉じている間も矢印とマークは辺に残っていて、基本画面をタップしたときや画面を閉じたときに
/// 数秒だけ見せる（スワイプの目印。矢印は開く向きを指して揺れる）。
struct RootView: View {
    enum Panel { case settings, sleepToday }

    @Environment(AliveEngine.self) private var engine

    /// 開いている画面。nil なら基本画面
    @State private var panel: Panel?
    /// 画面が開いた回数（開くたびに、中身が揺れながら出てくる）
    @State private var settingsSwing = 0
    @State private var sleepSwing = 0
    /// 指の動き（顔の座標で、設定画面が開く向きの成分。設定画面が開く向き・睡眠画面が閉じる向きが正）
    @State private var dragS: CGFloat = 0
    /// 今のスワイプの情報（始めた位置・そのときの顔の向き・開閉の向きのスワイプか）
    @State private var drag: DragStart?
    @GestureState private var isDragging = false
    /// スワイプの目印を出しているか。出すたびに数え直して、最後に出してから hintHold 秒で消す
    @State private var showHints = false
    @State private var hintRequests = 0
    @State private var hintHold: Double = 0

    /// みんなで作業しているときの知らせを出しているか
    @State private var noticeShown = false

    /// 表示している向き（顔と画面で共通）。engine の向きに、閉じている間だけ追いつく
    @State private var orientation: FaceOrientation = .portrait
    @State private var orientDeg: Double = 0

    private struct DragStart {
        var location: CGPoint
        var orientation: FaceOrientation
        /// nil: まだ決めていない / true: 開閉の向きのスワイプ / false: それと直角なので無視（顔の上なら、なでる）
        var onAxis: Bool?
    }

    /// 開いた画面の大きさ（開く向きの長さに対する割合）
    private static let panelRatio: CGFloat = 0.6
    /// 指を離したとき、開く画面の長さのこの割合以上動いていれば開く・閉じる
    private static let commitRatio: CGFloat = 0.3
    /// スワイプの目印を出しておく時間 (秒)。タップしたとき
    private static let hintSecondsAfterTap: Double = 2.5
    /// 同じく、設定画面・今日の睡眠画面を閉じて基本画面に戻ったとき
    private static let hintSecondsAfterClose: Double = 1.5
    /// 開閉の向きかどうかを決めるまでに動く距離 (pt)
    static let axisDecisionDistance: CGFloat = 12
    private static let settle = Animation.spring(response: 0.38, dampingFraction: 0.9)
    /// 画面が開くとき：少し行き過ぎてから戻る
    private static let open = Animation.spring(response: 0.5, dampingFraction: 0.62)

    var body: some View {
        // 画面全体を基準に並べる（顔をちょうど真ん中に置き、回転の中心も画面の中心にするため）。
        // ノッチ・ホームバーの余白は、safeAreaInsets から各画面に付け直す
        GeometryReader { outer in
          let insets = outer.safeAreaInsets // 余白は、余白を守る外側で読む
          GeometryReader { geo in
            let screen = geo.size
            ZStack {
                HomeView()
                    .environment(\.facePeek, facePeek(screen: screen, insets: insets))
                    .environment(\.faceOrientation, orientation)
                panels(screen: screen, insets: insets)
            }
            .frame(width: screen.width, height: screen.height)
            .simultaneousGesture(swipe(screen: screen, insets: insets))
            // 顔をなでる反応（HomeView）と同時に、スワイプの目印を出す
            .simultaneousGesture(TapGesture().onEnded {
                guard panel == nil else { return }
                if showHints {
                    // 出ている間にタップしたら、すばやく消す
                    hideHints(duration: 0.2)
                } else {
                    flashHints(for: Self.hintSecondsAfterTap)
                }
            })
          }
          .ignoresSafeArea()
        }
        // キーボード（設定画面のニックネーム）が出ても余白に数えない。
        // 数えると safeAreaInsets の下がキーボードの高さだけ増え、画面の大きさや顔の位置がすべて崩れる
        .ignoresSafeArea(.keyboard)
        .tint(Palette.text)
        // 集中の邪魔にならないよう、時刻・Wi-Fi・電池などのステータスバーは出さない
        .statusBarHidden(true)
        .onAppear {
            orientation = engine.alive.orientation
            orientDeg = orientation.degrees
            #if DEBUG
            // 開発中だけ：起動オプション -debugPanel sleepToday（settings）で、その画面を開いた状態で始める（シミュレータで確かめるため）
            switch UserDefaults.standard.string(forKey: "debugPanel") {
            case "sleepToday": panel = .sleepToday
            case "settings": panel = .settings
            default: break
            }
            #endif
        }
        .onChange(of: engine.alive.orientation) { _, next in
            // 画面を開いている間は回らない（閉じたときに追いつく）
            if panel == nil { rotate(to: next) }
        }
        .task(id: hintRequests) {
            guard hintRequests > 0 else { return }
            try? await Task.sleep(for: .seconds(hintHold))
            guard !Task.isCancelled else { return }
            hideHints(duration: 0.6)
        }
        .onChange(of: panel) { prev, next in
            if next != nil {
                showHints = false
            } else if prev != nil {
                // 閉じて戻ってきたら、どちらへスワイプすれば開くかを少しだけ見せる
                flashHints(for: Self.hintSecondsAfterClose)
            }
        }
        .task(id: panel == nil) {
            // 閉じ終わってから、開いている間に変わった向きへ回る
            guard panel == nil, orientation != engine.alive.orientation else { return }
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled, panel == nil else { return }
            rotate(to: engine.alive.orientation)
        }
        .task(id: engine.groupNotice?.seq) {
            // みんなで作業しているときの知らせを、少しの間だけ出す
            guard engine.groupNotice != nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { noticeShown = true }
            try? await Task.sleep(for: .seconds(AliveEngine.noticeSeconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.6)) { noticeShown = false }
        }
        .onChange(of: engine.closePanelsSeq) { _, _ in
            // 「近くの AL!VE を探す」を ON にしたら、設定画面を閉じて顔のまわりの名前を見てもらう
            guard panel != nil else { return }
            withAnimation(Self.settle) {
                panel = nil
                dragS = 0
            }
        }
        .onChange(of: isDragging) { _, dragging in
            // スワイプが途中で取り消されたとき（onEnded が呼ばれない）に元へ戻す
            if !dragging, dragS != 0 {
                withAnimation(Self.settle) { dragS = 0 }
            }
        }
    }

    // MARK: 向き

    /// 近い方向へ、顔（AliveFaceView）と同じばねで回る
    private func rotate(to next: FaceOrientation) {
        guard next != orientation else { return }
        let cur = orientDeg
        let delta = ((next.degrees - cur).truncatingRemainder(dividingBy: 360) + 540)
            .truncatingRemainder(dividingBy: 360) - 180
        // 並べ方（どの辺に画面を置くか）は一瞬で切り替える。アニメーションさせると、
        // 閉じて待っている画面が新しい辺へ移る途中で、画面を横切って見えてしまう
        orientation = next
        // 回転だけをアニメーションさせる
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 120, damping: 9)) {
            orientDeg = cur + delta
        }
    }

    /// 設定画面が出てくる辺（顔の座標）。端末の上端の側
    private static func settingsEdge(_ o: FaceOrientation) -> Edge {
        switch o {
        case .portrait, .upsideDown: return .top
        case .left: return .leading // 上端が左を向いている
        case .right: return .trailing // 上端が右を向いている
        }
    }

    // MARK: スワイプの目印

    /// 目印を出し、seconds 秒後に消す（すでに出ていれば、消えるまでの時間を数え直す）
    private func flashHints(for seconds: Double) {
        withAnimation(.easeOut(duration: 0.25)) { showHints = true }
        hintHold = seconds
        hintRequests += 1
    }

    /// スッと消す（待っている消す予定は、次に出すときに数え直されるので放っておいてよい）
    private func hideHints(duration: Double) {
        guard showHints else { return }
        withAnimation(.easeOut(duration: duration)) { showHints = false }
    }

    // MARK: 画面の重ね方
    //
    // 画面には下地を付けず、文字とトグルだけが滑り込んでくる。
    // 画面が出てくる辺の側に「矢印・マーク（歯車 / Zzz）」があり、中身はその内側に続く。
    // 閉じている間も矢印とマークだけは辺に残して待たせ、タップしたときにだけ見せる（スワイプの目印）。
    // スワイプすると、そのマークが中身を引き連れて出てくる。

    /// 画面がどこまで動くか（顔の座標で、開く向きに沿った長さ）
    private struct PanelMetrics {
        /// 開いたときの画面の長さ
        var length: CGFloat
        /// 閉じているときに辺に残る長さ（余白 + 矢印とマーク）
        var peek: CGFloat
        /// 開閉で動く距離
        var travel: CGFloat { length - peek }
    }

    /// 矢印とマークを並べる長さ（開く向きに沿って）
    private static let markLength: CGFloat = 64
    /// 辺と矢印の間のすき間
    private static let edgeMargin: CGFloat = 12

    private func metrics(screen: CGSize, insets: EdgeInsets, _ o: FaceOrientation) -> PanelMetrics {
        let edge = Self.settingsEdge(o)
        let length = Self.size(Self.faceSize(screen, o), along: edge) * Self.panelRatio
        // 余白は辺ごとに違う（ノッチ側とホームバー側）ので、大きいほうに合わせて両方の画面で揃える
        let pad = Self.faceInsets(insets, o)
        let edgePad = max(Self.inset(pad, edge), Self.inset(pad, edge.opposite))
        return PanelMetrics(length: length, peek: edgePad + Self.edgeMargin + Self.markLength)
    }

    /// 画面の位置（開く向きに沿った距離）。0 で開ききった状態、設定画面は -travel・睡眠画面は +travel で閉じた状態
    private func panelOffsets(travel t: CGFloat) -> (settings: CGFloat, sleep: CGFloat) {
        let settings: CGFloat = switch panel {
        case .settings: max(-t, min(0, dragS))
        case nil: -t + min(t, max(0, dragS))
        case .sleepToday: -t
        }
        let sleep: CGFloat = switch panel {
        case .sleepToday: min(t, max(0, dragS))
        case nil: t + max(-t, min(0, dragS))
        case .settings: t
        }
        return (settings, sleep)
    }

    /// AL!VE がどれだけ押されているか。画面の出ている割合に合わせる
    private func facePeek(screen: CGSize, insets: EdgeInsets) -> FacePeek {
        let edge = Self.settingsEdge(orientation)
        let len = Self.size(Self.faceSize(screen, orientation), along: edge)
        let m = metrics(screen: screen, insets: insets, orientation)
        let o = panelOffsets(travel: m.travel)
        let settingsShown = 1 + o.settings / m.travel // 設定画面の出ている割合 0...1
        let sleepShown = 1 - o.sleep / m.travel // 睡眠画面の出ている割合 0...1
        // 開ききったら、空いている場所（長さ len - length）の真ん中に顔が来る
        return FacePeek(amount: settingsShown - sleepShown, direction: edge.inward,
                        shift: m.length / 2, room: len - m.length)
    }

    /// 顔の向きに合わせて回した入れ物の中に、2つの画面を置く
    private func panels(screen: CGSize, insets: EdgeInsets) -> some View {
        let size = Self.faceSize(screen, orientation)
        let pad = Self.faceInsets(insets, orientation)
        let sEdge = Self.settingsEdge(orientation)
        let m = metrics(screen: screen, insets: insets, orientation)
        let o = panelOffsets(travel: m.travel)
        let settingsShown = 1 + o.settings / m.travel
        let sleepShown = 1 - o.sleep / m.travel
        // 閉じている間の矢印とマークは、目印を出しているときだけ見せる
        let hinting = showHints && panel == nil && dragS == 0

        return ZStack {
            panelView(SettingsView(), mark: Image(systemName: "gearshape.fill").font(.system(size: 20)),
                      at: sEdge, size: size, metrics: m, pad: pad, shown: settingsShown, hinting: hinting,
                      swing: settingsSwing)
                .accessibilityHidden(panel != .settings)
            panelView(SleepTodayView(opened: panel == .sleepToday), mark: Image(systemName: "zzz").font(.system(size: 20, weight: .semibold)),
                      at: sEdge.opposite, size: size, metrics: m, pad: pad, shown: sleepShown, hinting: hinting,
                      swing: sleepSwing)
                .accessibilityHidden(panel != .sleepToday)
            groupOverlay(pad: pad, hinting: hinting)
        }
        .frame(width: size.width, height: size.height)
        .rotationEffect(.degrees(orientDeg))
        .frame(width: screen.width, height: screen.height)
    }

    /// 辺 edge に沿って置く画面（下地は付けない）。
    /// 辺の側に矢印とマークを固定して置き、中身はそのすぐ内側から、マークの下をくぐって出てくる。
    /// - shown: 出ている割合 0...1。矢印は 0 で開く向き（内向き）、1 で閉じる向き（外向き）を指す
    /// - swing: 変わるたびに、中身が辺を支点にぶら下がった看板のように揺れてから止まる（開いたとき）
    private func panelView(_ content: some View, mark: some View, at edge: Edge, size: CGSize,
                           metrics m: PanelMetrics, pad: EdgeInsets, shown: CGFloat, hinting: Bool,
                           swing: Int) -> some View {
        let horizontal = edge == .leading || edge == .trailing
        var sidePad = pad // 中身の左右（開く向きと直角の向き）の余白だけ使う
        if horizontal { sidePad.leading = 0; sidePad.trailing = 0 } else { sidePad.top = 0; sidePad.bottom = 0 }
        let edgePad = m.peek - Self.markLength - Self.edgeMargin
        // 出ている間はマークを見せる。閉じている間は目印を出しているときだけ
        let marksVisible = shown > 0.001 || hinting

        let marks = Self.edgeStack(edge, spacing: 6,
                                   NudgingChevron(direction: edge.inward, flip: shown, nudging: hinting && shown < 0.001),
                                   mark)
            .foregroundStyle(Palette.textDim)
            .padding(Edge.Set(edge), edgePad + Self.edgeMargin)
            .frame(width: horizontal ? m.peek : nil, height: horizontal ? nil : m.peek, alignment: edge.alignment)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
            .opacity(marksVisible ? 1 : 0)
            .accessibilityHidden(true)

        // 中身の通り道（マークの内側、長さ travel）。閉じている間は辺の側へずれて、通り道の外に隠れる
        let w = horizontal ? m.travel : size.width
        let h = horizontal ? size.height : m.travel
        let slide = (shown - 1) * m.travel
        let inward = edge.inward
        let body = content
            .padding(sidePad)
            .frame(width: w, height: h)
            .keyframeAnimator(initialValue: 0.0, trigger: swing) { view, angle in
                view.rotationEffect(.degrees(angle), anchor: Self.anchor(edge))
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(0, duration: 0.1)
                    CubicKeyframe(3.5, duration: 0.18)
                    CubicKeyframe(-2.6, duration: 0.22)
                    CubicKeyframe(1.5, duration: 0.22)
                    CubicKeyframe(-0.7, duration: 0.2)
                    CubicKeyframe(0, duration: 0.2)
                }
            }
            .offset(x: inward.dx * slide, y: inward.dy * slide)
            .frame(width: w, height: h)
            .clipped()
            .padding(Edge.Set(edge), m.peek)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)

        return ZStack { marks; body }
    }

    // MARK: みんなで作業

    /// 近くの人の名前（顔のまわりに浮かぶ）、知らせ（顔にとっての上のほうに、文字だけ）と、
    /// 参加人数のマーク（タップしたときだけ。顔にとっての右上）
    private func groupOverlay(pad: EdgeInsets, hinting: Bool) -> some View {
        let count = engine.group.members.count
        return ZStack {
            // 近くの人の名前（画面を開いている間は出さない）
            PairingBubblesView(bubbles: panel == nil ? engine.group.bubbles : [],
                               farewell: engine.group.farewell,
                               onTap: { engine.tapBubble($0) })
            if noticeShown, let notice = engine.groupNotice {
                // 1行に収まらなければ「の」「が」の後で折り返す（言葉の途中で切れないように）
                ViewThatFits(in: .horizontal) {
                    Text(notice.text).fixedSize()
                    VStack(spacing: 4) {
                        Text((notice.owner ?? "") + notice.name).fixedSize()
                        Text(notice.predicate).fixedSize()
                    }
                    VStack(spacing: 4) {
                        if let owner = notice.owner { Text(owner) }
                        Text(notice.name)
                        Text(notice.predicate)
                    }
                }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(notice.text)
                    .padding(.horizontal, 24)
                    .padding(.top, pad.top + Self.edgeMargin + Self.markLength + 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 5) {
                Image(systemName: "person.2.fill").font(.system(size: 15))
                Text("\(count + 1)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Palette.textDim)
            .padding(.top, pad.top + Self.edgeMargin + 4)
            .padding(.trailing, pad.trailing + 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .opacity(hinting && count > 0 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityLabel("\(count + 1)人でみんなで作業しています")
            .accessibilityHidden(count == 0)
        }
    }

    /// 辺 edge の真ん中（揺れの支点）
    nonisolated private static func anchor(_ edge: Edge) -> UnitPoint {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        }
    }

    /// 辺 edge の側から first → second の順に並べる
    private static func edgeStack(_ edge: Edge, spacing: CGFloat, _ first: some View, _ second: some View) -> AnyView {
        switch edge {
        case .top: return AnyView(VStack(spacing: spacing) { first; second })
        case .bottom: return AnyView(VStack(spacing: spacing) { second; first })
        case .leading: return AnyView(HStack(spacing: spacing) { first; second })
        case .trailing: return AnyView(HStack(spacing: spacing) { second; first })
        }
    }

    private static func inset(_ i: EdgeInsets, _ edge: Edge) -> CGFloat {
        switch edge {
        case .top: return i.top
        case .bottom: return i.bottom
        case .leading: return i.leading
        case .trailing: return i.trailing
        }
    }

    /// 辺 edge から内側へ向かう長さ（上下の辺なら高さ、左右の辺なら幅）
    private static func size(_ s: CGSize, along edge: Edge) -> CGFloat {
        switch edge {
        case .top, .bottom: return s.height
        case .leading, .trailing: return s.width
        }
    }

    /// 顔の座標で見た画面の大きさ（横向きなら幅と高さが入れ替わる）
    private static func faceSize(_ screen: CGSize, _ o: FaceOrientation) -> CGSize {
        switch o {
        case .portrait, .upsideDown: return screen
        case .left, .right: return CGSize(width: screen.height, height: screen.width)
        }
    }

    /// 顔の座標で見た余白（ノッチ・ホームバーの位置も回る）
    private static func faceInsets(_ i: EdgeInsets, _ o: FaceOrientation) -> EdgeInsets {
        switch o {
        case .portrait:
            return i
        case .upsideDown:
            return EdgeInsets(top: i.bottom, leading: i.trailing, bottom: i.top, trailing: i.leading)
        case .left: // 顔は時計回りに90°。顔の上は画面の右
            return EdgeInsets(top: i.trailing, leading: i.top, bottom: i.leading, trailing: i.bottom)
        case .right: // 顔は反時計回りに90°。顔の上は画面の左
            return EdgeInsets(top: i.leading, leading: i.bottom, bottom: i.trailing, trailing: i.top)
        }
    }

    // MARK: スワイプ

    /// 画面の座標の動きを、顔の座標の動きに直す
    static func toFace(_ v: CGSize, _ o: FaceOrientation) -> CGSize {
        let th = o.degrees * Double.pi / 180
        let c = CGFloat(cos(th)), s = CGFloat(sin(th))
        return CGSize(width: v.width * c + v.height * s, height: -v.width * s + v.height * c)
    }

    /// 指の動きを、開閉の向きの成分（along）とそれと直角な成分（across）に分ける
    static func split(_ v: CGSize, _ o: FaceOrientation) -> (along: CGFloat, across: CGFloat) {
        let t = toFace(v, o)
        let d = settingsEdge(o).inward
        return (t.width * d.dx + t.height * d.dy, -t.width * d.dy + t.height * d.dx)
    }

    private func swipe(screen: CGSize, insets: EdgeInsets) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { v in
                // 新しいスワイプなら、始めたときの顔の向きを覚えておく（途中で向きが変わっても使い続ける）
                if drag?.location != v.startLocation {
                    // 顔の上から始めても、開閉の向きなら画面を開く（直角の向きは、AliveFaceView がなでるとして数える）
                    drag = DragStart(location: v.startLocation, orientation: orientation, onAxis: nil)
                }
                guard var d = drag else { return }
                let m = Self.split(v.translation, d.orientation)
                if d.onAxis == nil, hypot(m.along, m.across) >= Self.axisDecisionDistance {
                    d.onAxis = abs(m.along) > abs(m.across)
                    drag = d
                }
                guard d.onAxis == true else { return }
                let t = metrics(screen: screen, insets: insets, d.orientation).travel
                dragS = max(-t, min(t, m.along))
            }
            .onEnded { v in
                let d = drag
                drag = nil
                guard let d, d.onAxis == true else {
                    withAnimation(Self.settle) { dragS = 0 }
                    return
                }
                let p = metrics(screen: screen, insets: insets, d.orientation).travel
                let moved = Self.split(v.translation, d.orientation).along
                let predicted = Self.split(v.predictedEndTranslation, d.orientation).along
                // 十分動かしたか、勢いよく払ったら確定
                let towardSettings = moved > p * Self.commitRatio || predicted > p * 0.6
                let towardSleep = moved < -p * Self.commitRatio || predicted < -p * 0.6

                var next = panel
                switch panel {
                case nil:
                    if towardSettings { next = .settings } else if towardSleep { next = .sleepToday }
                case .settings:
                    if towardSleep { next = nil }
                case .sleepToday:
                    if towardSettings { next = nil }
                }
                let opening = panel == nil && next != nil
                withAnimation(opening ? Self.open : Self.settle) {
                    panel = next
                    dragS = 0
                }
                // 開いたら、中身が出てくる辺を支点に揺れる
                if opening {
                    if next == .settings { settingsSwing += 1 } else { sleepSwing += 1 }
                }
            }
    }
}

extension Edge {
    var opposite: Edge {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .leading: return .trailing
        case .trailing: return .leading
        }
    }

    /// この辺から内側へ向かう単位ベクトル（顔の座標。y は下向きが正）
    var inward: CGVector {
        switch self {
        case .top: return CGVector(dx: 0, dy: 1)
        case .bottom: return CGVector(dx: 0, dy: -1)
        case .leading: return CGVector(dx: 1, dy: 0)
        case .trailing: return CGVector(dx: -1, dy: 0)
        }
    }

    var alignment: Alignment {
        switch self {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        }
    }
}

/// 設定画面・今日の睡眠画面に押されて、AL!VE がずれる量（顔の座標）
struct FacePeek: Equatable {
    /// -1...1。プラスは設定画面が出ている、マイナスは睡眠画面が出ている
    var amount: CGFloat = 0
    /// 設定画面が開くときに AL!VE が押される向き（単位ベクトル）。AL!VE はこの逆、画面のほうを見る
    var direction = CGVector(dx: 0, dy: 1)
    /// amount が ±1 のときに、顔の中心をずらす距離 (pt)
    var shift: CGFloat = 0
    /// amount が ±1 のときに、顔が収まるべき長さ（direction に沿った長さ, pt）
    var room: CGFloat = .infinity
}

extension EnvironmentValues {
    /// ユーザ固有の見た目（表情パーツの種類）。ALIVEApp が AppStore から渡す
    @Entry var faceLook = FaceLook.classic
    @Entry var facePeek = FacePeek()
    /// 顔を表示する向き。RootView が engine の向きから決める（画面を開いている間は止める）
    @Entry var faceOrientation: FaceOrientation = .portrait
}

/// 開閉の向きを示す矢印。shown に合わせて内向き（開く）から外向き（閉じる）へ回る。
/// nudging のときは、開く向きへ小さく揺れる（タップしたときの目印）
private struct NudgingChevron: View {
    /// 開く向き（顔の座標の単位ベクトル）
    let direction: CGVector
    /// 0...1。1 で反対（閉じる向き）を指す
    var flip: CGFloat = 0
    var nudging = false

    var body: some View {
        // chevron.compact.down（下向き）を回して使う
        let arrow = Image(systemName: "chevron.compact.down")
            .font(.system(size: 28, weight: .medium))
            .rotationEffect(.radians(atan2(-direction.dx, direction.dy) + Double(flip) * .pi))
        if nudging {
            arrow.phaseAnimator([0.0, 1.0]) { content, phase in
                content.offset(x: 5 * direction.dx * phase, y: 5 * direction.dy * phase)
            } animation: { _ in .easeInOut(duration: 0.6) }
        } else {
            arrow
        }
    }
}
