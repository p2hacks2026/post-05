import Foundation

// MARK: - ユーザ固有の見た目（表情パーツの種類）
//
// 仕様書「表情パーツ」：パーツは事前に定義されていて、最初の起動時に各パーツへランダムな種類を割り当て、
// ユーザ固有の見た目を持つ。表情（目を閉じる・口を開けて笑う など）は、選ばれた種類の形のまま変化する。
// 「!」「?」は感情の記号なので、ランダムにしない。
//
// 目・口の種類は、コードで描いた種類（capsule など）と、チームの Figma「片目・口まとめ」の部品（figma で始まる種類）がある。
// Figma の部品は、表情ごとの形（目 E1〜E12・口 M1〜M9）が Figma に描かれていて、アプリはそれをそのまま描く。
// 左右の目は別々に選ぶ（Figma「片目同士の組み合わせ」と同じ）。

/// 目の種類
public enum EyeStyle: String, Codable, Sendable, CaseIterable {
    /// 縦長のカプセル（最初の AL!VE の目）
    case capsule
    /// まる
    case round
    /// 横長のだ円
    case oval
    /// 小さめの、つぶらな目
    case bead
    /// 猫の目（アーモンド形に縦長の瞳）
    case cat
    /// ロボットの目（角の丸い四角）
    case robot
    /// ロボットの目（横長の光るバー）
    case led
    /// きらきらの目（まるに光の粒）
    case sparkle
    /// たれ目
    case droopy
    /// 輪っかの目
    case ring
    // ここから Figma の部品
    /// 01 DOT：小さな丸
    case figmaDot
    /// 02 OVAL：縦長のだ円
    case figmaOval
    /// 03 CROSS：十字
    case figmaCross
    /// 04 RING：輪
    case figmaRing
    /// 05 DOUBLE RING：二重の輪
    case figmaDoubleRing
    /// 06 PIXEL：ドット絵
    case figmaPixel
    /// 07 SQUARE：四角
    case figmaSquare
    /// 08 DIAMOND：ひし形
    case figmaDiamond
    /// 09 HEART：ハート
    case figmaHeart

    /// Figma の部品か
    public var isFigma: Bool { rawValue.hasPrefix("figma") }
}

/// 眉の種類（左右は同じ）
public enum BrowStyle: String, Codable, Sendable, CaseIterable {
    /// 短い線
    case line
    /// 丸い眉（麻呂眉）
    case maro
    /// 細い弧
    case arc
}

/// 鼻の種類
public enum NoseStyle: String, Codable, Sendable, CaseIterable {
    /// 小さな点
    case dot
    /// 小さな三角
    case triangle
    /// 横長のだ円
    case oval
}

/// 口の種類
public enum MouthStyle: String, Codable, Sendable, CaseIterable {
    /// ふつう（最初の AL!VE の口）
    case normal
    /// ねこ口（ω）
    case cat
    /// 小さな口
    case small
    /// 八重歯
    case fang
    /// ロボットの口（角ばった線）
    case robot
    // ここから Figma の部品（目と同じ 9 種類の名前）
    case figmaDot, figmaOval, figmaCross, figmaRing, figmaDoubleRing, figmaPixel, figmaSquare, figmaDiamond, figmaHeart

    /// Figma の部品か
    public var isFigma: Bool { rawValue.hasPrefix("figma") }
}

public struct FaceLook: Codable, Equatable, Sendable {
    /// 画面の左側の目（AL!VE にとっては右目）
    public var leftEye: EyeStyle
    /// 画面の右側の目（AL!VE にとっては左目）
    public var rightEye: EyeStyle
    /// nil なら眉はない
    public var brow: BrowStyle?
    /// nil なら鼻はない
    public var nose: NoseStyle?
    public var mouth: MouthStyle

    public init(leftEye: EyeStyle, rightEye: EyeStyle, brow: BrowStyle?, nose: NoseStyle?, mouth: MouthStyle) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.brow = brow
        self.nose = nose
        self.mouth = mouth
    }

    /// 左右が同じ目
    public init(eye: EyeStyle, brow: BrowStyle?, nose: NoseStyle?, mouth: MouthStyle) {
        self.init(leftEye: eye, rightEye: eye, brow: brow, nose: nose, mouth: mouth)
    }

    /// 最初の AL!VE の見た目（スタート画面より前・プレビュー用）
    public static let classic = FaceLook(eye: .capsule, brow: nil, nose: nil, mouth: .normal)

    /// ランダムに選ぶ。左右の目は別々に選ぶ。眉・鼻は「ある／ない」を半々で決めてから、あれば種類を選ぶ（ユーザが決定）
    public static func random(_ rand: Rand = systemRandom) -> FaceLook {
        func pick<T: CaseIterable>(_ type: T.Type) -> T {
            let all = Array(T.allCases)
            return all[Swift.min(all.count - 1, Int(rand() * Double(all.count)))]
        }
        let leftEye = pick(EyeStyle.self)
        let rightEye = pick(EyeStyle.self)
        let brow: BrowStyle? = rand() < 0.5 ? pick(BrowStyle.self) : nil
        let nose: NoseStyle? = rand() < 0.5 ? pick(NoseStyle.self) : nil
        let mouth = pick(MouthStyle.self)
        return FaceLook(leftEye: leftEye, rightEye: rightEye, brow: brow, nose: nose, mouth: mouth)
    }

    private enum CodingKeys: String, CodingKey {
        case leftEye, rightEye, brow, nose, mouth
        /// 左右の目を別々に選ぶ前の版の保存データ（左右が同じ目）
        case eye
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let eye = try c.decodeIfPresent(EyeStyle.self, forKey: .eye) {
            // 前の版の見た目は、そのまま引き継ぐ
            leftEye = eye
            rightEye = eye
        } else {
            leftEye = try c.decode(EyeStyle.self, forKey: .leftEye)
            rightEye = try c.decode(EyeStyle.self, forKey: .rightEye)
        }
        brow = try c.decodeIfPresent(BrowStyle.self, forKey: .brow)
        nose = try c.decodeIfPresent(NoseStyle.self, forKey: .nose)
        mouth = try c.decode(MouthStyle.self, forKey: .mouth)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(leftEye, forKey: .leftEye)
        try c.encode(rightEye, forKey: .rightEye)
        try c.encodeIfPresent(brow, forKey: .brow)
        try c.encodeIfPresent(nose, forKey: .nose)
        try c.encode(mouth, forKey: .mouth)
    }
}

/// 眉の動き（表情から決まる）
public enum BrowPose: String, Sendable {
    /// ふだんの位置
    case neutral
    /// 少し上がる（喜び・安心）
    case raised
    /// 大きく上がる（驚き・口を触られて目を開く）
    case high
    /// 内側が下がる（怒り）
    case angry
    /// 内側が上がる（困る・混乱・目が回る）
    case worried
    /// 力が抜けて下がる（眠い・寝ている）
    case relaxed
    /// 片方だけ上がる（疑問）
    case quizzical
    /// ぎゅっと下がる（目をぎゅっと閉じる）
    case squeezed
}
