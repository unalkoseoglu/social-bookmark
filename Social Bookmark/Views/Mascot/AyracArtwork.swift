import SwiftUI

/// Where each rendered part sits on the 1040 × 1040 artwork, and how they are layered.
enum AyracArtwork {
    static let side = 1040.0

    enum Part: String, CaseIterable {
        case armLeft, armRight, body, cord, tassel
        case eyeLeft, eyeRight, closedLeft, closedRight, happyLeft, happyRight
        case mouthSmile, mouthOpen, mouthSmall
        case card, pencil, hand

        var assetName: String { "Mascot/\(rawValue)" }

        var frame: CGRect {
            switch self {
            case .armLeft: return CGRect(x: 257, y: 567, width: 160, height: 240)
            case .armRight: return CGRect(x: 645, y: 565, width: 171, height: 231)
            case .body: return CGRect(x: 346, y: 267, width: 360, height: 630)
            case .cord: return CGRect(x: 506, y: 155, width: 238, height: 150)
            case .tassel: return CGRect(x: 689, y: 279, width: 86, height: 162)
            case .eyeLeft: return CGRect(x: 461, y: 418, width: 76, height: 95)
            case .eyeRight: return CGRect(x: 589, y: 413, width: 76, height: 95)
            case .closedLeft: return CGRect(x: 456, y: 448, width: 86, height: 47)
            case .closedRight: return CGRect(x: 584, y: 443, width: 86, height: 47)
            case .happyLeft: return CGRect(x: 455, y: 443, width: 86, height: 47)
            case .happyRight: return CGRect(x: 583, y: 437, width: 86, height: 48)
            case .mouthSmile: return CGRect(x: 519, y: 509, width: 81, height: 34)
            case .mouthOpen: return CGRect(x: 521, y: 502, width: 75, height: 58)
            case .mouthSmall: return CGRect(x: 541, y: 512, width: 35, height: 37)
            case .card: return CGRect(x: 721, y: 587, width: 178, height: 212)
            case .pencil: return CGRect(x: 766, y: 529, width: 49, height: 414)
            case .hand: return CGRect(x: 752, y: 726, width: 90, height: 86)
            }
        }
    }

    private enum Joint {
        static let feet = CGPoint(x: 520, y: 894)
        static let leftShoulder = CGPoint(x: 382, y: 603)
        static let rightShoulder = CGPoint(x: 681, y: 601)
        static let cordRoot = CGPoint(x: 519, y: 292)
        static let cordTip = CGPoint(x: 732, y: 287)
        static let rightHand = CGPoint(x: 791, y: 765)
        static let leftEye = CGPoint(x: 498, y: 465)
        static let rightEye = CGPoint(x: 626, y: 460)
    }

    static func draw(_ motion: AyracMotion, in canvas: GraphicsContext, rect: CGRect) {
        let pose = motion.pose
        let scale = min(rect.width, rect.height) / side
        var context = canvas
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: scale, y: scale)

        drawShadow(height: pose.y, in: context)

        var figure = context
        figure.translateBy(x: 0, y: pose.y)
        figure.turn(pose.tilt, scaleX: pose.scaleX, scaleY: pose.scaleY, around: Joint.feet)

        var leftArm = figure
        leftArm.turn(pose.leftArm, around: Joint.leftShoulder)
        leftArm.draw(.armLeft)

        var rightArm = figure
        rightArm.turn(pose.rightArm, around: Joint.rightShoulder)
        rightArm.draw(.armRight)

        figure.draw(.body)

        var cord = figure
        cord.turn(motion.cordAngle, around: Joint.cordRoot)
        cord.draw(.cord)
        // The tassel hangs down, so it undoes most of the body's tilt.
        cord.turn(motion.tasselAngle - pose.tilt * 0.7, around: Joint.cordTip)
        cord.draw(.tassel)

        drawFace(motion, in: figure)

        // What it holds is drawn over the body, with the hand in front.
        if pose.card > 0.08 || pose.pencil > 0.08 {
            let upright = -pose.rightArm * 0.88
            if pose.card > 0.08 {
                var card = rightArm
                card.turn(upright + 6, scaleX: pose.card, scaleY: pose.card, around: Joint.rightHand)
                card.draw(.card)
            }
            if pose.pencil > 0.08 {
                var pencil = rightArm
                pencil.turn(upright + 24, scaleX: pose.pencil, scaleY: pose.pencil, around: Joint.rightHand)
                pencil.draw(.pencil)
            }
            rightArm.draw(.hand)
        }

        if motion.isSnoring { drawSnore(clock: motion.clock, in: figure) }
    }

    private static func drawFace(_ motion: AyracMotion, in figure: GraphicsContext) {
        switch motion.eyes {
        case .open:
            for (part, center) in [(Part.eyeLeft, Joint.leftEye), (.eyeRight, Joint.rightEye)] {
                var eye = figure
                eye.translateBy(x: motion.pose.lookX, y: motion.pose.lookY)
                eye.turn(0, scaleY: motion.eyelid, around: center)
                eye.draw(part)
            }
        case .happy:
            figure.draw(.happyLeft)
            figure.draw(.happyRight)
        case .closed:
            figure.draw(.closedLeft)
            figure.draw(.closedRight)
        }
        switch motion.mouth {
        case .smile: figure.draw(.mouthSmile)
        case .open: figure.draw(.mouthOpen)
        case .small: figure.draw(.mouthSmall)
        }
    }

    /// Fades and shrinks as the character leaves the ground.
    private static func drawShadow(height: Double, in context: GraphicsContext) {
        var shadow = context
        shadow.opacity = max(0, 1 + height / 180)
        shadow.translateBy(x: side / 2, y: 894)
        let width = 198 * (1 + height / 260)
        shadow.scaleBy(x: width, y: width * 0.13)
        shadow.fill(
            Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
            with: .radialGradient(
                Gradient(colors: [Color(red: 0, green: 0.08, blue: 0.27).opacity(0.34), .clear]),
                center: .zero, startRadius: 0, endRadius: 1
            )
        )
    }

    private static func drawSnore(clock: Double, in figure: GraphicsContext) {
        let phase = (clock * 0.42).truncatingRemainder(dividingBy: 1)
        var letter = figure
        letter.opacity = sin(phase * .pi)
        letter.draw(
            Text(verbatim: "z")
                .font(.system(size: 114 * (0.7 + 0.5 * phase), weight: .bold))
                .foregroundStyle(Color(red: 0.5, green: 0.7, blue: 1)),
            at: CGPoint(x: 760 + 60 * phase, y: 150 - 110 * phase)
        )
    }
}

private extension GraphicsContext {
    mutating func turn(_ degrees: Double, scaleX: Double = 1, scaleY: Double = 1, around point: CGPoint) {
        translateBy(x: point.x, y: point.y)
        rotate(by: .degrees(degrees))
        scaleBy(x: scaleX, y: scaleY)
        translateBy(x: -point.x, y: -point.y)
    }

    func draw(_ part: AyracArtwork.Part) {
        draw(Image(part.assetName), in: part.frame)
    }
}

#Preview("Moods") {
    LazyVGrid(columns: [GridItem(), GridItem()]) {
        ForEach(AyracMood.allCases, id: \.self) { mood in
            let motion = AyracMotion(mood: mood)
            TimelineView(.animation) { timeline in
                Canvas { context, size in
                    if motion.mood != mood { motion.play(mood) }
                    motion.advance(to: timeline.date)
                    AyracArtwork.draw(motion, in: context, rect: CGRect(origin: .zero, size: size))
                }
            }
            .aspectRatio(1, contentMode: .fit)
        }
    }
    .background(.white)
}
