import AVFoundation
import AliveCore

/// 寝ている間の、くり返す音。浅い眠りは寝息、深い眠りはいびき。
///
/// 音は AliveState.sleepRhythmEpoch から始まる周期にそろえて鳴らす（顔の呼吸・いびきの口・Zzz も同じ周期で動く）。
/// 浅い眠りから深い眠りへは、deepAt（寝息の1回分が終わる切れ目）ちょうどに、寝息からいびきへ切り替える。
/// 深い眠りで強く揺らされた・名前を呼ばれたときは、epoch（= snoreQuietUntil）まで止めて、そこから周期をやり直す。
/// 音声出力が OFF なら鳴らさない。振動は出さない。
@MainActor
final class SleepSoundService {
    var enabled = true {
        didSet { if enabled != oldValue { apply() } }
    }

    private enum Track: String { case breath, snore }

    /// どの音を、いつを周期の始まりとして鳴らすか
    private struct Loop: Equatable {
        var track: Track
        var epoch: Ms
    }

    private struct Plan: Equatable {
        var main: Loop
        /// main のあとに切り替える音（浅い眠り → 深い眠り）
        var next: Loop?
    }

    private var players: [Track: AVAudioPlayer] = [:]
    /// 鳴らしたい音（nil なら鳴らさない）
    private var wanted: Plan?
    /// 実際に鳴っている音
    private var playing: Loop?
    private var scheduled: Task<Void, Never>?

    /// 寝息（やわらかい「うー」という小さな響き）は小さく、いびきはそれより大きく（基本の音量 70% に対する割合）
    private static let volume: [Track: Float] = [.breath: 0.7 * 0.45, .snore: 0.7 * 0.7]

    init() {
        for track in [Track.breath, .snore] {
            guard let url = Bundle.main.url(forResource: track.rawValue, withExtension: "wav") else {
                print("[sleep-sound] missing \(track.rawValue).wav")
                continue
            }
            do {
                let p = try AVAudioPlayer(contentsOf: url)
                p.numberOfLoops = -1
                p.volume = Self.volume[track] ?? 0.3
                p.prepareToPlay()
                players[track] = p
            } catch {
                print("[sleep-sound] could not load \(track.rawValue): \(error)")
            }
        }
    }

    /// 状態が変わるたびに呼ぶ（同じなら何もしない）
    func update(_ s: AliveState) {
        var next: Plan?
        if !s.suspended {
            switch s.sleep {
            case .light:
                next = Plan(main: Loop(track: .breath, epoch: s.sleepRhythmEpoch),
                            next: s.deepAt != 0 ? Loop(track: .snore, epoch: s.deepAt) : nil)
            case .deep:
                next = Plan(main: Loop(track: .snore, epoch: s.sleepRhythmEpoch), next: nil)
            default:
                break
            }
        }
        guard next != wanted else { return }
        wanted = next
        apply()
    }

    private func apply() {
        scheduled?.cancel()
        scheduled = nil
        guard enabled, let plan = wanted else {
            stop()
            return
        }
        let now = nowMs()
        var main = plan.main
        var next = plan.next
        if let n = next, now >= n.epoch {
            main = n
            next = nil
        }

        if main.epoch > now {
            // いびきが止まっている間は鳴らさず、周期の始まりから鳴らす
            stop()
            schedule(main, at: main.epoch)
        } else if playing != main {
            // 周期の途中から（アプリに戻ってきたときなど）。同じ音が同じ周期で鳴っていれば、そのまま続ける
            start(main, offsetMs: now - main.epoch)
        }
        if let n = next {
            // 寝息の1回分が終わる切れ目で、いびきに切り替える
            schedule(n, at: n.epoch)
        }
    }

    private func schedule(_ loop: Loop, at time: Ms) {
        scheduled = Task { @MainActor [weak self] in
            let wait = time - nowMs()
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000)) }
            guard !Task.isCancelled, let self else { return }
            self.start(loop, offsetMs: nowMs() - loop.epoch)
        }
    }

    private func start(_ loop: Loop, offsetMs: Ms) {
        stop()
        guard let player = players[loop.track] else { return }
        let duration = max(player.duration, 0.1)
        let offset = max(0, offsetMs) / 1000
        player.currentTime = offset.truncatingRemainder(dividingBy: duration)
        player.play()
        playing = loop
    }

    private func stop() {
        playing = nil
        for p in players.values where p.isPlaying { p.stop() }
    }
}
