import SwiftUI
import ScoreFlow

/// Draws one page of the score from the MusicXML data with SwiftUI `Canvas`:
/// grand staff, clefs, key and time signatures, noteheads, stems, flags, dots, ledger lines,
/// accidentals, rests, barlines and repeat signs.
///
/// It is a deliberately simple engraver (no beams, ties or slurs): enough to read and follow
/// the demo pieces. The CLAUDE.md target is to overlay the performer's own PDF instead; see README.
struct ScorePageView: View {
    let score: Score
    let measures: [Int]               // written measure indices on this page
    let pageNumber: Int
    let pageCount: Int
    var highlightedMeasure: Int?

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                ScoreEngraver(score: score, measures: measures, size: size, highlighted: highlightedMeasure).draw(in: &ctx)
            }
            .overlay(alignment: .bottom) {
                Text("\(pageNumber + 1) / \(pageCount)")
                    .font(.caption).foregroundStyle(.secondary).padding(8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

private struct ScoreEngraver {
    let score: Score
    let measures: [Int]
    let size: CGSize
    let highlighted: Int?

    // Geometry
    var margin: CGFloat { max(24, size.width * 0.05) }
    var space: CGFloat { min(11, max(6, size.width / 95)) }          // distance between staff lines
    var grand: Bool { score.staves >= 2 }
    var staffGap: CGFloat { space * 7 }                                // between treble and bass staves
    var systemHeight: CGFloat { (grand ? space * 8 + staffGap : space * 4) + space * 9 }
    var measuresPerSystem: Int { size.width > 700 ? 4 : (size.width > 450 ? 3 : 2) }

    let ink = Color.black

    func draw(in ctx: inout GraphicsContext) {
        // Title on the first page.
        var top = margin
        if measures.first == 0 {
            ctx.draw(Text(score.title).font(.system(size: space * 2.4, weight: .semibold, design: .serif)).foregroundColor(ink),
                     at: CGPoint(x: size.width / 2, y: top + space * 1.5))
            if !score.composer.isEmpty {
                ctx.draw(Text(score.composer).font(.system(size: space * 1.3, design: .serif)).foregroundColor(ink),
                         at: CGPoint(x: size.width - margin, y: top + space * 4), anchor: .trailing)
            }
            top += space * 7
        }
        let systems = stride(from: 0, to: measures.count, by: measuresPerSystem).map {
            Array(measures[$0..<min($0 + measuresPerSystem, measures.count)])
        }
        for (k, sys) in systems.enumerated() {
            let y = top + space * 4 + CGFloat(k) * systemHeight
            if y + systemHeight > size.height + space * 4 { break }
            drawSystem(sys, top: y, in: &ctx)
        }
    }

    // MARK: Staff positions

    func trebleTop(_ sysTop: CGFloat) -> CGFloat { sysTop }
    func bassTop(_ sysTop: CGFloat) -> CGFloat { sysTop + space * 4 + staffGap }

    /// y of a diatonic step on a staff. Treble top line = F5, bass top line = A3.
    func y(diatonic d: Int, staff: Int, sysTop: CGFloat) -> CGFloat {
        if staff >= 2 && grand { return bassTop(sysTop) + CGFloat(26 - d) * space / 2 }
        return trebleTop(sysTop) + CGFloat(38 - d) * space / 2
    }

    func drawSystem(_ sys: [Int], top: CGFloat, in ctx: inout GraphicsContext) {
        let left = margin, right = size.width - margin
        let staves = grand ? [1, 2] : [1]
        // Staff lines
        for st in staves {
            let t = st == 1 ? trebleTop(top) : bassTop(top)
            for i in 0..<5 { line(&ctx, CGPoint(x: left, y: t + CGFloat(i) * space), CGPoint(x: right, y: t + CGFloat(i) * space), 0.8) }
        }
        let bottom = grand ? bassTop(top) + space * 4 : top + space * 4
        line(&ctx, CGPoint(x: left, y: top), CGPoint(x: left, y: bottom), 1)
        if grand {   // brace substitute: thick line
            line(&ctx, CGPoint(x: left - 4, y: top), CGPoint(x: left - 4, y: bottom), 2.5)
        }

        // Clefs, key signature, time signature at the start of each system.
        let first = score.measures[sys[0]]
        var x = left + space * 0.6
        ctx.draw(Text("𝄞").font(.system(size: space * 6.2)).foregroundColor(ink), at: CGPoint(x: x + space * 1.2, y: trebleTop(top) + space * 2.3))
        if grand {
            ctx.draw(Text("𝄢").font(.system(size: space * 5.2)).foregroundColor(ink), at: CGPoint(x: x + space * 1.2, y: bassTop(top) + space * 1.8))
        }
        x += space * 3.2
        x = drawKey(first.keyFifths, x: x, top: top, in: &ctx)
        if sys[0] == 0 || score.measures[max(0, sys[0] - 1)].time != first.time {
            for st in staves {
                let t = st == 1 ? trebleTop(top) : bassTop(top)
                ctx.draw(Text("\(first.time.beats)").font(.system(size: space * 2.3, weight: .heavy, design: .serif)).foregroundColor(ink), at: CGPoint(x: x + space, y: t + space))
                ctx.draw(Text("\(first.time.beatType)").font(.system(size: space * 2.3, weight: .heavy, design: .serif)).foregroundColor(ink), at: CGPoint(x: x + space, y: t + space * 3))
            }
            x += space * 2.6
        }
        // Measure number
        ctx.draw(Text(first.number).font(.system(size: space * 1.1)).foregroundColor(.gray), at: CGPoint(x: left, y: top - space * 1.6), anchor: .leading)

        // Measures share the remaining width in proportion to their content.
        let weights = sys.map { mi -> CGFloat in
            let m = score.measures[mi]
            let onsets = Array(Set(m.notes.filter { !$0.isGrace }.map(\.onsetBeats))).sorted()
            var w: CGFloat = 1.5
            for (k, o) in onsets.enumerated() { w += Self.slotWidth((k + 1 < onsets.count ? onsets[k + 1] : m.lengthBeats) - o) }
            return w
        }
        let total = weights.reduce(0, +)
        var mx = x
        for (k, mi) in sys.enumerated() {
            let w = (right - x) * weights[k] / total
            drawMeasure(mi, x0: mx, x1: mx + w, top: top, bottom: bottom, in: &ctx)
            mx += w
        }
    }

    /// Horizontal room for a note lasting `beats` quarter notes (1 for a quarter).
    static func slotWidth(_ beats: Double) -> CGFloat { CGFloat(max(0.75, 1 + log2(max(beats, 0.25)) * 0.6)) }

    func drawKey(_ fifths: Int, x: CGFloat, top: CGFloat, in ctx: inout GraphicsContext) -> CGFloat {
        guard fifths != 0 else { return x }
        let sharpT = [38, 35, 39, 36, 33, 37, 34], flatT = [34, 37, 33, 36, 32, 35, 31]   // F5 C5 G5 D5 A4 E5 B4 / B4 E5 A4 D5 G4 C5 F4
        let n = min(7, abs(fifths))
        let symbol = fifths > 0 ? "♯" : "♭"
        for i in 0..<n {
            let d = fifths > 0 ? sharpT[i] : flatT[i]
            ctx.draw(Text(symbol).font(.system(size: space * 2.2)).foregroundColor(ink),
                     at: CGPoint(x: x + CGFloat(i) * space, y: y(diatonic: d, staff: 1, sysTop: top) - (fifths < 0 ? space * 0.4 : 0)))
            if grand {
                ctx.draw(Text(symbol).font(.system(size: space * 2.2)).foregroundColor(ink),
                         at: CGPoint(x: x + CGFloat(i) * space, y: y(diatonic: d - 14, staff: 2, sysTop: top) - (fifths < 0 ? space * 0.4 : 0)))
            }
        }
        return x + CGFloat(n) * space + space * 0.6
    }

    func drawMeasure(_ mi: Int, x0: CGFloat, x1: CGFloat, top: CGFloat, bottom: CGFloat, in ctx: inout GraphicsContext) {
        let m = score.measures[mi]
        if highlighted == mi {
            ctx.fill(Path(CGRect(x: x0, y: top - space, width: x1 - x0, height: bottom - top + space * 2)),
                     with: .color(Color.accentColor.opacity(0.13)))
        }
        // Barlines and repeats
        if m.repeatBackward {
            line(&ctx, CGPoint(x: x1 - 4, y: top), CGPoint(x: x1 - 4, y: bottom), 1)
            line(&ctx, CGPoint(x: x1, y: top), CGPoint(x: x1, y: bottom), 3.5)
            repeatDots(x: x1 - 9, top: top, in: &ctx)
        } else {
            line(&ctx, CGPoint(x: x1, y: top), CGPoint(x: x1, y: bottom), 1)
        }
        if m.repeatForward {
            line(&ctx, CGPoint(x: x0 + 1.5, y: top), CGPoint(x: x0 + 1.5, y: bottom), 3.5)
            line(&ctx, CGPoint(x: x0 + 5.5, y: top), CGPoint(x: x0 + 5.5, y: bottom), 1)
            repeatDots(x: x0 + 10, top: top, in: &ctx)
        }
        let padL = space * (m.repeatForward ? 2.6 : 1.4), padR = space * 1.4
        // Engraver-style spacing: each onset gets room that grows with the time until the next
        // onset, but sub-linearly and with a minimum, so a short note next to a long one still
        // has space (pure proportional spacing would make eighths collide).
        let onsets = Array(Set(m.notes.filter { !$0.isGrace }.map(\.onsetBeats))).sorted()
        var slotStart: [Double: CGFloat] = [:]
        var acc: CGFloat = 0
        for (k, o) in onsets.enumerated() {
            slotStart[o] = acc
            let next = k + 1 < onsets.count ? onsets[k + 1] : m.lengthBeats
            acc += Self.slotWidth(next - o)
        }
        let scale = (x1 - x0 - padL - padR) / max(acc, 0.001)
        func xFor(_ beat: Double) -> CGFloat { x0 + padL + (slotStart[beat] ?? 0) * scale }
        // Group notes into chords: same staff, voice and onset share one stem.
        let groups = Dictionary(grouping: m.notes.filter { !$0.isGrace }) { "\($0.staff)-\($0.voice)-\($0.onsetBeats)" }
        for (_, notes) in groups {
            let first = notes[0]
            let x = xFor(first.onsetBeats)
            if first.isRest {
                drawRest(first, x: x, top: top, in: &ctx)
                continue
            }
            let staff = grand ? first.staff : 1
            let ds = notes.compactMap { $0.pitch?.diatonicIndex }
            let middle = staff >= 2 && grand ? 22 : 34                       // D3 / B4: middle line
            let avg = Double(ds.reduce(0, +)) / Double(ds.count)
            let stemUp = avg < Double(middle)
            let filled = !(first.type == "half" || first.type == "whole")
            for n in notes {
                guard let p = n.pitch else { continue }
                let ny = y(diatonic: p.diatonicIndex, staff: staff, sysTop: top)
                ledgerLines(p.diatonicIndex, staff: staff, x: x, top: top, in: &ctx)
                let head = Path(ellipseIn: CGRect(x: x - space * 0.62, y: ny - space * 0.45, width: space * 1.24, height: space * 0.9))
                    .applying(CGAffineTransform(translationX: -x, y: -ny).concatenating(CGAffineTransform(rotationAngle: -0.35)).concatenating(CGAffineTransform(translationX: x, y: ny)))
                if filled { ctx.fill(head, with: .color(ink)) } else { ctx.stroke(head, with: .color(ink), lineWidth: 1.4) }
                if let acc = accidental(for: n, key: m.keyFifths) {
                    ctx.draw(Text(acc).font(.system(size: space * 2)).foregroundColor(ink), at: CGPoint(x: x - space * 1.6, y: ny))
                }
                for d in 0..<n.dots {
                    ctx.fill(Path(ellipseIn: CGRect(x: x + space * (1.0 + CGFloat(d) * 0.6), y: ny - space * 0.35 - (p.diatonicIndex % 2 == 0 ? space * 0.5 : 0), width: space * 0.35, height: space * 0.35)), with: .color(ink))
                }
            }
            guard first.type != "whole" else { continue }
            let ys = notes.compactMap { $0.pitch }.map { y(diatonic: $0.diatonicIndex, staff: staff, sysTop: top) }
            let stemX = stemUp ? x + space * 0.58 : x - space * 0.58
            let from = stemUp ? ys.max()! : ys.min()!
            let to = stemUp ? ys.min()! - space * 3.4 : ys.max()! + space * 3.4
            line(&ctx, CGPoint(x: stemX, y: from), CGPoint(x: stemX, y: to), 1.1)
            let flags = first.type == "eighth" ? 1 : (first.type == "16th" ? 2 : 0)
            for f in 0..<flags {
                var path = Path()
                let fy = to + (stemUp ? 1 : -1) * CGFloat(f) * space * 0.8
                path.move(to: CGPoint(x: stemX, y: fy))
                path.addQuadCurve(to: CGPoint(x: stemX + space * 1.0, y: fy + (stemUp ? 1 : -1) * space * 2.2),
                                  control: CGPoint(x: stemX + space * 1.3, y: fy + (stemUp ? 1 : -1) * space * 0.9))
                ctx.stroke(path, with: .color(ink), lineWidth: 1.6)
            }
        }
    }

    /// Show an accidental when the score prints one; otherwise when the note's alteration differs
    /// from what the key signature implies (a simplification of engraving rules: no courtesy
    /// accidentals and no carrying through the bar).
    func accidental(for n: ScoreNote, key: Int) -> String? {
        if let printed = n.printedAccidental {
            switch printed {
            case "sharp": return "♯"
            case "flat": return "♭"
            case "natural": return "♮"
            case "double-sharp": return "𝄪"
            case "flat-flat": return "𝄫"
            default: return nil
            }
        }
        guard let p = n.pitch else { return nil }
        let sharps = ["F", "C", "G", "D", "A", "E", "B"], flats = ["B", "E", "A", "D", "G", "C", "F"]
        var implied = 0
        if key > 0, sharps.prefix(key).contains(p.step) { implied = 1 }
        if key < 0, flats.prefix(-key).contains(p.step) { implied = -1 }
        guard p.alter != implied else { return nil }
        switch p.alter { case 1: return "♯"; case -1: return "♭"; case 0: return "♮"; case 2: return "𝄪"; default: return "𝄫" }
    }

    func ledgerLines(_ d: Int, staff: Int, x: CGFloat, top: CGFloat, in ctx: inout GraphicsContext) {
        let (low, high) = staff >= 2 && grand ? (18, 26) : (30, 38)      // bottom line G2/E4, top line A3/F5
        var steps: [Int] = []
        if d >= high + 2 { steps = Array(stride(from: high + 2, through: d, by: 2)) }
        if d <= low - 2 { steps = Array(stride(from: low - 2, through: d, by: -2)) }
        for s in steps {
            let ly = y(diatonic: s, staff: staff, sysTop: top)
            line(&ctx, CGPoint(x: x - space * 1.0, y: ly), CGPoint(x: x + space * 1.0, y: ly), 1)
        }
    }

    func drawRest(_ n: ScoreNote, x: CGFloat, top: CGFloat, in ctx: inout GraphicsContext) {
        let t = (grand && n.staff >= 2) ? bassTop(top) : trebleTop(top)
        switch n.type ?? (n.durationBeats >= 4 ? "whole" : "quarter") {
        case "whole":
            ctx.fill(Path(CGRect(x: x - space * 0.6, y: t + space, width: space * 1.2, height: space * 0.5)), with: .color(ink))
        case "half":
            ctx.fill(Path(CGRect(x: x - space * 0.6, y: t + space * 1.5, width: space * 1.2, height: space * 0.5)), with: .color(ink))
        default:
            ctx.draw(Text("𝄽").font(.system(size: space * 3.4)).foregroundColor(ink), at: CGPoint(x: x, y: t + space * 2))
        }
    }

    func repeatDots(x: CGFloat, top: CGFloat, in ctx: inout GraphicsContext) {
        for t in grand ? [trebleTop(top), bassTop(top)] : [trebleTop(top)] {
            for yy in [t + space * 1.5, t + space * 2.5] {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: yy - 2, width: 4, height: 4)), with: .color(ink))
            }
        }
    }

    func line(_ ctx: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ w: CGFloat) {
        var p = Path(); p.move(to: a); p.addLine(to: b)
        ctx.stroke(p, with: .color(ink), lineWidth: w)
    }
}
