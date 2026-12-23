import CoreGraphics
import Foundation

/// What Ayraç, the bookmark mascot, is doing.
enum AyracMood: Equatable, CaseIterable {
    case idle, wave, saved, sign, cheer, sleep

    /// Short moves play once and fall back to idle.
    var duration: Double? {
        switch self {
        case .wave: return 2.4
        case .saved: return 3.2
        case .cheer: return 2.48
        case .idle, .sign, .sleep: return nil
        }
    }
}

/// Moves the mascot's parts like a puppet: every mood describes a target pose
/// for a moment, and the step function eases the body towards it. The cord and
/// tassel are pendulums pushed by the body, so they swing on their own.
/// Lengths are in artwork units (the artwork is 1040 × 1040), angles in degrees.
final class AyracMotion {
    enum Eyes { case open, happy, closed }
    enum Mouth { case smile, open, small }

    struct Pose {
        var y = 0.0
        var tilt = 0.0
        var scaleX = 1.0
        var scaleY = 1.0
        var leftArm = 0.0
        var rightArm = 0.0
        var lookX = 0.0
        var lookY = 0.0
        /// 0 hidden, 1 fully shown.
        var card = 0.0
        var pencil = 0.0
    }

    struct Target {
        var pose = Pose()
        var eyes = Eyes.open
        var mouth = Mouth.smile
        /// How quickly the body follows; higher is snappier.
        var speed = 9.0
        var isSnoring = false
    }

    private struct Pendulum {
        var angle = 0.0
        var velocity = 0.0

        mutating func step(_ dt: Double, stiffness: Double, damping: Double, force: Double, limit: Double) {
            velocity += (-stiffness * angle - damping * velocity + force) * dt
            angle = min(limit, max(-limit, angle + velocity * dt))
        }
    }

    private(set) var pose = Pose()
    private(set) var eyes = Eyes.open
    private(set) var mouth = Mouth.smile
    private(set) var isSnoring = false
    /// 1 open, close to 0 in the middle of a blink.
    private(set) var eyelid = 1.0
    private(set) var mood: AyracMood
    private(set) var clock = 0.0

    var cordAngle: Double { cord.angle }
    var tasselAngle: Double { tassel.angle }

    /// Extra tilt while it is carried across the screen; cord and tassel follow it.
    var lean = 0.0

    private var moodTime = 0.0
    private var cord = Pendulum()
    private var tassel = Pendulum()
    private var verticalVelocity = 0.0
    private var nextBlink = 1.4
    private var lastFrame: Date?

    init(mood: AyracMood = .idle) {
        self.mood = mood
    }

    // A main-actor deinit can crash (double free) in the Swift runtime when the last reference goes away.
    nonisolated deinit {}

    func play(_ mood: AyracMood) {
        self.mood = mood
        moodTime = 0
    }

    /// Advances to a display frame. Long gaps (the app was in the background) count as one short step.
    func advance(to date: Date) {
        defer { lastFrame = date }
        guard let lastFrame else { return step(1 / 60) }
        let elapsed = date.timeIntervalSince(lastFrame)
        guard elapsed > 0 else { return }
        step(min(elapsed, 0.04))
    }

    func step(_ dt: Double) {
        clock += dt
        moodTime += dt
        if let duration = mood.duration, moodTime > duration { play(.idle) }

        var target = Self.target(for: mood, time: moodTime, clock: clock)
        target.pose.tilt += lean
        let previousY = pose.y, previousTilt = pose.tilt
        let ease = 1 - exp(-target.speed * dt)
        let bodyEase = 1 - exp(-max(target.speed, 24) * dt)
        func follow(_ path: WritableKeyPath<Pose, Double>, _ amount: Double) {
            pose[keyPath: path] += (target.pose[keyPath: path] - pose[keyPath: path]) * amount
        }
        for path in [\Pose.tilt, \.leftArm, \.rightArm, \.lookX, \.lookY, \.card, \.pencil] { follow(path, ease) }
        for path in [\Pose.y, \.scaleX, \.scaleY] { follow(path, bodyEase) }

        let velocity = (pose.y - previousY) / dt
        let spin = (pose.tilt - previousTilt) / dt
        let acceleration = (velocity - verticalVelocity) / dt
        verticalVelocity = velocity
        cord.step(dt, stiffness: 150, damping: 9,
                  force: -spin * 5 + min(900, max(-900, acceleration * 0.05)), limit: 9)
        tassel.step(dt, stiffness: 46, damping: 3.1,
                    force: -spin * 7 - cord.velocity * 2.2 - min(900, max(-900, acceleration * 0.045)), limit: 46)

        eyes = target.eyes
        mouth = target.mouth
        isSnoring = target.isSnoring
        blink()
    }

