import SwiftUI

/// Draws the fox for a pose. An original character, built from one set of
/// vector parts (body, head, ears, legs, tail, the purple FOXNOTCH collar)
/// that the pose bends into every animation, so it is always the same fox.
///
/// Local space: origin on the ground under the fox's middle, facing right,
/// y pointing down (negative is up). `scale` sizes the whole character.
enum FoxRenderer {
    // Palette.
    static let fur = Color(red: 0.96, green: 0.52, blue: 0.16)
    static let furLight = Color(red: 1.0, green: 0.66, blue: 0.29)
    static let furShade = Color(red: 0.82, green: 0.36, blue: 0.10)
    static let cream = Color(red: 1.0, green: 0.95, blue: 0.87)
    static let sock = Color(red: 0.20, green: 0.12, blue: 0.10)
    static let ink = Color(red: 0.11, green: 0.07, blue: 0.07)
    static let collar = Theme.purple
    static let collarGlow = Theme.purpleLight

    static func draw(_ pose: FoxPose, in context: inout GraphicsContext, origin: CGPoint, scale: CGFloat) {
        var ctx = context
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)

        drawShadow(pose, in: ctx)

        var body = ctx
        body.translateBy(x: 0, y: -pose.lift)
        // Facing: flip horizontally. Mid-turn the fox narrows, which reads
        // as turning around.
        let facing = abs(pose.facing) < 0.08 ? 0.08 * (pose.facing < 0 ? -1 : 1) : pose.facing
        body.scaleBy(x: facing, y: pose.squash)
        body.translateBy(x: 0, y: pose.bob / max(pose.squash, 0.5))

