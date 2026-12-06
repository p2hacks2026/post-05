import Foundation

/// 重力の向きから「AL!VE にとっての上」を判定する（純粋）。
///
/// アプリ自体は縦向きに固定したまま、AL!VE が自分で起き上がる演出に使う。
/// 端末座標は iOS（Core Motion）の流儀（x 右・y 上。縦持ちで g ≈ (0, -9.8)）。
///   - 平らに置いている間（画面内の重力成分が小さい）は向きを変えない
///   - 45°付近で行ったり来たりしないよう、優勢な軸が他方の ratio 倍になるまで切り替えない（ヒステリシス）
///   - 新しい向きが stableMs 続いてから確定する
public struct OrientationConfig: Sendable {
    /// 画面内の重力成分がこれ未満（G 比）なら平置きとみなす
    public var minInPlane: Double = 0.5
    /// 優勢な軸がもう一方の何倍なら切り替えるか（1.5 ≒ 56°）
    public var ratio: Double = 1.5
    /// この時間続いたら向きを確定 (ms)
    public var stableMs: Ms = 400

    public init() {}
    public static let standard = OrientationConfig()
}

extension FaceOrientation {
    /// 顔を何度回せば重力に対して立つか（時計回り正）
    public var degrees: Double {
        switch self {
        case .portrait: return 0
        case .left: return 90 // 端末の上端が左を向いている
        case .right: return -90 // 端末の上端が右を向いている
        case .upsideDown: return 180
        }
    }
}

public enum OrientationClassifier {
    /// 1サンプルからの即時判定（ヒステリシスあり、確定前）
    public static func classify(gx: Double, gy: Double, current: FaceOrientation, config: OrientationConfig = .standard) -> FaceOrientation {
        let g = MotionClassifier.gravity
        let ax = abs(gx)
        let ay = abs(gy)
        if (gx * gx + gy * gy).squareRoot() < config.minInPlane * g { return current }
        if ay >= ax * config.ratio { return gy < 0 ? .portrait : .upsideDown }
        if ax >= ay * config.ratio { return gx < 0 ? .left : .right }
        return current // 斜め45°付近は今の向きを保つ
    }
}

public final class OrientationTracker {
    public private(set) var current: FaceOrientation = .portrait
    private var candidate: FaceOrientation = .portrait
    private var since: Ms = 0
    private let config: OrientationConfig

    public init(config: OrientationConfig = .standard) {
        self.config = config
    }

    public func reset(to o: FaceOrientation? = nil) {
        current = o ?? current
        candidate = current
        since = 0
    }

    /// 向きが確定して変わった時だけ新しい向きを返す
    public func process(gx: Double, gy: Double, t: Ms) -> FaceOrientation? {
        let c = OrientationClassifier.classify(gx: gx, gy: gy, current: current, config: config)
        if c == current {
            candidate = c
            return nil
        }
        if c != candidate {
            candidate = c
            since = t
            return nil
        }
        if t - since >= config.stableMs {
            current = c
            return c
        }
        return nil
    }
}
