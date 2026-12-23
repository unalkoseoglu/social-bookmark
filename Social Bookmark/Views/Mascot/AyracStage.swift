import SwiftUI

/// A place on screen where the mascot can stand.
enum AyracSlot: Hashable {
    case welcome, saved, promise
    case header(OnboardingStep)
}

/// Where the mascot should be now and what it does there.
struct AyracCue: Equatable {
    var slot: AyracSlot
    var mood = AyracMood.idle
    /// Change it to play the same mood again.
    var replay = ""
}

/// Keeps one mascot alive across screens: when the slot changes it glides from where
/// it is to the new place, leaning a little, instead of being drawn again there.
@Observable
final class AyracStage {
    private(set) var slots: [AyracSlot: CGRect] = [:]

    @ObservationIgnored let motion = AyracMotion()
    /// Distance still to travel. Measured from the live slot, so scrolling never lags behind.
    @ObservationIgnored private var away = Placement()
    @ObservationIgnored private var speed = Placement()
    @ObservationIgnored private var hop = 0.0
    @ObservationIgnored private var flightTime = 0.0
    @ObservationIgnored private var cue: AyracCue?
    @ObservationIgnored private var landed: AyracSlot?
    @ObservationIgnored private var shown = Placement()
    @ObservationIgnored private var isMoodWaiting = false
    @ObservationIgnored private var lastFrame: Date?

    private struct Placement {
        var x = 0.0, y = 0.0, side = 0.0

        init() {}
        init(_ rect: CGRect) { x = rect.midX; y = rect.midY; side = rect.width }

        var rect: CGRect { CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side) }
        static let axes: [WritableKeyPath<Placement, Double>] = [\.x, \.y, \.side]
    }

    // Same reason as in AyracMotion.
    nonisolated deinit {}

    func report(_ rect: CGRect, for slot: AyracSlot) {
        guard rect.width > 1, slots[slot] != rect else { return }
        slots[slot] = rect
    }

    /// Where to draw the mascot on this display frame.
    func advance(to date: Date, cue: AyracCue) -> CGRect? {
        defer { lastFrame = date }
        // Long gaps (the app was in the background) count as one short step.
        let elapsed = lastFrame.map { min(date.timeIntervalSince($0), 0.04) } ?? 1 / 60
        return step(max(elapsed, 0), cue: cue)
    }

    func step(_ dt: Double, cue: AyracCue) -> CGRect? {
        if cue != self.cue {
            self.cue = cue
            isMoodWaiting = true
        }
        if let rect = slots[cue.slot], landed != cue.slot { takeOff(to: Placement(rect), slot: cue.slot) }
        guard let landed, let home = slots[landed].map({ Placement($0) }) else { return nil }
        guard dt > 0 else { return shown.rect }

        flightTime += dt
        // The pull grows during the first moments: a gentle start, then a soft landing without overshoot.
        let ramp = min(1, flightTime / 0.3)
        let pull = 9 * ramp * ramp * (3 - 2 * ramp)
        for axis in Placement.axes {
            speed[keyPath: axis] += (-pull * pull * away[keyPath: axis] - 2 * pull * speed[keyPath: axis]) * dt
            away[keyPath: axis] += speed[keyPath: axis] * dt
        }
        for axis in Placement.axes { shown[keyPath: axis] = home[keyPath: axis] + away[keyPath: axis] }
        shown.y -= hop * sin(.pi * min(1, flightTime / 0.75))

        // It does its move once it is nearly there.
        if isMoodWaiting, landed == cue.slot, hypot(away.x, away.y) < 24 {
            isMoodWaiting = false
            motion.play(cue.mood)
        }
        motion.lean = min(10, max(-10, speed.x * 0.03))
        motion.step(dt)
        return shown.rect
    }

    private func takeOff(to home: Placement, slot: AyracSlot) {
        if landed != nil {
            for axis in Placement.axes { away[keyPath: axis] = shown[keyPath: axis] - home[keyPath: axis] }
            let distance = hypot(away.x, away.y)
            hop = min(18, distance * 0.07)
            flightTime = 0
            if distance > 24, motion.mood != .idle { motion.play(.idle) }
        }
        landed = slot
    }
}

/// Draws the travelling mascot over the current screen.
struct AyracStageView: View {
    let stage: AyracStage
    let cue: AyracCue

    static let space = "ayrac.stage"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                // No travelling: it fades from one place to the next.
                Canvas { context, _ in
                    guard let rect = stage.slots[cue.slot] else { return }
                    stage.motion.hold(cue.mood)
                    AyracArtwork.draw(stage.motion, in: context, rect: rect)
                }
                .id(cue.slot)
                .transition(.opacity)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
                    Canvas { context, _ in
                        guard let rect = stage.advance(to: timeline.date, cue: cue) else { return }
                        AyracArtwork.draw(stage.motion, in: context, rect: rect)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Reserves room for the mascot. `bleed` lets its arms reach into the space around.
struct AyracSlotView: View {
    let slot: AyracSlot
    let side: CGFloat
    var bleed: CGFloat = 0

    @Environment(AyracStage.self) private var stage: AyracStage?

    var body: some View {
        Color.clear
            .frame(width: side, height: side)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(AyracStageView.space))
            } action: { rect in
                stage?.report(rect, for: slot)
            }
            .padding(-bleed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