    /// One still, representative pose, for Reduce Motion.
    func hold(_ mood: AyracMood) {
        self.mood = mood
        let target = Self.target(for: mood, time: 1, clock: 0)
        pose = target.pose
        if mood == .cheer { pose.y = 0 }
        eyes = target.eyes
        mouth = target.mouth
        isSnoring = target.isSnoring
        eyelid = 1
        cord = Pendulum()
        tassel = Pendulum()
    }

    private func blink() {
        let time = clock - nextBlink
        switch time {
        case ..<0: eyelid = 1
        case ..<0.07: eyelid = max(0.06, 1 - time / 0.07)
        case ..<0.17: eyelid = max(0.06, (time - 0.07) / 0.1)
        default:
            eyelid = 1
            nextBlink = clock + (Double.random(in: 0...1) < 0.2 ? 0.12 : .random(in: 2.2...4.6))
        }
    }

    static func target(for mood: AyracMood, time t: Double, clock: Double) -> Target {
        let breath = sin(clock * 2.1)
        var target = Target()
        target.pose = Pose(
            tilt: 1.1 * sin(clock * 1.05),
            scaleX: 1 - 0.008 * breath,
            scaleY: 1 + 0.012 * breath,
            leftArm: 3 + 3 * breath,
            rightArm: -3 - 3 * breath
        )

        switch mood {
        case .idle:
            let moment = clock.truncatingRemainder(dividingBy: 7)
            if moment > 4 && moment < 5.2 { target.pose.lookX = 5 }
            if moment > 5.6 && moment < 6.4 { target.pose.lookX = -5 }

        case .wave:
            target.speed = 14
            target.mouth = .open
            target.pose.leftArm = 100 + 17 * sin(t * 10.5)
            target.pose.tilt = -3 + 1.5 * sin(t * 5.2)
            target.pose.y = -6 * abs(sin(t * 5.2))

        case .saved:
            target.speed = 13
            target.pose.card = 1
            target.pose.leftArm = 22
            target.pose.rightArm = t < 0.25 ? 12 : -72 + 4 * sin(t * 6)
            target.pose.tilt = t < 0.25 ? -4 : 3
            if t < 0.22 {
                target.pose.scaleX = 1.07
                target.pose.scaleY = 0.9
            } else if t < 0.55 {
                target.pose.y = -52 * sin((t - 0.22) / 0.33 * .pi)
                target.pose.scaleX = 0.97
                target.pose.scaleY = 1.05
            }
            target.eyes = t > 0.45 && t < 1.7 ? .happy : .open
            target.mouth = t < 1.7 ? .open : .smile
            target.pose.lookX = t < 1.7 ? 0 : 6

        case .sign:
            target.speed = 16
            target.pose.pencil = 1
            target.pose.rightArm = -30 + 7 * sin(t * 8) + 4 * sin(t * 3.1)
            target.pose.leftArm = 10
            target.pose.tilt = 4 + 0.8 * sin(t * 8)
            target.pose.lookX = 7
            target.pose.lookY = 6
            target.mouth = t.truncatingRemainder(dividingBy: 3) > 2.2 ? .smile : .small

        case .cheer:
            let phase = t.truncatingRemainder(dividingBy: 0.62) / 0.62
            let onGround = phase < 0.12 || phase > 0.9
            target.speed = 22
            target.pose.y = -78 * sin(phase * .pi)
            target.pose.leftArm = 104 + 12 * sin(t * 14)
            target.pose.rightArm = -104 - 12 * sin(t * 14)
            target.pose.scaleX = onGround ? 1.08 : 0.98
            target.pose.scaleY = onGround ? 0.9 : 1.04
            target.pose.tilt = 4 * sin(t * 5.06)
            target.eyes = .happy
            target.mouth = .open

        case .sleep:
            let slow = sin(clock * 1.25)
            target.speed = 4
            target.pose.tilt = 5 + 1.2 * slow
            target.pose.scaleX = 1.012 - 0.014 * slow
            target.pose.scaleY = 0.975 + 0.022 * slow
            target.pose.leftArm = 0
            target.pose.rightArm = 0
            target.eyes = .closed
            target.mouth = slow > 0.55 ? .small : .smile
            target.isSnoring = true
        }
        return target
    }
}
