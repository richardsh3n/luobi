import Foundation

// Stub SerialPort so Controller.swift compiles without real serial I/O.
final class SerialPort: PlotPort {
    let virtual = false
    var onLine: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    static func devices() -> [String] { [] }
    init(_ path: String, baud: Int) { fatalError("Physical serial forbidden in test") }
    func start() throws { fatalError() }
    func send(_ bytes: String) throws { fatalError() }
    func close() {}
}

private final class VirtualJinqianBoard: PlotPort {
    let virtual = true
    var onLine: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var position: XYZ
    var initialState: String
    var sentLines = [String]()
    var events = [String]()
    private var open = false

    init(position: XYZ, state: String = "Idle") {
        self.position = position
        self.initialState = state
    }

    func start() throws { open = true }
    func close() { open = false }

    private func emit(_ s: String) {
        DispatchQueue.main.async { [weak self] in
            if let self, self.open { self.onLine?(s) }
        }
    }

    private func status(_ state: String? = nil) -> String {
        let st = state ?? initialState
        return "<\(st)|MPos:\(fixed(position.x)),\(fixed(position.y)),\(fixed(position.z))|FS:0,0|Pn:XY|WCO:20.600,71.825,5.000>"
    }

    func send(_ bytes: String) throws {
        guard open else { throw LuobiError("closed") }
        let line = bytes.trimmingCharacters(in: .whitespacesAndNewlines)
        events.append(line)
        if line != "?" { sentLines.append(line) }
        switch line {
        case "?":
            emit(status())
        case "$I":
            emit("[VER:1.3a.20221114:]")
            emit("[OPT:MPHB]")
            emit("[MSG:Mode=BT:Name=BtWriter(00:00:00:00:00:00):Status=Not connected]")
            emit("ok")
        case "$$":
            for s in ["$3=7","$5=1","$10=1","$13=0","$20=0","$21=0","$22=0","$23=7","$30=1000","$31=0","$32=0",
                      "$100=80.000","$101=80.000","$102=100.000","$110=5000.000","$111=5000.000","$112=8000.000",
                      "$120=3000.000","$121=3000.000","$122=8000.000","$130=300.000","$131=300.000","$132=300.000","ok"] {
                emit(s)
            }
        case "!":
            emit(status("Hold:0"))
        case "\u{18}":
            emit("Grbl 1.3a")
        default:
            for token in line.split(separator: " ") {
                if let val = Double(token.dropFirst()) {
                    switch token.first {
                    case "X": position.x = line.contains("G91") ? position.x + val : val
                    case "Y": position.y = line.contains("G91") ? position.y + val : val
                    case "Z": position.z = line.contains("G91") ? position.z + val : val
                    default: break
                    }
                }
            }
            emit("ok")
            if injectRunDropStatus && line.hasPrefix("G53 G1 Z") && line.contains("F3000") {
                injectRunDropStatus = false
                emit(status("Run"))
            }
        }
    }
    var injectRunDropStatus = false
}

private func check(_ ok: Bool, _ msg: String, line: Int = #line) {
    if !ok {
        print("FAIL line \(line): \(msg)")
        exit(1)
    }
}

