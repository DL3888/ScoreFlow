#!/usr/bin/env python3
"""Generates the bundled demo scores as plain MusicXML 4.0 (score-partwise).

Why generated: the demo pieces must be musically correct and their structure (repeats, page
breaks) must be known exactly, because the tests and the benchmark check page turns against it.

  ode_to_joy.musicxml  Beethoven, "Ode to Joy" theme (public domain), simple piano arrangement:
                       melody in the right hand, half-note triads in the left hand.
                       Bars 9-16 are repeated; engraved page breaks before bars 7 and 13, so
                       the play order 1-16, 9-16 needs 3 forward turns and 1 backward turn.
  scale.musicxml       C major scale, 2 octaves up and down: the monophonic test case.
"""
import os, sys

DIV = 2  # divisions per quarter: an eighth note = 1
TYPES = {1: ("eighth", 0), 2: ("quarter", 0), 3: ("quarter", 1), 4: ("half", 0), 6: ("half", 1), 8: ("whole", 0)}

def pitch_xml(p):
    step, octave = p[0], int(p[-1])
    alter = 1 if "#" in p else (-1 if p[1:-1] == "b" else 0)
    a = f"<alter>{alter}</alter>" if alter else ""
    return f"<pitch><step>{step}</step>{a}<octave>{octave}</octave></pitch>"

def note_xml(pitches, dur, staff, voice):
    typ, dots = TYPES[dur]
    out = []
    for k, p in enumerate(pitches):
        chord = "<chord/>" if k else ""
        body = pitch_xml(p) if p != "R" else "<rest/>"
        out.append(f"<note>{chord}{body}<duration>{dur}</duration><voice>{voice}</voice>"
                   f"<type>{typ}</type>{'<dot/>' * dots}<staff>{staff}</staff></note>")
    return "".join(out)

def measure_xml(num, rh, lh, first=False, attrs="", extra_start="", extra_end="", new_page=False):
    s = [f'<measure number="{num}">']
    if new_page:
        s.append('<print new-page="yes"/>')
    if first:
        s.append(f"<attributes><divisions>{DIV}</divisions><key><fifths>0</fifths></key>"
                 "<time><beats>4</beats><beat-type>4</beat-type></time><staves>2</staves>"
                 "<clef number=\"1\"><sign>G</sign><line>2</line></clef>"
                 "<clef number=\"2\"><sign>F</sign><line>4</line></clef></attributes>"
                 '<direction placement="above"><direction-type><metronome><beat-unit>quarter</beat-unit>'
                 '<per-minute>100</per-minute></metronome></direction-type><sound tempo="100"/></direction>')
    s.append(extra_start)
    total = 0
    for pitches, dur in rh:
        s.append(note_xml(pitches, dur, 1, 1)); total += dur
    s.append(f"<backup><duration>{total}</duration></backup>")
    for pitches, dur in lh:
        s.append(note_xml(pitches, dur, 2, 5))
    s.append(extra_end)
    s.append("</measure>")
    return "".join(s)

def doc(title, composer, measures):
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<score-partwise version="4.0">'
            f"<work><work-title>{title}</work-title></work>"
            f'<identification><creator type="composer">{composer}</creator></identification>'
            '<part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>'
            '<part id="P1">' + "".join(measures) + "</part></score-partwise>\n")

I = ["C3", "E3", "G3"]
V = ["B2", "D3", "G3"]
q = lambda p: ([p], 2)
e = lambda p: ([p], 1)
h = lambda p: ([p], 4)
dq = lambda p: ([p], 3)

A1 = [q("E4"), q("E4"), q("F4"), q("G4")]
A2 = [q("G4"), q("F4"), q("E4"), q("D4")]
A3 = [q("C4"), q("C4"), q("D4"), q("E4")]
END1 = [dq("E4"), e("D4"), h("D4")]
END2 = [dq("D4"), e("C4"), h("C4")]
B1 = [q("D4"), q("D4"), q("E4"), q("C4")]
B2 = [q("D4"), e("E4"), e("F4"), q("E4"), q("C4")]
B3 = [q("D4"), e("E4"), e("F4"), q("E4"), q("D4")]
B4 = [q("C4"), q("D4"), h("G3")]

W = lambda chord: [(chord, 8)]
HH = lambda c1, c2: [(c1, 4), (c2, 4)]

bars = [
    (A1, W(I)), (A2, W(V)), (A3, W(I)), (END1, HH(I, V)),
    (A1, W(I)), (A2, W(V)), (A3, W(I)), (END2, HH(V, I)),
    (B1, HH(V, I)), (B2, HH(V, I)), (B3, W(V)), (B4, HH(I, ["G2", "D3"])),
    (A1, W(I)), (A2, W(V)), (A3, W(I)), (END2, HH(V, I)),
]
ms = []
for i, (rh, lh) in enumerate(bars, start=1):
    start = '<barline location="left"><bar-style>heavy-light</bar-style><repeat direction="forward"/></barline>' if i == 9 else ""
    end = '<barline location="right"><bar-style>light-heavy</bar-style><repeat direction="backward"/></barline>' if i == 16 else ""
    ms.append(measure_xml(i, rh, lh, first=(i == 1), extra_start=start, extra_end=end, new_page=i in (7, 13)))
ode = doc("Ode to Joy (theme)", "Ludwig van Beethoven, arr. ScoreFlow", ms)

scale_notes = ["C4", "D4", "E4", "F4", "G4", "A4", "B4", "C5", "D5", "E5", "F5", "G5", "A5", "B5", "C6"]
seq = scale_notes + scale_notes[-2::-1]  # up and back down: 29 notes
seq += ["R"] * ((4 - len(seq) % 4) % 4)  # rests to complete the last bar
sm = []
for k in range(0, len(seq), 4):
    rh = [q(p) for p in seq[k:k + 4]]
    sm.append(measure_xml(k // 4 + 1, rh, [(["R"], 8)], first=(k == 0), new_page=(k // 4) in (4,)))
scale = doc("C Major Scale (2 octaves)", "Exercise", sm)

out = sys.argv[1] if len(sys.argv) > 1 else "Sources/ScoreFlow/Resources"
os.makedirs(out, exist_ok=True)
open(os.path.join(out, "ode_to_joy.musicxml"), "w").write(ode)
open(os.path.join(out, "scale.musicxml"), "w").write(scale)
print("wrote", out)
