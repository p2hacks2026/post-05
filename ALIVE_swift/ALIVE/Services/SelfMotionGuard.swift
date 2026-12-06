import UIKit
import AliveCore

/// AL!VE 自身の振動・音で端末が揺れ、それを「揺らされた」と誤検知して
/// 無限に反応し続けることを防ぐための共有タイマー。
@MainActor
final class SelfMotionGuard {
    private var mutedUntil: Ms = 0
    private let marginMs: Ms

    init(marginMs: Ms = MotionConfig.standard.selfMuteMarginMs) {
        self.marginMs = marginMs
    }

    func mute(for ms: Ms, now: Ms = nowMs()) {
        mutedUntil = max(mutedUntil, now + ms + marginMs)
    }

    func isMuted(now: Ms = nowMs()) -> Bool { now < mutedUntil }

    func reset() { mutedUntil = 0 }
}

/// 画面の自動ロック抑止。複数の画面が同時に要求しても、すべて解除されるまで点けたままにする。
@MainActor
final class KeepAwake {
    static let shared = KeepAwake()
    private var tags: Set<String> = []

    func acquire(_ tag: String) {
        tags.insert(tag)
        UIApplication.shared.isIdleTimerDisabled = !tags.isEmpty
    }

    func release(_ tag: String) {
        tags.remove(tag)
        UIApplication.shared.isIdleTimerDisabled = !tags.isEmpty
    }
}