private func spin(until cond: () -> Bool, timeout: Double = 4.0) {
    let end = Date().addingTimeInterval(timeout)
    while !cond() && Date() < end {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

private func testHardwareTuning() {
    let suite = "StreamlinedTest-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    var cfg = HardwareTuning.defaultConfig
    check(cfg.preset == .standard, "default preset standard")
    check(HardwareTuning.storageKey == "Luobi.HardwareTuning.v3", "storage key v3")
    check(cfg.penDrop == 5.0, "default penDrop 5.0")
    check(cfg.writeFeed == 3000 && cfg.travelFeed == 4200 && cfg.downFeed == 3000 && cfg.upFeed == 4800, "default feeds")
    check(cfg.orientation == .flipY && cfg.parkAtLastStroke, "default orientation and park")

    cfg.penDrop = 99
    cfg.writeFeed = 10
    cfg.travelFeed = 99999
    cfg.downFeed = 5
    cfg.upFeed = 20000
    cfg.normalize()
    check(cfg.penDrop == 8.0 && cfg.writeFeed == 600 && cfg.travelFeed == 6000 && cfg.downFeed == 300 && cfg.upFeed == 8000, "clamping bounds")

    cfg.applyPreset(.steady)
    check(cfg.writeFeed == 2400 && cfg.travelFeed == 3600 && cfg.downFeed == 2400 && cfg.upFeed == 3600 && cfg.writingTempo == .fluid, "steady preset")
    cfg.applyPreset(.standard)
    check(cfg.writeFeed == 3000 && cfg.travelFeed == 4200 && cfg.downFeed == 3000 && cfg.upFeed == 4800 && cfg.writingTempo == .fast, "standard preset")
    cfg.applyPreset(.fast)
    check(cfg.writeFeed == 3600 && cfg.travelFeed == 4800 && cfg.downFeed == 3600 && cfg.upFeed == 5400 && cfg.writingTempo == .fast, "fast preset")

    cfg.penDrop = 3.2
    cfg.save(to: defaults)
    let loaded = HardwareTuning.load(from: defaults)
    check(loaded == cfg, "UserDefaults roundtrip")
    print("PASS HardwareTuning defaults, clamping, presets, and persistence")
}

private func testHandwrittenEverywhere() {
    var doc = Manuscript(title: "手写测试")
    doc.style = Format.handwrittenA4()
    doc.background = Data([0xFF, 0xD8, 0xFF, 0xD9]) // dummy backdrop marker (ignored by layout)
    doc.zones = [
        Zone(name: "正文", text: "实验结果 12.5 mm", area: Area(x: 20, y: 20, w: 120, h: 20), kind: .text),
        Zone(name: "表格", text: "100,25.5\n200,51.0", area: Area(x: 20, y: 50, w: 80, h: 24), kind: .table, table: TableSpec(rows: 2, columns: 2, rules: false, headings: false)),
        Zone(name: "公式", text: "P=\\frac{UI}{1000}", area: Area(x: 20, y: 85, w: 80, h: 24), kind: .formula)
    ]
    let res = Typesetter.make(doc)
    check(res.issue == nil && res.pages.count == 1, "layout single page")
    let plan = res.pages[0]
    check(plan.valid && !plan.strokes.isEmpty, "all zones valid single-line strokes")

    var rigidDoc = doc
    rigidDoc.style.face = .kai
    rigidDoc.style.script = .formal
    rigidDoc.style.penRhythm = nil
    rigidDoc.style.variation = 0
    let rigid = Typesetter.make(rigidDoc).pages[0]
    check(plan.strokes != rigid.strokes, "handwritten style differs from rigid kai/formal")

    // Verify table/formula strokes specifically differ when penRhythm + face=.pen are active
    let tableZone = doc.zones[1].id
    let formulaZone = doc.zones[2].id
    let handTable = Array(plan.strokes[plan.ranges[tableZone]!])
    let rigidTable = Array(rigid.strokes[rigid.ranges[tableZone]!])
    let handFormula = Array(plan.strokes[plan.ranges[formulaZone]!])
    let rigidFormula = Array(rigid.strokes[rigid.ranges[formulaZone]!])
    check(!handTable.isEmpty && handTable != rigidTable, "table digits use handwritten style")
    check(!handFormula.isEmpty && handFormula != rigidFormula, "formula uses handwritten style")

    // Removing backdrop produces byte-identical strokes (backdrop never sent to plotter)
    var noBg = doc
    noBg.background = nil
    let plain = Typesetter.make(noBg).pages[0]
    check(plain.strokes == plan.strokes, "PDF backdrop adds zero plotter strokes")
    print("PASS 100% handwritten rendering across prose, table, and formula (backdrop excluded)")
}

private func testStreamlinedController() {
    let suite = "StreamlinedCtrl-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    // 1. Alarm state sets alarmBlocked and never auto-unlocks
    let alarmCtrl = Controller(settings: defaults)
    let alarmBoard = VirtualJinqianBoard(position: XYZ(x: 13.525, y: 5.512, z: 4.5), state: "Alarm")
    alarmCtrl.attach(alarmBoard, name: "VirtualAlarm", timeoutSeconds: 5)
    spin { alarmCtrl.phase == .failed }
    check(alarmCtrl.alarmBlocked, "Alarm handshake sets alarmBlocked")
    check(!alarmBoard.sentLines.contains("$X"), "never sends $X automatically")
    alarmCtrl.disconnect()
    check(!alarmCtrl.alarmBlocked, "disconnect clears alarmBlocked")

    // 2. Idle Jinqian auto-arms with zero checkboxes, sets zero at Z=4.5, quickWrites immediately
    let c = Controller(settings: defaults)
    let startPos = XYZ(x: 13.525, y: 5.512, z: 4.5)
    let board = VirtualJinqianBoard(position: startPos, state: "Idle")
    c.attach(board, name: "VirtualJinqian", timeoutSeconds: 5)
    spin { c.idle }
    check(c.jinqianAvailable && !c.armed, "connected idle before arming")

    c.autoArmStreamlined(orientation: .flipY)
    check(c.armed && c.jinqianActive && c.paperOrientation == .flipY, "autoArmStreamlined succeeded without checkboxes")

    let ref = ReferencePair(name: "字样中心", a: Pt(105, 148.5), b: Pt(185, 148.5))
    c.setZeroHere(ref, size: Pt(210, 297))
    check(c.origin == startPos && c.registration.refs == ref, "zero captured at Z=4.500")

    // Build a simple 2-stroke plan near ref.a
    var plan = PagePlan()
    plan.append([Pt(105, 148.5), Pt(109, 148.5)])
    plan.append([Pt(105, 150.5), Pt(110, 150.5)])

    // quickWrite WITHOUT prior checkedLift or framed! Continuous ok-paced streaming.
    // Also inject a mid-stroke <Run|MPos:x,y,anchor.z + 5.0> status to regress the killer startOK bug.
    let customFeeds = CustomFeeds(write: 3000, travel: 4200, down: 3000, up: 4800)
    board.sentLines.removeAll()
    board.events.removeAll()
    board.injectRunDropStatus = true
    c.quickWrite(plan: plan, drop: 5.0, feeds: customFeeds, tempo: .fast, parkAtLastStroke: true)
    spin { c.phase == .ready }
    check(c.lastOK == .write, "quickWrite completed without prior test/frame or mid-stroke startOK abort")
    check(!board.injectRunDropStatus, "injected mid-stroke Run status was actually fired")
    check(c.waitingAtEnd, "quickWrite parked at end of last stroke")
    check(board.sentLines.contains("G53 G1 Z9.500 F3000"), "dropped +5.0 mm from 4.500 to 9.500 at F3000")
    check(board.sentLines.contains("G53 G1 Z4.500 F4800"), "lifted back to 4.500 at F4800")
    check(!board.sentLines.contains(where: { $0.contains("Z4 ") || $0.contains("Z-0.5") }), "no extra pre-lift below Z4.500")
    check(board.sentLines.contains(where: { $0.hasSuffix("F4200") }), "used custom travel feed F4200")
    check(board.sentLines.contains(where: { $0.hasSuffix("F3000") && $0.contains(" X") }), "used custom write feed F3000")
    check(abs(board.position.z - 4.5) < 0.001, "ended lifted at Z 4.500")
    if let firstZ = board.events.firstIndex(of: "G53 G1 Z4.500 F4800"),
       let lastDwell = board.events.lastIndex(of: "G4 P0.02") {
        let midEvents = board.events[firstZ...lastDwell]
        check(!midEvents.contains("?"), "zero mid-job '?' polls during continuous ok-paced streaming")
    } else {
        check(false, "missing expected start Z or end dwell in board events")
    }

    // quickTestDrop works immediately even while waitingAtEnd == true, and streams continuously
    board.sentLines.removeAll()
    board.events.removeAll()
    c.quickTestDrop(5.0)
    spin { c.phase == .ready }
    check(c.lastOK == .test, "quickTestDrop(5.0) worked from waitingAtEnd")
    check(board.sentLines.contains("G53 G1 Z9.500 F1200") && board.sentLines.contains("G4 P1.2") && board.sentLines.contains("G53 G1 Z4.500 F2400"), "continuous quickTestDrop F1200/G4P1.2/F2400")
    check(board.sentLines.allSatisfy { !$0.contains(" X") && !$0.contains(" Y") }, "quickTestDrop zero XY motion")
    if let firstZ = board.events.firstIndex(of: "G53 G1 Z4.500 F2400"),
       let lastDwell = board.events.lastIndex(of: "G4 P0.02") {
        let midEvents = board.events[firstZ...lastDwell]
        check(!midEvents.contains("?"), "zero mid-test '?' polls during continuous quickTestDrop")
    } else {
        check(false, "missing expected continuous quickTestDrop events")
    }

    // Repeat quickWrite directly from parked endpoint with drop > 5.0 mm (6.2 mm)
    c.setZeroHere(ref, size: Pt(210, 297))
    board.position = startPos
    c.setZeroHere(ref, size: Pt(210, 297))
    // Re-set via fresh write to enter waitingAtEnd, then verify jog unlocks automatically
    board.sentLines.removeAll()
    board.events.removeAll()
    c.quickWrite(plan: plan, drop: 6.2, feeds: customFeeds, tempo: .fast, parkAtLastStroke: true)
    spin { c.phase == .ready }
    check(c.lastOK == .write && c.waitingAtEnd, "repeat quickWrite parked at end")
    check(board.sentLines.contains("G53 G1 Z10.700 F3000"), "dropped +6.2 mm from 4.500 to 10.700 at F3000")
    check(abs(board.position.z - 4.5) < 0.001, "repeat write ended lifted at Z 4.500")

    // streamlinedNudgePaper works right after waitingAtEnd == true (fast F5000 for 5mm)
    board.sentLines.removeAll()
    c.streamlinedNudgePaper(Pt(5, 0), xyRate: 5000)
    spin { c.phase == .ready }
    check(c.lastOK == .jog && !c.waitingAtEnd, "streamlinedNudgePaper unlocked parked state")
    check(board.sentLines == ["$J=G91 G21 X5 F5000"], "fast 5mm XY jog used F5000")

    // streamlinedJog Z works right after waitingAtEnd == true with F600 and 2mm step, clears origin
    c.setZeroHere(ref, size: Pt(210, 297))
    check(c.origin != nil, "origin set before Z jog")
    board.sentLines.removeAll()
    c.streamlinedJog("Z", 2.0)
    spin { c.phase == .ready }
    check(c.lastOK == .jog && c.origin == nil, "streamlinedJog Z cleared origin")
    check(board.sentLines == ["$J=G91 G21 Z2 F600"], "Z jog 2mm used F600")
    c.streamlinedJog("Z", -2.0)
    spin { c.phase == .ready }
    check(c.lastOK == .jog && abs(board.position.z - 4.5) < 0.001, "Z jog returned to 4.5mm")

    // Single-word startAtFirstInk anchor maps ink top-left directly to origin
    let inkOrigin = board.position
    var singlePlan = PagePlan()
    singlePlan.append([Pt(80, 120), Pt(90, 125)])
    let b = singlePlan.bounds!
    let firstInkRef = ReferencePair(name: "当前笔尖（笔迹左上）", a: Pt(b.x, b.y), b: Pt(b.right, b.y))
    c.setZeroHere(firstInkRef, size: Pt(210, 297))
    board.sentLines.removeAll()
    c.quickWrite(plan: singlePlan, drop: 5.0, feeds: customFeeds, tempo: .fast, parkAtLastStroke: true)
    spin { c.phase == .ready }
    check(c.lastOK == .write, "single-word firstInk write completed")
    let expectedStart = "G53 G1 X\(fixed(inkOrigin.x)) Y\(fixed(inkOrigin.y)) F4200"
    check(board.sentLines.contains(expectedStart), "firstInk write started right at current pen tip \(expectedStart)")

    // quickReturnA returns XY to origin cleanly
    board.sentLines.removeAll()
    c.quickReturnA()
    spin { c.phase == .ready }
    check(c.lastOK == .returnA && !c.waitingAtEnd && board.position.near(inkOrigin, tol: 0.01), "quickReturnA returned to origin")

    // setZeroHere offline returns false with clear Chinese message
    let offline = Controller(settings: defaults)
    check(!offline.setZeroHere(ref, size: Pt(210, 297)), "offline setZeroHere returns false")
    check(offline.message.contains("连接"), "offline setZeroHere gives Chinese hint")

    // setZeroHere auto-arms an idle connected Jinqian board and increments zeroRevision
    let c2 = Controller(settings: defaults)
    let b2 = VirtualJinqianBoard(position: XYZ(x: 20, y: 10, z: 4.0), state: "Idle")
    c2.attach(b2, name: "VirtualJinqian2", timeoutSeconds: 5)
    spin { c2.idle }
    check(!c2.armed && c2.zeroRevision == 0, "c2 starts idle and unarmed")
    let badRef = ReferencePair(name: "越界", a: Pt(250, 10), b: Pt(280, 10))
    check(!c2.setZeroHere(badRef, size: Pt(210, 297), orientation: .flipY), "out-of-bounds ref rejected")
    check(c2.message.contains("范围"), "out-of-bounds ref gives Chinese hint")
    check(c2.setZeroHere(ref, size: Pt(210, 297), orientation: .flipY), "setZeroHere auto-armed and succeeded")
    check(c2.armed && c2.zeroRevision == 1 && c2.origin == XYZ(x: 20, y: 10, z: 4.0), "zeroRevision incremented and origin stored")

    // quickHoverFirstStroke + idle status heartbeats preserve origin (no wipe!)
    var hoverPlan = PagePlan()
    hoverPlan.append([Pt(115, 155), Pt(125, 155)])
    c2.quickHoverFirstStroke(plan: hoverPlan)
    spin { c2.phase == .ready }
    check(c2.lastOK == .firstInk && c2.origin != nil, "origin preserved right after quickHoverFirstStroke")
    try? b2.send("?")
    try? b2.send("?")
    spin(until: { false }, timeout: 0.08)
    check(c2.origin == XYZ(x: 20, y: 10, z: 4.0), "idle heartbeats at hover position did not wipe origin")
    c2.quickFrame(plan: hoverPlan)
    spin { c2.phase == .ready }
    check(c2.lastOK == .frame && c2.origin != nil, "quickFrame succeeded after quickHoverFirstStroke")

    // setZeroHere succeeds cleanly from waitingAtEnd == true
    c2.quickWrite(plan: hoverPlan, drop: 5.0, feeds: customFeeds, tempo: .fast, parkAtLastStroke: true)
    spin { c2.phase == .ready }
    check(c2.waitingAtEnd, "c2 parked at end of stroke")
    let revBefore = c2.zeroRevision
    check(c2.setZeroHere(ref, size: Pt(210, 297), orientation: .flipY), "setZeroHere succeeded from waitingAtEnd")
    check(!c2.waitingAtEnd && c2.zeroRevision == revBefore + 1, "setZeroHere cleared waitingAtEnd and bumped zeroRevision")

    print("PASS Streamlined controller flow (Alarm guard, auto-arm, zero at Z4.5, mid-stroke startOK regression, continuous test/write, post-park XY/Z jogs, firstInk anchor, return A, zero reliability & hover preservation)")
}

@main struct StreamlinedFlowChecks {
    static func main() {
        testHardwareTuning()
        testHandwrittenEverywhere()
        testStreamlinedController()
        print("StreamlinedFlowChecks passed")
    }
}