        let awake = 1 - pose.sleep
        if awake > 0.01 {
            var standing = body
            standing.opacity = Double(awake)
            drawAwake(pose, in: standing)
        }
        if pose.sleep > 0.01 {
            var curled = body
            curled.opacity = Double(pose.sleep)
            drawAsleep(pose, in: curled)
        }
        // Drawn unflipped so the letters never appear mirrored.
        drawZzz(pose, in: ctx, side: pose.facing < 0 ? -1 : 1)
    }

    // MARK: - Shadow

    private static func drawShadow(_ pose: FoxPose, in ctx: GraphicsContext) {
        let shrink = 1 - min(pose.lift, 10) / 20
        let width = 24 * shrink
        ctx.fill(
            Ellipse().path(in: CGRect(x: -width / 2, y: -1.2, width: width, height: 2.6)),
            with: .color(.black.opacity(0.28 * Double(shrink)))
        )
    }

    // MARK: - Awake (standing / sitting / walking / dancing)

    private static func drawAwake(_ pose: FoxPose, in ctx: GraphicsContext) {
        let sit = pose.sit
        // The body pivots at the hip: sitting lifts the chest.
        let hip = CGPoint(x: -7, y: -9 + 4 * sit)
        let pitch = -0.72 * sit
        let rotate = { (p: CGPoint) -> CGPoint in
            CGPoint(
                x: hip.x + p.x * cos(pitch) - p.y * sin(pitch),
                y: hip.y + p.x * sin(pitch) + p.y * cos(pitch)
            )
        }
        let shoulder = rotate(CGPoint(x: 13, y: 0))
        let headCenter = rotate(CGPoint(x: 19, y: -8))
        let tailBase = rotate(CGPoint(x: -2, y: -3))

        let swing = sin(pose.walkPhase) * 0.55 * Double(pose.walkAmount)

        // Tail sits behind everything.
        drawTail(pose, base: tailBase, in: ctx)

        // Far legs (darker, behind the body).
        if sit < 0.98 {
            drawLeg(from: CGPoint(x: hip.x + 1.5, y: hip.y), angle: -swing, raise: 0, shade: true, alpha: 1 - sit, in: ctx)
        }
        drawLeg(from: CGPoint(x: shoulder.x + 1.5, y: shoulder.y), angle: swing, raise: max(0, -pose.pawRaise), shade: true, alpha: 1, in: ctx)

        // Body.
        var torso = ctx
        torso.translateBy(x: hip.x, y: hip.y)
        torso.rotate(by: .radians(pitch))
        let torsoRect = CGRect(x: -4.5, y: -7.8, width: 22, height: 11.5)
        torso.fill(
            Capsule().path(in: torsoRect),
            with: .linearGradient(Gradient(colors: [furLight, fur, furShade]),
                                  startPoint: CGPoint(x: 6, y: -8), endPoint: CGPoint(x: 6, y: 4))
        )
        // Cream chest and belly.
        torso.fill(
            Ellipse().path(in: CGRect(x: 3, y: -1.2, width: 13.5, height: 5)),
            with: .color(cream.opacity(0.95))
        )

        // Haunch when sitting.
        if sit > 0.02 {
            var haunch = ctx
            haunch.opacity = Double(sit)
            haunch.fill(
                Ellipse().path(in: CGRect(x: hip.x - 4.5, y: hip.y - 5, width: 11, height: 10)),
                with: .linearGradient(Gradient(colors: [fur, furShade]),
                                      startPoint: CGPoint(x: hip.x, y: hip.y - 5), endPoint: CGPoint(x: hip.x, y: hip.y + 5))
            )
            haunch.fill(
                Capsule().path(in: CGRect(x: hip.x - 1, y: -2.4, width: 8, height: 2.6)),
                with: .color(sock)
            )
        }

        // Near legs.
        if sit < 0.98 {
            drawLeg(from: CGPoint(x: hip.x - 0.5, y: hip.y), angle: swing, raise: 0, shade: false, alpha: 1 - sit, in: ctx)
        }
        drawLeg(from: CGPoint(x: shoulder.x - 0.5, y: shoulder.y), angle: -swing, raise: max(0, pose.pawRaise), shade: false, alpha: 1, in: ctx)

        drawHead(pose, center: headCenter, pitch: pitch, in: ctx)
    }

    /// A leg from a joint to the ground, with a dark "sock". `raise` lifts
    /// the paw forward (dancing).
    private static func drawLeg(from joint: CGPoint, angle: Double, raise: CGFloat, shade: Bool, alpha: CGFloat, in ctx: GraphicsContext) {
        guard alpha > 0.01 else { return }
        let length = max(4, -joint.y)
        let a = angle + Double(raise) * 1.1
        let liftFoot = raise * 2.5
        let foot = CGPoint(
            x: joint.x + CGFloat(sin(a)) * length,
            y: min(-0.4, joint.y + CGFloat(cos(a)) * length - liftFoot)
        )
        var leg = ctx
        leg.opacity = Double(alpha)
        let width: CGFloat = 3.3
        var path = Path()
        path.move(to: joint)
        path.addLine(to: foot)
        leg.stroke(path, with: .color(shade ? furShade : fur), style: StrokeStyle(lineWidth: width, lineCap: .round))
        // Sock on the lower 45%.
        let sockStart = CGPoint(x: joint.x + (foot.x - joint.x) * 0.55, y: joint.y + (foot.y - joint.y) * 0.55)
        var sockPath = Path()
        sockPath.move(to: sockStart)
        sockPath.addLine(to: foot)
        leg.stroke(sockPath, with: .color(shade ? ink : sock), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private static func drawTail(_ pose: FoxPose, base: CGPoint, in ctx: GraphicsContext) {
        var tail = ctx
        tail.translateBy(x: base.x, y: base.y)
        // Sitting lays the tail along the ground; walking lets it float.
        let angle = Double(-0.35 - pose.tailLift * 0.5 + pose.sit * 0.75) + Double(pose.tailWag)
        tail.rotate(by: .radians(angle))

        // A bushy teardrop pointing back (-x).
        var brush = Path()
        brush.move(to: CGPoint(x: 0, y: -2.2))
        brush.addCurve(to: CGPoint(x: -16, y: -3.5), control1: CGPoint(x: -5, y: -6.5), control2: CGPoint(x: -12, y: -7.5))
        brush.addCurve(to: CGPoint(x: 0, y: 2.6), control1: CGPoint(x: -17.5, y: 1.5), control2: CGPoint(x: -6, y: 4.5))
        brush.closeSubpath()
        tail.fill(brush, with: .linearGradient(Gradient(colors: [furLight, fur, furShade]),
                                               startPoint: CGPoint(x: -8, y: -6), endPoint: CGPoint(x: -8, y: 4)))
        // White tip.
        var tip = tail
        tip.clip(to: brush)
        tip.fill(Ellipse().path(in: CGRect(x: -19, y: -7, width: 7.5, height: 10)), with: .color(cream))
    }

    private static func drawHead(_ pose: FoxPose, center: CGPoint, pitch: CGFloat, in ctx: GraphicsContext) {
        // The purple FOXNOTCH collar, under the chin.
        var collarCtx = ctx
        collarCtx.translateBy(x: center.x - 3.2, y: center.y + 4.6)
        collarCtx.rotate(by: .radians(Double(0.5 + pitch * 0.4)))
        collarCtx.fill(Capsule().path(in: CGRect(x: -3.4, y: -1, width: 6.8, height: 2.1)), with: .color(collar))
        collarCtx.fill(Circle().path(in: CGRect(x: 1.2, y: -0.2, width: 2, height: 2)), with: .color(collarGlow))

        var head = ctx
        head.translateBy(x: center.x, y: center.y)
        head.rotate(by: .radians(Double(pitch * 0.35 + pose.headTilt)))

        // Ears (far one first, slightly darker). A flick tips them back;
        // worry lays them right back.
        let flick = pose.earFlick * 0.25 + pose.worry * 0.75
        drawEar(in: head, base: CGPoint(x: -2.6, y: -3.6), tilt: -0.28 - flick, shade: true)
        // Head.
        head.fill(
            Ellipse().path(in: CGRect(x: -6, y: -5.2, width: 12, height: 10.4)),
            with: .linearGradient(Gradient(colors: [furLight, fur]),
                                  startPoint: CGPoint(x: 0, y: -5), endPoint: CGPoint(x: 0, y: 5))
        )
        // Snout.
        var snout = Path()
        snout.move(to: CGPoint(x: 2.5, y: -2.8))
        snout.addQuadCurve(to: CGPoint(x: 10, y: 0.6), control: CGPoint(x: 7.5, y: -2.4))
        snout.addQuadCurve(to: CGPoint(x: 2.5, y: 3.8), control: CGPoint(x: 6.5, y: 3.6))
        snout.closeSubpath()
        head.fill(snout, with: .color(fur))
        // Cream muzzle and cheek.
        var muzzle = Path()
        muzzle.move(to: CGPoint(x: -2.5, y: 1.2))
        muzzle.addQuadCurve(to: CGPoint(x: 9.6, y: 1.2), control: CGPoint(x: 4, y: -0.4))
        muzzle.addQuadCurve(to: CGPoint(x: 1.5, y: 4.9), control: CGPoint(x: 6.5, y: 4.4))
        muzzle.addQuadCurve(to: CGPoint(x: -2.5, y: 1.2), control: CGPoint(x: -2.8, y: 4.4))
        head.fill(muzzle, with: .color(cream))
        // Near ear.
        drawEar(in: head, base: CGPoint(x: 0.6, y: -4.2), tilt: -0.08 - flick, shade: false)
        // Nose.
        head.fill(Ellipse().path(in: CGRect(x: 8.5, y: -0.5, width: 2.6, height: 2.1)), with: .color(ink))
        // Eye.
        drawEye(pose, in: head, at: CGPoint(x: 3.6, y: -1.4))
    }

    private static func drawEar(in head: GraphicsContext, base: CGPoint, tilt: CGFloat, shade: Bool) {
        var ear = head
        ear.translateBy(x: base.x, y: base.y)
        ear.rotate(by: .radians(Double(tilt)))
        var outer = Path()
        outer.move(to: CGPoint(x: -2.6, y: 0.6))
        outer.addQuadCurve(to: CGPoint(x: 0, y: -7.4), control: CGPoint(x: -2.4, y: -4.5))
        outer.addQuadCurve(to: CGPoint(x: 2.8, y: 0.6), control: CGPoint(x: 2.4, y: -4.2))
        outer.closeSubpath()
        ear.fill(outer, with: .color(shade ? furShade : fur))
        // Dark tip.
        var tip = ear
        tip.clip(to: outer)
        tip.fill(Rectangle().path(in: CGRect(x: -3, y: -8, width: 6, height: 3)), with: .color(sock))
        // Inner ear.
        if !shade {
            var inner = Path()
            inner.move(to: CGPoint(x: -1.3, y: 0.2))
            inner.addQuadCurve(to: CGPoint(x: 0.1, y: -4.6), control: CGPoint(x: -1.2, y: -3))
            inner.addQuadCurve(to: CGPoint(x: 1.5, y: 0.2), control: CGPoint(x: 1.3, y: -2.8))
            inner.closeSubpath()
            ear.fill(inner, with: .color(cream.opacity(0.9)))
        }
    }

    private static func drawEye(_ pose: FoxPose, in head: GraphicsContext, at p: CGPoint) {
        let happy = pose.happy
        // Worry gives heavy, half-closed lids.
        let open = pose.eyeOpen * (1 - happy) * (1 - 0.45 * pose.worry)
        if open > 0.15 {
            let h = 2.7 * open
            head.fill(Ellipse().path(in: CGRect(x: p.x - 1.1, y: p.y - h / 2, width: 2.2, height: h)), with: .color(ink))
            head.fill(Circle().path(in: CGRect(x: p.x - 0.1, y: p.y - h / 2 + 0.3, width: 0.9, height: 0.9)),
                      with: .color(.white.opacity(Double(open))))
            if pose.worry > 0.25 {
                // A slanted brow above the eye.
                var brow = Path()
                brow.move(to: CGPoint(x: p.x - 1.5, y: p.y - 2.3))
                brow.addLine(to: CGPoint(x: p.x + 1.3, y: p.y - 2.9))
                head.stroke(brow, with: .color(ink.opacity(Double(min(1, (pose.worry - 0.25) * 2)))),
                            style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
            }
        } else {
            // Closed: a line when blinking, a happy "^" when smiling.
            var lid = Path()
            lid.move(to: CGPoint(x: p.x - 1.3, y: p.y + 0.2))
            lid.addQuadCurve(to: CGPoint(x: p.x + 1.3, y: p.y + 0.2),
                             control: CGPoint(x: p.x, y: p.y - 1.6 * max(happy, 0.2)))
            head.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        }
    }

    // MARK: - Asleep (curled up)

    private static func drawAsleep(_ pose: FoxPose, in ctx: GraphicsContext) {
        let breath = CGFloat(sin(pose.zzz * 1.6)) * 0.35
        // Round curled body.
        ctx.fill(
            Ellipse().path(in: CGRect(x: -12, y: -12.5 - breath, width: 23, height: 12.5 + breath)),
            with: .linearGradient(Gradient(colors: [furLight, fur, furShade]),
                                  startPoint: CGPoint(x: 0, y: -12), endPoint: CGPoint(x: 0, y: 0))
        )
        // Tail wrapped round the front, white tip under the chin.
        var tail = Path()
        tail.move(to: CGPoint(x: -11, y: -4))
        tail.addCurve(to: CGPoint(x: 12, y: -2.5), control1: CGPoint(x: -9, y: 1.5), control2: CGPoint(x: 6, y: 1.5))
        tail.addCurve(to: CGPoint(x: -6, y: -5.5), control1: CGPoint(x: 6, y: -6.5), control2: CGPoint(x: -2, y: -6.5))
        tail.closeSubpath()
        ctx.fill(tail, with: .color(fur))
        var tip = ctx
        tip.clip(to: tail)
        tip.fill(Ellipse().path(in: CGRect(x: 7, y: -7, width: 8, height: 7)), with: .color(cream))

        // Head resting on the tail, eyes shut.
        var head = ctx
        head.translateBy(x: 5.5, y: -8.5)
        head.fill(Ellipse().path(in: CGRect(x: -5, y: -4.2, width: 10.5, height: 8.4)), with: .color(fur))
        var muzzle = Path()
        muzzle.move(to: CGPoint(x: 0, y: 1))
        muzzle.addQuadCurve(to: CGPoint(x: 7.5, y: 1.6), control: CGPoint(x: 5, y: -1.5))
        muzzle.addQuadCurve(to: CGPoint(x: 0, y: 3.8), control: CGPoint(x: 4.5, y: 4))
        muzzle.closeSubpath()
        head.fill(muzzle, with: .color(cream))
        head.fill(Ellipse().path(in: CGRect(x: 6.6, y: 0.4, width: 2.1, height: 1.7)), with: .color(ink))
        drawEar(in: head, base: CGPoint(x: -1.5, y: -3), tilt: -0.75, shade: false)
        var lid = Path()
        lid.move(to: CGPoint(x: 1.6, y: -0.6))
        lid.addQuadCurve(to: CGPoint(x: 4.2, y: -0.6), control: CGPoint(x: 2.9, y: 0.7))
        head.stroke(lid, with: .color(ink), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        // Collar peeking out.
        ctx.fill(Capsule().path(in: CGRect(x: 1, y: -5.2, width: 5, height: 1.8)), with: .color(collar))
    }

    private static func drawZzz(_ pose: FoxPose, in ctx: GraphicsContext, side: CGFloat) {
        guard pose.sleep > 0.6 else { return }
        for i in 0..<3 {
            let t = (pose.zzz / 2.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            let size = 3.5 + 2.5 * t
            let opacity = sin(t * .pi) * Double(pose.sleep)
            var z = ctx
            z.opacity = opacity
            z.draw(
                Text("z").font(.system(size: size, weight: .bold, design: .rounded)).foregroundStyle(collarGlow),
                at: CGPoint(x: side * (9 + 6 * t), y: -16 - 14 * t)
            )
        }
    }
}
