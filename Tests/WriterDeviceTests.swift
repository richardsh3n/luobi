import Foundation

// Error out even if a future test accidentally calls connect() instead of attach().
// The test build links only PlotPort from Transport.swift.
final class SerialPort: PlotPort {
    let virtual=false
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    static func devices()->[String] {fatalError("Hardware discovery is forbidden")}
    init(_ path:String="",baud:Int=115200){fatalError("Hardware and demo ports are forbidden")}
    func start() throws {fatalError()}
    func send(_ bytes:String) throws {fatalError()}
    func close(){fatalError()}
}
typealias DemoPort=SerialPort

private func check(_ condition:@autoclosure ()->Bool,_ detail:@autoclosure ()->String,
                   line:Int=#line) {
    guard condition() else {
        FileHandle.standardError.write(Data("FAIL WriterDeviceTests.swift:\(line) \(detail())\n".utf8))
        exit(1)
    }
}

private struct BoardInfo {
    static let address="00:00:00:00:00:00"
    static let bt="[MSG:Mode=BT:Name=BtWriter(\(address)):Status=Not connected]"
    static let version="[VER:1.3a.20221114:]"
    static let opt="[OPT:MPHB]"
    var identity=[version,opt,bt]
    var settings=[5:1,13:0,20:0,21:0,22:0,32:0,100:80,101:80,102:100,
                  110:5000,111:5000,120:3000,121:3000,130:300,131:300,132:300]
    var extraSettings=[String]()
    var pins="XY"
    var finalPins:String?
    var extraStatus=""
    // Capture the observed controller settings independently of the production
    // predicate. The Bluetooth identity remains synthetic.
    static var jinqian:Self {
        var info=BoardInfo()
        info.settings=[3:7,5:1,10:1,13:0,20:0,21:0,22:0,23:7,30:1000,31:0,32:0,
                       100:80,101:80,102:100,110:5000,111:5000,112:8000,
                       120:3000,121:3000,122:8000,130:300,131:300,132:300]
        return info
    }
}

private final class Board: PlotPort {
    let virtual=false
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    var info:BoardInfo
    private(set) var sent=[String]()
    private(set) var started=false,closed=false
    private(set) var probes=0
    private(set) var point=XYZ.zero
    var jogReports=0
    var dropReports=Set<Int>()
    var reportedState:String?
    var feedbackBeforeAck=[String:String]()
    // The same lift text occurs more than once in a proof. Address feedback
    // and a missing acknowledgement by the 1-based command index as well.
    var earlyFeedback=[Int:String]()
    var dropAck=Set<Int>()
    var payload:[String] {sent.filter{$0 != "?" && $0 != "$I\n" && $0 != "$$\n"}}
    init(_ info:BoardInfo,point:XYZ = .zero){self.info=info;self.point=point}
    func start() throws {check(!started,"Duplicate start");started=true}
    func close(){closed=true}
    // Dispatch through the main run loop like the real transport. Replies
    // cannot synchronously reenter the controller from inside send().
    func reply(_ line:String) {
        DispatchQueue.main.async { [weak self] in self?.onLine?(line) }
    }
    func setInitialPoint(_ p:XYZ) {
        check(payload.isEmpty,"Only a fresh in-memory board can be repositioned")
        point=p;reply(status())
    }
    func status(_ state:String="Idle",at observed:XYZ?=nil)->String {
        let pins=probes<=1 ? info.pins:(info.finalPins ?? info.pins)
        let suffix=pins.isEmpty ? "":"|Pn:"+pins
        let point=observed ?? self.point
        let coords=[point.x,point.y,point.z].map{
            String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),$0)
        }.joined(separator:",")
        return "<\(state)|MPos:\(coords)|FS:0,0\(suffix)|WCO:20.600,71.825,5.000\(info.extraStatus)>"
    }
    func send(_ bytes:String) throws {
        check(started && !closed,"I/O outside active session")
        sent.append(bytes)
        switch bytes {
        case "?":
            probes+=1
            if dropReports.contains(probes) {return}
            if let state=reportedState {reply(status(state));return}
            if jogReports>0 {jogReports-=1;reply(status("Jog"))}
            else {reply(status())}
        case "$I\n":
            info.identity.forEach(reply);reply("ok")
        case "$$\n":
            for key in info.settings.keys.sorted() {reply("$\(key)=\(info.settings[key]!)")}
            info.extraSettings.forEach(reply);reply("ok")
        case "!","\u{18}":
            break // Abort tests inspect these control bytes and simulate lost status.
        default:
            let relative=bytes.hasPrefix("$J=G91 G21 ")
            check(bytes.hasSuffix("\n") && !bytes.dropLast().contains("\n") &&
                  (relative || bytes.hasPrefix("G53 G1 ") || bytes=="G21 G90 G94\n" ||
                   bytes.hasPrefix("G4 P")),"Unexpected command \(bytes.debugDescription)")
            for token in bytes.dropLast().split(separator:" ") {
                guard let value=Double(token.dropFirst()) else{continue}
                switch token.first {
                case "X":point.x=(relative ? point.x:0)+value
                case "Y":point.y=(relative ? point.y:0)+value
                case "Z":point.z=(relative ? point.z:0)+value
                default:break
                }
            }
            if let line=feedbackBeforeAck[bytes] {reply(line)}
            if let line=earlyFeedback[payload.count] {reply(line)}
            if !dropAck.contains(payload.count) {reply("ok")}
        }
    }
}

private final class Session {
    private final class Clock { var now=100.0 }
    private let clock=Clock()
    let c:Controller
    private(set) var board:Board
    var page=PagePlan()
    init(_ info:BoardInfo=BoardInfo()){
        let timer=clock
        c=Controller(uptime:{ timer.now })
        board=Board(info)
        page.append([Pt(22,35),Pt(26,38)])
        attach()
    }
    deinit {c.disconnect()}
    func attach(){
        c.attach(board,name:"in-memory-writer")
        check(board.started && !c.simulated && c.phase == .handshake && board.sent.isEmpty,
              "Expected nonvirtual startup delay")
        advance(2)
        check(board.sent==["?"] && c.phase == .handshake,"Status should be asynchronous")
        wait("handshake"){self.c.phase != .handshake}
    }
    func reconnect(_ info:BoardInfo=BoardInfo(),point:XYZ = .zero){
        c.disconnect()
        board=Board(info,point:point)
        attach()
    }
    func advance(_ seconds:Double){clock.now+=seconds;c.pulse()}
    func drain(){
        var processed=false
        DispatchQueue.main.async {processed=true}
        wait("queued replies"){processed}
    }
    func wait(_ label:String,until done:()->Bool) {
        let end=Date().addingTimeInterval(3)
        while !done() && Date()<end {
            RunLoop.main.run(until:Date().addingTimeInterval(0.002))
        }
        check(done(),"\(label) timed out in \(c.phase): \(c.message)")
    }
    func ready() {
        check(c.idle && c.isBtWriter && !c.armed && !c.xyOnly && c.needsXYConfirmation,
              "Expected locked BtWriter, got \(c.phase): \(c.message)")
        check(c.position == .zero && c.origin==nil && c.version=="1.3a.20221114" && c.inputPins=="XY",
              "MPos, version or input state incorrect")
        check(board.sent==["?","$I\n","$$\n","?"],"Handshake emitted \(board.sent)")
        check(!c.log.joined().contains(BoardInfo.address),"Bluetooth address appeared in controller log")
    }
    func noJob(_ label:String) {
        let sent=board.sent
        c.capture(.engineHeader);c.goToB();c.acceptB(scaleContent:false)
        for kind in [RunKind.test,.proof,.handProof,.frame,.write] {
            let input=kind.isProof ? PagePlan():page
            check(c.reason(kind,plan:input) != nil,"\(label) enabled \(kind)")
            c.run(kind,plan:input)
        }
        check(!c.armed && c.origin==nil && !c.checkingB && !c.checkedLift && c.framed==nil &&
              c.runKind==nil && board.sent==sent,"\(label) allowed registration, lift or a job")
    }
    func locked(_ label:String) {
        let sent=board.sent
        c.jog("X",0.1);c.jog("Y",1);c.jog("Z",0.1);c.nudgePaper(Pt(0.1,0))
        check(!c.xyOnly && !c.armed && sent==board.sent,"\(label) allowed motion")
        noJob(label)
    }
    func jog(_ axis:String,_ step:Double,_ rate:Int=400,perform:(()->Void)?=nil) {
        let before=board.payload.count,probes=board.probes
        let expected="$J=G91 G21 \(axis)\(fixed(step)) F\(axis=="Z" ? 100:rate)\n"
        // Deliver this acknowledgement after send has returned, on the same
        // main thread as receive(). Inspect that boundary before allowing any
        // asynchronous status callbacks to run, even on a loaded test host.
        board.dropAck.insert(before+1)
        if let perform {perform()} else {c.jog(axis,step,xyRate:rate)}
        check(c.phase == .send && board.payload.last==expected,"Missing \(expected): \(c.message)")
        board.dropAck.remove(before+1)
        board.onLine?("ok")
        check(c.phase == .finish,"Jog \(axis) \(step) skipped finish: \(c.phase), \(c.message), probes \(board.probes-probes)")
        c.jog("X",0.1)
        wait("jog idle"){!self.c.phase.busy}
        check(c.idle && c.lastOK == .jog && board.payload.count==before+1 &&
              board.probes>=probes+2 && c.position?.near(board.point,tol:0.001)==true,
              "Missing second confirmation or queued jog: \(c.message)")
        clock.now+=0.22
    }
    func run(_ kind:RunKind,expectedDrop:Double=5){
        check(c.reason(kind,plan:page)==nil,"\(kind) blocked: \(c.reason(kind,plan:page) ?? "")")
        let before=board.probes
        let checkZ=kind == .test && c.jinqianActive
        let priorLines=board.payload.count
        if checkZ {
            // Hold all three replies. A controller which asks for feedback
            // but advances on "ok" alone must also fail this test.
            board.dropReports.formUnion((before+1)...(before+3))
        }
        c.run(kind,plan:page)
        if checkZ {
            let a=c.origin!
            for (i,stop) in [(2,a.z),(3,a.z+expectedDrop),(5,a.z)].enumerated() {
                let (line,z)=stop
                wait("Jinqian lift line \(line)"){self.board.probes>=before+i+1 || self.c.phase != .send}
                drain()
                check(c.phase == .send && !c.checkedLift && c.acknowledged==line &&
                      board.payload.count==priorLines+line && board.probes==before+i+1 &&
                      board.sent.suffix(2)==["G53 G1 Z\(fixed(z)) F600\n","?"] &&
                      board.point==XYZ(x:a.x,y:a.y,z:z),
                      "Jinqian did not wait for MPos at stop \(i+1), Z\(z)")
                board.reply(board.status())
            }
            wait("first job confirmation"){self.board.probes>=before+4 || self.c.phase == .failed}
            check(!c.checkedLift,"Lift check accepted before the last two Idle samples")
        } else {
            // A writing job may ask for the lifted Z at A and after its
            // last stroke. Neither poll is the final two-Idle handshake.
            wait("job left send phase"){self.c.phase != .send}
            drain()
            check(board.probes>before,"Job reached finish without any position query")
        }
        check(c.phase == .finish,"Expected second independent status request: \(c.message)")
        // Drain the first queued Idle before advancing the fake clock.
        // Otherwise both replies may arrive under one statusOutstanding flag.
        drain()
        advance(0.25)
        wait("job idle"){!self.c.phase.busy}
        if checkZ {check(board.probes>=before+5 && c.checkedLift,"Missing Jinqian lift confirmations")}
        check(c.idle && c.lastOK==kind && c.atOrigin && c.armed && !c.xyOnly,"\(kind) failed: \(c.message)")
    }
}

private func testXYOnly(){
    let s=Session(),c=s.c,b=s.board
    s.ready()
    check(b.status()=="<Idle|MPos:0.000,0.000,0.000|FS:0,0|Pn:XY|WCO:20.600,71.825,5.000>",
          "Fixture does not represent observed hardware")
    check(c.profile.mode == .unset && c.profileIssue != nil,"Profile should be unconfirmed")
    s.locked("Fresh connection")
    c.allowManual(true,noXYLimitSwitches:true);s.locked("Missing pen profile")
    c.allowXYOnly(noXYLimitSwitches:false);s.locked("XY confirmation missing")
    c.allowXYOnly(noXYLimitSwitches:true)
    check(c.xyOnly && !c.armed && c.profile.mode == .unset,"XY trial should not require a pen type")
    s.noJob("XY-only")
    let before=b.sent
    for axis in ["X","Y"] {
        for d in [0.0,0.05,0.1001,-0.2,0.25,-0.75,0.999,1.001,2,-5,10,Double.nan,.infinity] {
            c.jog(axis,d)
        }
        for speed in [0,100,399,401,800,1200,3000] {c.jog(axis,1,xyRate:speed)}
    }
    for axis in ["Z","x","A","XY",""] {c.jog(axis,0.1)}
    c.nudgePaper(Pt(5,0));c.nudgePaper(Pt(0,-1),xyRate:800)
    check(c.xyJogRates(for:1)==[400] && before==b.sent,"XY trial accepted an invalid step or speed")
    b.jogReports=1
    let initial=b.probes
    for axis in ["X","Y"] {
        for d in [0.1,-0.1,0.5,-0.5,1,-1] {
            s.jog(axis,d)
            check(c.xyOnly && !c.armed && c.origin==nil,"XY jog leaked privileges")
        }
    }
    check(b.probes-initial>=25 && b.payload.count==12 && c.position == .zero,
          "Expected 12 signed steps, one busy reply and two independent Idle reports per step")
    s.noJob("XY-only after jogging")
    c.disarmXYOnly();s.locked("End XY trial")
    c.allowXYOnly(noXYLimitSwitches:true)
    c.setProfile(.demo);s.locked("Profile change")
    c.allowManual(true);s.locked("Default confirmation must be false")
    c.allowManual(true,noXYLimitSwitches:false);s.locked("Explicitly missing confirmation")
    c.allowXYOnly(noXYLimitSwitches:true)
    check(c.xyOnly && !c.armed,"Explicit XY trial with valid Z profile")
    let payload=b.payload
    c.jog("Z",0.1);c.jog("X",1,xyRate:1200)
    check(b.payload==payload,"A valid profile bypassed XY-only guard")
    c.allowManual(true);s.locked("Trial must not implicitly authorize a full profile")
    c.allowXYOnly(noXYLimitSwitches:true);s.reconnect();s.ready();s.locked("New connection")
    print("PASS BtWriter · locked by default, XY-only signed steps, F400, no queued moves, no Z/registration/jobs")
}

private func testProfile(){
    let s=Session(),c=s.c,b=s.board
    s.ready()
    c.setProfile(.demo);c.allowManual(true,noXYLimitSwitches:true)
    check(c.armed && !c.xyOnly && c.profileIssue==nil,"Valid Z profile rejected")
    c.allowXYOnly(noXYLimitSwitches:true)
    check(c.armed && !c.xyOnly,"XY trial overlapped full session")
    s.jog("X",2,800);s.jog("Z",0.1);s.jog("Z",-0.1)
    c.capture()
    check(c.atOrigin && !c.checkedLift && c.reason(.frame,plan:s.page) != nil,
          "Full profile bypassed lift test")
    s.run(.test)
    check(c.checkedLift && c.reason(.write,plan:s.page) != nil,"Writing before frame")
    s.run(.frame)
    check(c.framed==s.page.bounds,"Missing frame")
    s.run(.write)
    check(c.framed==nil && b.payload.contains("G53 G1 Z-0.800 F300\n") &&
          b.payload.contains("G53 G1 X28 Y-38 F1800\n"),"Z/XY writing path incorrect")
    c.allowManual(false);s.locked("Full authorization revoked")
    c.allowManual(true);s.locked("Rearming requires a fresh confirmation")
    c.allowManual(true,noXYLimitSwitches:true)
    s.reconnect();s.ready();s.locked("No full authorization after reconnect")

    var info=BoardInfo()
    info.extraStatus="|Ov:100,100,100"
    info.settings[30]=1000;info.settings[31]=0
    let pwm=Session(info)
    var p=MachineProfile.demo
    p.mode = .servo;p.servoUp=200;p.servoDown=650
    check(p.validation==nil && p.servoIssue(pwm.c.limits)==nil,"Servo test must use valid values")
    pwm.c.setProfile(p)
    pwm.c.allowManual(true,noXYLimitSwitches:true)
    check(pwm.c.profileIssue?.contains("OPT:V")==true,"MPHB does not imply variable spindle PWM")
    pwm.locked("BtWriter without OPT:V")
    info.identity=["[VER:1.1h.20190825:]","[OPT:V,15,128]"]
    info.pins=""
    let classic=Session(info)
    let grbl=classic.c
    check(grbl.idle && !grbl.isBtWriter && !grbl.needsXYConfirmation,"Ordinary Grbl misclassified")
    grbl.allowXYOnly(noXYLimitSwitches:true);classic.locked("Other firmware cannot open writer trial")
    grbl.setProfile(p);grbl.allowManual(true)
    check(grbl.armed && !grbl.xyOnly,"Ordinary Grbl PWM regression")
    print("PASS explicit Z profile · jog, capture, lift, frame, write, revoke, reconnect, PWM capability check")
}

private func testInvalidBoards() {
    let v=BoardInfo.version,o=BoardInfo.opt,m=BoardInfo.bt
    var bad=0
    func reject(_ info:BoardInfo,_ key:String){
        let s=Session(info)
        let c=s.c
        check(c.phase == .failed && !c.isOpen && !c.isBtWriter && s.board.closed,
              "Accepted bad handshake \(key) in \(c.phase)")
        c.setProfile(.demo);c.allowManual(true,noXYLimitSwitches:true)
        c.allowXYOnly(noXYLimitSwitches:true);s.locked(key)
        check(s.board.payload.isEmpty,"Motion during invalid handshake \(key)")
        bad+=1
    }
    for identity in [
        [v,o],[v,m],[o,m],[v,o,m,m],[v,o,o,m],[v,v,o,m],
        ["[VER:1.3a.20221113:]",o,m],["[VER:1.3b.20221114:]",o,m],
        ["[VER:1.1h.20190825:]","[OPT:V,15,128]",m],
        [v,"[OPT:MPH]",m],[v,"[OPT:MPHB,15,128]",m],[v,"[OPT:VMPHB]",m],
        [v,"[OPT:VMPHB,15,128]",m],[v,"[OPT:MPHB] extra",m]
    ] {
        var info=BoardInfo();info.identity=identity
        reject(info,"ID #\(bad)")
    }
    for (old,new) in [("BtWriter","OtherWriter"),("BtWriter","BtWriter2"),("Mode=BT","Mode=BLE"),
                      ("Not connected","Connected"),("Not connected","Not connected+Connected"),
                      ("Not connected","Unknown"),(BoardInfo.address,"00:00:00:00:00:GG"),
                      (BoardInfo.address,"00:00:00:00:00")] {
        var info=BoardInfo();info.identity=[v,o,m.replacingOccurrences(of:old,with:new)]
        reject(info,"BT #\(bad)")
    }
    for key in [5,13,20,21,22,32,100,101,110,111,120,121,130,131,132] {
        var info=BoardInfo();info.settings.removeValue(forKey:key)
        reject(info,"missing $\(key)")
    }
    for (key,value) in [(5,2),(21,-1),(32,1),(110,0),(121,-1),(132,0)] {
        var info=BoardInfo();info.settings[key]=value
        reject(info,"invalid $\(key)")
    }
    var info=BoardInfo();info.extraSettings=["$5=0"];reject(info,"contradictory $5")
    info=BoardInfo();info.finalPins="X";reject(info,"unstable pins")
    info=BoardInfo();info.extraStatus="|Pn:X";reject(info,"duplicate Pn")
    print("PASS \(bad) rejected handshakes · version, board, OPT, Bluetooth, settings, input changes")
}

private func testInputGuards(){
    func deny(_ info:BoardInfo,_ label:String) {
        let s=Session(info),c=s.c
        check(!c.needsXYConfirmation,"Unsafe exception for \(label)")
        c.setProfile(.demo)
        c.allowXYOnly(noXYLimitSwitches:true);s.locked(label)
        c.allowManual(true,noXYLimitSwitches:true);s.locked(label)
        check(s.board.payload.isEmpty,"Unsafe input produced output")
    }
    for pins in ["X","Y","YX","XYZ","XYP","D","H","XYR"] {
        var info=BoardInfo();info.pins=pins
        deny(info,"Pn:\(pins)")
    }
    for (key,value) in [(5,0),(20,1),(21,1),(22,1)] {
        var info=BoardInfo();info.settings[key]=value
        deny(info,"$\(key)=\(value)")
    }
    var other=BoardInfo();other.identity=["[VER:1.1h.20190825:]","[OPT:V,15,128]"]
    deny(other,"Pn:XY on generic Grbl")
    for pins in ["","X","XYZ"] {
        // A changing input must not turn a mandatory warning into a clean
        // no-Pn handshake before the user has had time to click Confirm.
        let s=Session(),c=s.c
        s.ready()
        s.board.info.finalPins=pins
        s.advance(1);s.drain()
        check(c.phase == .failed && !c.isOpen,"Lost Pn:XY before authorization")
        c.setProfile(.demo);c.allowManual(true);c.allowXYOnly(noXYLimitSwitches:false)
        s.locked("Changed pins before authorization")
    }
    for full in [false,true] {
        let s=Session(),c=s.c
        if full {c.setProfile(.demo);c.allowManual(true,noXYLimitSwitches:true);c.capture()}
        else {c.allowXYOnly(noXYLimitSwitches:true)}
        check(c.armed==full && c.xyOnly != full,"Setup failed")
        s.board.info.finalPins=full ? "":"XYZ"
        s.advance(1)
        s.wait("input fault"){c.phase == .failed}
        s.locked("Changed pins")
        check(!c.isOpen && !c.isBtWriter && s.board.payload.isEmpty,"Fault failed to close")
    }
    let busy=Session(),c=busy.c,b=busy.board
    c.allowXYOnly(noXYLimitSwitches:true);c.jog("X",0.1)
    b.reply(BoardInfo.bt.replacingOccurrences(of:"Not connected",with:"Connected"))
    busy.wait("Bluetooth takeover"){c.phase == .stopping}
    check(!c.xyOnly && !c.armed && b.payload==["$J=G91 G21 X0.100 F400\n","!","\u{18}"],
          "Bluetooth takeover did not abort the active jog")
    busy.advance(5)
    check(c.phase == .failed && !c.isOpen && !c.isBtWriter,"Unconfirmed stop must not return ready")
    busy.locked("After forced stop")
    print("PASS input exception restricted to reviewed settings and board, live input changes, Bluetooth takeover")
}

private func testJogFaults() {
    let expected="$J=G91 G21 Y-0.100 F400\n"
    func begin(_ s:Session) {
        s.ready()
        s.c.allowXYOnly(noXYLimitSwitches:true)
        s.c.jog("Y",-0.1)
        check(s.c.phase == .send && s.board.payload==[expected],"Expected one XY step")
    }
    func stopping(_ s:Session) {
        let c=s.c,b=s.board
        check(c.phase == .stopping && c.runKind==nil && c.position==nil && c.lastOK==nil &&
              b.payload==[expected,"!","\u{18}"],"Missing abort or stale position after jog fault")
        s.locked("Jog abort")
        b.reply("ok");b.reply(b.status());b.reply(b.status());s.drain()
        check(c.phase == .stopping && !c.xyOnly && !c.armed,
              "Pre-reset status or a late ok unlocked movement")
    }
    // Lose either of the two Idle confirmations, including the case where
    // the first one has already matched. A retry needs two new replies.
    for lost in [1,2] {
        let s=Session(),c=s.c,b=s.board
        let missing=b.probes+lost
        b.dropReports=[missing]
        begin(s)
        s.wait("dropped status"){b.probes==missing}
        s.advance(0.4)
        check(c.phase == .finish && c.xyOnly && !c.armed && b.probes==missing && c.lastOK==nil,
              "A dropped report was mistaken for idle")
        c.jog("Y",-0.1)
        s.advance(0.06)
        s.wait("fresh confirmation pair"){c.idle}
        check(c.lastOK == .jog && c.xyOnly && !c.armed && b.payload==[expected] &&
              b.probes==missing+2 && c.position?.y == -0.1,
              "Retry replayed a motion or reused a stale confirmation")
    }
    do {
        let s=Session(),c=s.c,b=s.board
        let oldCallback=b.onLine
        b.dropReports=Set(3...30)
        begin(s)
        s.wait("lost status"){b.probes==3}
        s.advance(4.6);stopping(s)
        s.advance(4.1)
        check(c.phase == .failed && !c.isOpen && b.closed && !c.isBtWriter && c.lastOK==nil &&
              b.payload==[expected,"!","\u{18}"],"Missing status must not imply a confirmed stop")
        s.reconnect()
        DispatchQueue.main.async {oldCallback?("ALARM:1");oldCallback?("ok");oldCallback?(b.status())}
        s.drain();s.ready();s.locked("Late responses after reconnect")
    }
    for alarmLine in [true,false] {
        let s=Session(),c=s.c,b=s.board
        if alarmLine {b.dropReports=[3]} else {b.reportedState="Alarm"}
        begin(s)
        s.wait("first poll"){b.probes==3}
        if alarmLine {b.reply("ALARM:1")}
        s.wait("jog alarm"){c.phase == .stopping}
        stopping(s)
        b.reportedState="Alarm"
        b.reply("Grbl 1.3a ['$' for help]")
        s.wait("reset poll"){b.probes==4}
        s.drain()
        check(c.phase == .stopping,"One post-reset Alarm report was accepted as stable")
        s.advance(0.31)
        s.wait("second stable alarm"){c.phase == .failed}
        check(!c.isOpen && !c.isBtWriter && b.closed && c.lastOK==nil && b.probes==5 &&
              b.payload==[expected,"!","\u{18}"],"Automatic unlock or replay after alarm")
        s.locked("Confirmed stop in alarm")
    }
    print("PASS XY-only jog faults · lost first/second status, timeout, stale replies, Alarm and ALARM:1")
}

private func confirmedPreset(_ s:Session)->MachineProfile {
    s.ready()
    let c=s.c
    check(c.jinqianAvailable && !c.jinqianActive && c.jinqianProfile != nil,
          "Expected an available but unselected Jinqian preset")
    let p=c.jinqianProfile!
    check(p.jinqian==true && p.validation==nil && p.mode == .z && p.zDrop==5 &&
          p.zFeed==8000 && p.writeFeed==5000 && p.travelFeed==3000 && p.waitMS==0,
          "Incorrect Jinqian lift/feeds")
    check(!p.invertX && p.invertY && !p.swap && p.scaleX==1 && p.scaleY==1 &&
          p.map(Pt(2,2))==Pt(2,-2),"Incorrect paper axes")
    return p
}

private func testJinqianIdentity() {
    let reference=Session(.jinqian),preset=confirmedPreset(reference)
    let encoded=try! JSONEncoder().encode(preset)
    check((try? JSONDecoder().decode(MachineProfile.self,from:encoded))==preset,
          "Preset flag was not preserved in the profile")
    let changes:[(inout MachineProfile)->Void]=[
        {$0.zDrop = -5},{$0.zFeed=7999},{$0.writeFeed=4999},{$0.travelFeed=3001},
        {$0.waitMS=1},{$0.invertX=true},{$0.invertY=false},{$0.swap=true},{$0.jinqian=nil}
    ]
    for change in changes {
        var changed=preset
        change(&changed)
        check(changed.validation != nil,"Altered Jinqian settings passed validation")
        reference.c.setProfile(changed)
        reference.c.allowManual(true,noXYLimitSwitches:true)
        reference.locked("Altered preset")
    }
    var rejected=0
    func reject(_ info:BoardInfo,_ reason:String) {
        let s=Session(info),c=s.c
        check(!c.jinqianAvailable && c.jinqianProfile==nil && !c.jinqianActive,
              "Preset available for \(reason)")
        c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
        check(!c.jinqianActive,"Trial mode accepted \(reason)")
        c.jog("X",2);c.jog("Y",2,xyRate:5000)
        check(s.board.payload.isEmpty,"Jinqian motion on \(reason)")
        c.disarmXYOnly()
        // A previously valid profile must not authorize a different board.
        c.setProfile(preset);c.allowManual(true,noXYLimitSwitches:true)
        check(!c.jinqianActive,"Stale profile bypassed \(reason)")
        s.locked("Preset on \(reason)")
        rejected+=1
    }
    for key in BoardInfo.jinqian.settings.keys.sorted() {
        var info=BoardInfo.jinqian
        let value=info.settings.removeValue(forKey:key)!
        reject(info,"missing $\(key)")
        info.settings[key]=value==0 ? 1:value-1
        reject(info,"changed $\(key)")
    }
    for key in [100,112,122,131] {
        var info=BoardInfo.jinqian
        let value=info.settings.removeValue(forKey:key)!
        info.extraSettings=["$\(key)=\(value).01"]
        reject(info,"fractional mismatch $\(key)")
    }
    for pins in ["","X","YX","XYZ"] {
        var info=BoardInfo.jinqian;info.pins=pins
        reject(info,"Pn:\(pins)")
    }
    var other=BoardInfo.jinqian
    other.identity=["[VER:1.1h.20190825:]","[OPT:V,15,128]"]
    reject(other,"ordinary Grbl with matching settings")
    other.pins=""
    reject(other,"ordinary Grbl without pins")
    reject(BoardInfo(),"BtWriter with partial settings")
    print("PASS Jinqian preset · \(rejected) rejected mismatches, no reuse of a stale preset")
}

private func testJinqianTrial() {
    let s=Session(.jinqian),c=s.c,b=s.board
    _=confirmedPreset(s)
    s.locked("Preset discovery")
    c.allowXYOnly(noXYLimitSwitches:false,jinqian:true)
    s.locked("Jinqian without switch confirmation")
    c.allowXYOnly(noXYLimitSwitches:true)
    check(c.xyOnly && !c.armed && !c.jinqianActive,"Default trial silently selected Jinqian")
    c.jog("X",2);c.jog("Y",-2,xyRate:5000)
    check(b.payload.isEmpty && c.xyJogRates(for:2)==[400],"Ordinary XY trial offered Jinqian rates")
    s.jog("X",0.1);s.jog("X",-0.1)
    c.disarmXYOnly()
    // A previous custom machine profile must not leak a swapped or mirrored
    // coordinate system into Jinqian's explicitly selected trial.
    var old=MachineProfile.demo
    old.invertX=true;old.invertY=false;old.swap=true
    c.setProfile(old)
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
    check(c.xyOnly && !c.armed && c.jinqianActive,"Confirmed Jinqian XY trial unavailable")
    s.noJob("Jinqian trial")
    check(c.xyJogRates(for:2)==[400,5000] && c.xyJogRates(for:-2)==[400,5000],
          "Wrong Jinqian 2 mm trial rates")
    let before=b.payload
    for d in [0.1,0.5,1,-1,1.9999,2.0001,-3,5,10] {
        check(!c.xyJogRates(for:d).contains(5000),"Fast rate offered for \(d) mm")
        c.jog("X",d,xyRate:5000);c.jog("Y",-d,xyRate:5000)
        c.nudgePaper(Pt(0,d),xyRate:5000)
    }
    for d in [0.05,0.2,-0.9,1.9,-2.0001,3,5,-10] {c.jog("X",d)}
    for rate in [399,401,800,1200,3000,4999,5001,8000] {c.jog("X",2,xyRate:rate)}
    for d in [0.1,1,2] {c.jog("Z",d);c.jog("Z",-d,xyRate:5000)}
    check(before==b.payload,"Jinqian trial permitted an invalid axis, step or feed")
    for axis in ["X","Y"] {
        for d in [0.1,-0.1,0.5,-0.5,1,-1] {s.jog(axis,d)}
        for rate in [400,5000] {
            s.jog(axis,2,rate)
            s.jog(axis,-2,rate)
        }
    }
    for d in [2.0,-2] {
        s.jog("Y",-d,5000){c.nudgePaper(Pt(0,d),xyRate:5000)}
        s.jog("X",d,400){c.nudgePaper(Pt(d,0))}
    }
    check(c.position == .zero && c.xyOnly && !c.armed && c.jinqianActive,
          "Jinqian XY trial ended at the wrong position or gained pen access")
    s.noJob("Jinqian trial after movement")
    c.disarmXYOnly();s.locked("Trial ended")
    check(!c.jinqianActive,"Ending trial retained Jinqian permission")
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
    s.reconnect(.jinqian)
    _=confirmedPreset(s)
    s.locked("Reconnected Jinqian trial")
    c.allowXYOnly(noXYLimitSwitches:true)
    c.jog("Y",-2,xyRate:5000);c.jog("X",2)
    check(!c.jinqianActive && s.board.payload.isEmpty,"Reconnection retained Jinqian trial rates")
    print("PASS Jinqian XY trial · opt in, ±2 mm F400/F5000, X/Y mapping, small steps only F400, no pen access")
}

private func testJinqianWrite() {
    let s=Session(.jinqian),c=s.c,b=s.board
    let preset=confirmedPreset(s)
    c.setProfile(preset)
    s.locked("Setting Jinqian preset is not authorization")
    c.allowManual(true);s.locked("Jinqian full profile without explicit confirmation")
    c.allowManual(true,noXYLimitSwitches:true)
    check(c.armed && !c.xyOnly && c.jinqianActive && c.profileIssue==nil,
          "Confirmed Jinqian profile was not armed: \(c.message)")
    s.jog("X",2)
    s.jog("Y",-2){c.nudgePaper(Pt(0,2))}
    s.jog("Z",0.5)
    c.capture()
    let a=XYZ(x:2,y:-2,z:0.5)
    check(c.origin==a && !c.checkedLift && c.reason(.frame,plan:s.page) != nil,
          "Captured WCO instead of MPos, or skipped lift test")
    func trace(_ kind:RunKind)->[String] {
        let first=b.payload.count
        s.run(kind)
        check(c.position==a && b.point==a && c.jinqianActive,"\(kind) did not return to captured A")
        return b.payload.dropFirst(first).map{$0.trimmingCharacters(in:.newlines)}
    }
    // At A, the lifted Z readback is 0.500. A +5 mm pen drop is therefore
    // G53 Z5.500, independent of the fixture's unrelated WCO Z5.000.
    let test=trace(.test)
    check(test==["G21 G90 G94","G53 G1 Z0.500 F600","G53 G1 Z5.500 F600",
                 "G4 P0.3","G53 G1 Z0.500 F600","G4 P0.02"],
          "Unexpected Jinqian lift test \(test)")
    check(c.checkedLift && c.reason(.write,plan:s.page) != nil,"Skipped frame")
    let frame=trace(.frame)
    check(c.framed==s.page.bounds && !frame.contains(where:{$0.contains(" Z")}),
          "Jinqian frame moved the pen vertically")
    let write=trace(.write)
    check(write==["G21 G90 G94","G53 G1 Z0.500 F8000","G53 G1 X24 Y-37 F3000",
                  "G53 G1 Z5.500 F8000","G53 G1 X28 Y-40 F5000","G53 G1 Z0.500 F8000",
                  "G53 G1 X2 Y-2 F3000","G4 P0.02"],"Unexpected Jinqian writing sequence \(write)")
    check(!b.sent.contains(where:{
        $0.contains("G92") || $0.contains("M3") || ($0.hasPrefix("$") && $0.contains("=") && !$0.hasPrefix("$J="))
    }),"Jinqian emitted a coordinate reset, spindle command or firmware write")
    c.allowManual(false)
    check(!c.jinqianActive,"Disarming left Jinqian active")
    s.locked("Jinqian full authorization revoked")
    c.allowManual(true,noXYLimitSwitches:true)
    s.reconnect(.jinqian)
    _=confirmedPreset(s)
    s.locked("Reconnected Jinqian full profile")
    print("PASS Jinqian full profile · G53 Z+5 from captured A, F600 test, F8000 lift, F5000 writing, no M3/G92/settings/extra dwell")
}

private func testJinqianLiftFaults(){
    do {
        // The controller acknowledges every command, but its reported MPos
        // is frozen at the original zero. Lose the first down reply and
        // return a moving status on the retry before delivering the bad Idle.
        let s=Session(.jinqian),c=s.c,b=s.board
        c.setProfile(confirmedPreset(s));c.allowManual(true,noXYLimitSwitches:true)
        c.capture()
        let zero=b.status(),running=b.status("Run"),before=b.probes
        let commands=["G21 G90 G94\n","G53 G1 Z0 F600\n","G53 G1 Z5 F600\n"]
        b.dropReports.formUnion((before+2)...(before+4))
        c.run(.test,plan:s.page)
        s.wait("missing Z-down report"){b.probes>=before+2 || c.phase != .send}
        s.drain()
        check(c.phase == .send && !c.checkedLift && b.payload==commands,
              "An unverified down command reached the dwell")
        s.advance(0.46)
        check(b.probes==before+3 && b.payload==commands,"Lost report replayed movement or missed heartbeat")
        b.reply(running);s.drain()
        check(c.phase == .send && !c.checkedLift && b.payload==commands,"Run was mistaken for a verified stop")
        s.advance(0.25)
        check(b.probes==before+4 && b.payload==commands,"Did not query the moving pen again")
        b.reply(zero);s.drain()
        check(c.phase == .stopping && !c.checkedLift && !c.armed && !c.jinqianActive &&
              c.origin==nil && b.payload==commands+["!","\u{18}"],"Ignored Z motion passed lift test")
        b.reply("ok");b.reply(zero);b.reply(zero);s.drain()
        s.advance(4.1)
        check(c.phase == .failed && !c.checkedLift && c.lastOK==nil && !c.isOpen,
              "Stale acknowledgements restored an unverified lift")
        print("PASS Jinqian lift confirmations · up/down/up, dropped reply, Run, ignored Z never passes")
    }
    for point in ["0.010,0,2","0,-0.010,2","0,0,-0.010","0,0,5.010"] {
        let s=Session(.jinqian),c=s.c,b=s.board
        c.setProfile(confirmedPreset(s));c.allowManual(true,noXYLimitSwitches:true)
        c.capture()
        check(c.atOrigin,"Lift fault setup")
        let down="G53 G1 Z5 F600\n"
        b.feedbackBeforeAck[down]="<Run|MPos:\(point)|FS:600,0|Pn:XY>"
        c.run(.test,plan:s.page)
        s.wait("unsafe Jinqian lift"){c.phase != .send}
        s.drain()
        check(c.phase == .stopping && !c.jinqianActive && !c.armed && !c.checkedLift &&
              c.origin==nil && b.payload==["G21 G90 G94\n","G53 G1 Z0 F600\n",down,"!","\u{18}"],
              "Unsafe pen feedback \(point) allowed the next command")
        s.advance(4.1)
        check(c.phase == .failed && !c.isOpen && !c.isBtWriter && !c.jinqianAvailable,
              "Fault retained a usable Jinqian session")
    }
    print("PASS Jinqian lift faults · X/Y drift and both Z boundaries stop the stream before the next command")
}

// Independent fixed transcript, anchored at nonzero machine coordinates.
// The board reports a WCO as well, so confusing MPos with work coordinates
// changes every line. No page, font, input file or transport is involved.
private enum TwoBars {
    static let a=XYZ(x:12.375,y:-8.625,z:0.75)
    static let raw=[
        "G21 G90 G94", "G53 G1 Z0.750 F600",
        "G53 G1 X10.375 Y-7.125 F600","G53 G1 Z5.750 F600",
        "G53 G1 X14.375 Y-7.125 F600","G53 G1 Z0.750 F600",
        "G53 G1 X9.375 Y-10.125 F600","G53 G1 Z5.750 F600",
        "G53 G1 X15.375 Y-10.125 F600","G53 G1 Z0.750 F600",
        "G53 G1 X12.375 Y-8.625 F600","G4 P0.02"]
    static let wire=raw.map{$0+"\n"}
    static let stops:[XYZ]=[
        a, .init(x:10.375,y:-7.125,z:0.75), .init(x:10.375,y:-7.125,z:5.75),
        .init(x:14.375,y:-7.125,z:5.75), .init(x:14.375,y:-7.125,z:0.75),
        .init(x:9.375,y:-10.125,z:0.75), .init(x:9.375,y:-10.125,z:5.75),
        .init(x:15.375,y:-10.125,z:5.75), .init(x:15.375,y:-10.125,z:0.75), a]
    static func setup()->Session {
        let s=Session(.jinqian),c=s.c
        let p=confirmedPreset(s)
        s.board.setInitialPoint(a);s.drain()
        c.setProfile(p);c.allowManual(true,noXYLimitSwitches:true)
        c.capture()
        check(c.jinqianActive && c.origin==a && c.atOrigin,"Proof origin or profile unavailable")
        return s
    }
    static func reject(_ s:Session,_ label:String,plan:PagePlan=PagePlan()) {
        let c=s.c,b=s.board,sent=b.sent
        for kind in [RunKind.proof,.handProof] {
            check(c.reason(kind,plan:plan) != nil,"\(kind) offered for \(label)")
            c.run(kind,plan:plan);s.drain()
            check(b.sent==sent && c.runKind==nil && !c.phase.busy,"\(kind) authorized for \(label)")
        }
    }
    static func stopped(_ s:Session,line:Int,_ label:String,transcript:[String]=TwoBars.wire) {
        let c=s.c,b=s.board
        s.wait(label){c.phase == .stopping || c.phase == .failed};s.drain()
        let payload=Array(transcript.prefix(line))+["!","\u{18}"]
        check(c.phase == .stopping && !c.armed && !c.checkedLift && c.framed==nil &&
              c.origin==nil && c.runKind==nil && b.payload==payload,"\(label) continued at \(line): \(b.payload)")
        b.reply("ok");b.reply(b.status());b.reply(b.status());s.drain()
        s.advance(4.1)
        check(c.phase == .failed && b.closed && !c.isOpen && c.lastOK==nil && b.payload==payload,
              "\(label) resumed after stale feedback")
        reject(s,"post-fault")
    }
}

private func testTwoBarsPermissions() {
    let s=Session(.jinqian),c=s.c
    let p=confirmedPreset(s)
    TwoBars.reject(s,"unarmed")
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
    TwoBars.reject(s,"XY-only");c.disarmXYOnly()
    c.setProfile(.demo);c.allowManual(true,noXYLimitSwitches:true);c.capture()
    check(c.armed && c.atOrigin,"Normal profile control")
    TwoBars.reject(s,"ordinary Z profile")
    c.setProfile(p);c.allowManual(true,noXYLimitSwitches:false)
    TwoBars.reject(s,"switch declaration missing")
    c.allowManual(true,noXYLimitSwitches:true)
    TwoBars.reject(s,"no A")
    c.capture()
    TwoBars.reject(s,"arbitrary path",plan:s.page)
    var own=PagePlan()
    own.append([Pt(103,147),Pt(107,147)]);own.append([Pt(102,150),Pt(108,150)])
    TwoBars.reject(s,"caller-supplied two bars",plan:own)
    var bad=PagePlan();bad.warnings=["test"]
    TwoBars.reject(s,"warning",plan:bad)
    let slot=GlyphSlot(char:"甲",at:.zero,width:5,size:5,index:0,box:.init(x:0,y:0,w:5,h:5))
    bad=PagePlan();bad.missing=[slot]
    TwoBars.reject(s,"missing glyph",plan:bad)
    bad=PagePlan();bad.slots=[slot];TwoBars.reject(s,"slot",plan:bad)
    bad=PagePlan();bad.ranges[UUID()]=0..<0;TwoBars.reject(s,"field",plan:bad)
    bad=PagePlan();bad.fitSizes[UUID()]=4;TwoBars.reject(s,"letter size",plan:bad)
    bad=PagePlan();bad.ink=0.1;TwoBars.reject(s,"ink metadata",plan:bad)
    bad=PagePlan();bad.travel=0.1;TwoBars.reject(s,"travel metadata",plan:bad)
    for kind in [RunKind.proof,.handProof] {
        for registration in [PaperRegistration(refs:.corner(210),size:Pt(210,297),angle:0.03),
                             PaperRegistration(refs:.corner(210),size:Pt(210,297),scale:1.02)] {
            let job=try? Motion.build(kind,plan:PagePlan(),p:p,origin:TwoBars.a,reg:registration)
            check(job==nil,"Rotated or scaled registration allowed in \(kind)")
        }
        for input in [s.page,own,bad] {
            let job=try? Motion.build(kind,plan:input,p:p,origin:TwoBars.a)
            check(job==nil,"Planner accepted a page for \(kind)")
        }
    }
    for axis in [0,1] {
        var alt=p
        if axis==0 {alt.scaleX=0.99} else {alt.scaleY=1.02}
        c.setProfile(alt);c.allowManual(true,noXYLimitSwitches:true);c.capture()
        TwoBars.reject(s,"axis scale \(axis)")
    }
    c.setProfile(p);c.allowManual(true,noXYLimitSwitches:true);c.capture()
    c.allowManual(false);TwoBars.reject(s,"authorization revoked")
    s.reconnect(.jinqian);TwoBars.reject(s,"new session")
    let limited=MachineEnvelope(settings:[20:1,22:1,130:300,131:300,132:10])
    // All coordinates except a horizontal endpoint are valid negative machine coordinates.
    let outside=try? Motion.build(.proof,plan:PagePlan(),p:p,origin:XYZ(x:-1,y:-30,z:-5),envelope:limited)
    check(outside==nil,"Proof bypassed the machine envelope")
    print("PASS Two-bar proof · permissions, source paths, profile scaling, limits, no stale authorization")
}

private func testTwoBarsTranscript(){
    let s=TwoBars.setup(),c=s.c,b=s.board
    let plan=PagePlan()
    let program=try? Motion.build(.proof,plan:plan,p:c.profile,origin:TwoBars.a,reg:c.registration)
    check(program?.lines==TwoBars.raw && program?.expect==TwoBars.a &&
          program?.finalStrokeAt==[6,10] && program?.penStops.count==10,"Proof planner changed")
    let initial=b.probes
    b.dropReports.formUnion((initial+1)...(initial+12))
    c.run(.proof,plan:plan)
    check(c.count==12 && c.runKind == .proof && !c.checkedLift && c.framed==nil,"Proof not started")
    for (i,point) in TwoBars.stops.enumerated() {
        let line=i+2,probe=initial+i+1
        s.wait("proof gate \(line)"){b.probes>=probe || c.phase != .send}
        s.drain()
        check(c.phase == .send && c.acknowledged==line && b.point==point &&
              b.probes==probe && b.sent.last=="?" && b.payload==Array(TwoBars.wire.prefix(line)) &&
              program?.penStops[line]==point,"Proof gate \(line) advanced or changed: \(b.sent)")
        check(!c.checkedLift && c.framed==nil && c.lastOK==nil,"Proof granted a permission")
        let sent=b.sent
        c.run(.proof,plan:plan);c.run(.write,plan:s.page);c.jog("X",1)
        check(sent==b.sent && c.runKind == .proof,"A second request entered active proof")
        b.reply(b.status())
    }
    s.wait("proof finish"){b.probes>=initial+11 || c.phase != .send};s.drain()
    check(c.phase == .finish && c.acknowledged==12 && c.lastOK==nil &&
          b.payload==TwoBars.wire && b.point==TwoBars.a,"Missing return or premature completion")
    b.reply(b.status());b.reply(b.status());s.drain()
    check(c.phase == .finish && c.lastOK==nil,"Duplicate final Idle completed proof")
    s.advance(0.25)
    check(b.probes==initial+12 && c.phase == .finish && c.lastOK==nil,"No fresh final proof probe")
    b.reply(b.status());s.wait("proof idle"){!c.phase.busy}
    check(c.idle && c.lastOK == .proof && c.position==TwoBars.a && b.probes==initial+12 &&
          c.framed==nil && !c.checkedLift,"Proof incorrectly changed lift or frame permissions")
    let end=b.sent
    c.run(.frame,plan:s.page);c.run(.write,plan:s.page)
    check(c.reason(.write,plan:s.page) != nil && b.sent==end,"Proof unlocked full-page writing")
    // A fresh proof must also clear any earlier, valid lift and frame checks.
    let prior=TwoBars.setup()
    prior.run(.test);prior.run(.frame)
    check(prior.c.checkedLift && prior.c.framed != nil,"Missing pre-existing permissions")
    prior.c.run(.proof,plan:plan)
    check(prior.c.runKind == .proof && !prior.c.checkedLift && prior.c.framed==nil,"Inherited lift or frame")
    prior.wait("second proof finish"){prior.c.phase != .send};prior.drain()
    prior.advance(0.25);prior.wait("second proof idle"){!prior.c.phase.busy}
    check(prior.c.lastOK == .proof && !prior.c.checkedLift && prior.c.framed==nil &&
          prior.c.reason(.write,plan:prior.page) != nil,"Retained earlier job permissions")
    print("PASS Two-bar proof · nonzero A, exact 12-line transcript, 10 separate position gates, no write privileges")
}

private func testTwoBarsFaults() {
    let begin=TwoBars.a
    for (i,goal) in TwoBars.stops.enumerated() {
        let s=TwoBars.setup(),b=s.board,c=s.c
        let gate=b.probes+i+1,line=i+2
        b.dropReports=[gate]
        c.run(.proof,plan:PagePlan())
        s.wait("fault gate \(line)"){b.probes>=gate || c.phase != .send}
        s.drain()
        check(b.probes==gate && c.phase == .send && c.acknowledged==line &&
              b.payload==Array(TwoBars.wire.prefix(line)),"Unconfirmed proof motion \(line)")
        // The previous coordinate is inside the legal motion interval, but
        // it cannot stand in for reaching the end of the new move at Idle.
        let old=i==0 ? XYZ(x:begin.x+0.01,y:begin.y,z:begin.z):TwoBars.stops[i-1]
        check(old != goal,"Fault must use a different coordinate")
        b.reply("<Idle|MPos:\(old.x),\(old.y),\(old.z)|FS:0,0|Pn:XY>")
        TwoBars.stopped(s,line:line,"wrong Idle at \(line)")
    }
    // Early asynchronous reports must be checked even before line acceptance.
    let failures:[(Int,String)]=[
        (3,"10.375,-8.625,0.750"),                 // inside box, off diagonal
        (3,"11.375,-7.875,0.760"),                 // Z changed during travel
        (4,"10.385,-7.125,2"),(4,"10.375,-7.135,2"), // X or Y changed while lowering
        (4,"10.375,-7.125,0.740"),(4,"10.375,-7.125,5.760"),
        (5,"12,-7.115,5.750"),(5,"12,-7.125,5.740"), // Y or Z drift while inking
        (5,"10.365,-7.125,5.750"),(5,"14.385,-7.125,5.750"),
        (6,"14.375,-7.125,5.760"),(7,"11.875,-8.625,1"),
        (8,"9.375,-10.145,3"),(9,"14,-10.125,5.770"),
        (10,"15.395,-10.125,3"),(11,"13.875,-9.375,0.760"),
        (12,"12.375,-8.615,0.750")]
    for (line,p) in failures {
        let s=TwoBars.setup()
        s.board.earlyFeedback[line]="<Run|MPos:\(p)|FS:600,0|Pn:XY>"
        s.c.run(.proof,plan:PagePlan())
        TwoBars.stopped(s,line:line,"cross-axis or reversed motion \(p)")
    }
    for problem in ["ALARM:1","error:20",
                    "<Idle|WPos:-10.225,-78.950,0.750|FS:0,0|Pn:XY>",
                    "<Idle|MPos:10.375,-7.125,5.750|MPos:10.375,-7.125,5.750|Pn:XY>",
                    "<Idle|MPos:10.375,-7.125,5.750,1|Pn:XY>",
                    "<Idle|MPos:10.375,-7.125,5.750|WPos:-10.225,-78.950,0.750|Pn:XY>",
                    "<Idle|FS:0,0|Pn:XY>","<Idle|MPos:10.375,-7.125,5.750|Pn:XYZ>"] {
        let s=TwoBars.setup()
        s.board.earlyFeedback[4]=problem
        s.c.run(.proof,plan:PagePlan())
        TwoBars.stopped(s,line:4,"bad feedback \(problem)")
    }
    print("PASS Two-bar proof · all 10 wrong Idle positions, \(failures.count) cross-axis/range faults, alarm and invalid status")
}

private func testProofLostReplies(_ kind:RunKind,_ wire:[String]) {
    // Missing "ok" and missing MPos are deliberately separate fault classes.
    // Polls are allowed, re-transmission of any motion command is not.
    for line in 1...wire.count {
        let s=TwoBars.setup(),b=s.board,c=s.c
        b.dropAck=[line];c.run(kind,plan:PagePlan())
        s.wait("lost ack \(line)"){b.payload.count>=line || c.phase != .send}
        s.drain()
        check(c.phase == .send && c.acknowledged==line-1,"Missing ack ignored at \(line)")
        s.advance(0.25);s.drain()
        check(c.phase == .send && c.acknowledged==line-1 && b.payload==Array(wire.prefix(line)),
              "Idle replaced an acknowledgement at \(line)")
        s.advance(4.6)
        TwoBars.stopped(s,line:line,"lost ack at \(line)",transcript:wire)
    }
    do {
        let s=TwoBars.setup(),b=s.board,c=s.c
        let gate=b.probes+3
        b.dropReports.formUnion(gate...(gate+20))
        c.run(kind,plan:PagePlan())
        s.wait("lost down status"){b.probes>=gate || c.phase != .send}
        s.drain()
        check(c.acknowledged==4 && b.probes==gate,"Down stroke wasn't gated")
        s.advance(0.3)
        check(b.probes==gate && b.payload.count==4,"Overlapping probes or replay")
        s.advance(0.17)
        check(b.probes==gate+1 && b.payload.count==4,"Status loss repeated the pen-down command")
        b.reply(b.status("Run"));s.drain()
        check(c.phase == .send && b.payload.count==4,"Run at target passed as Idle")
        s.advance(0.25);s.drain()
        check(b.probes==gate+2 && b.payload.count==4,"Moving report advanced proof")
        s.advance(4.6)
        TwoBars.stopped(s,line:4,"lost down status",transcript:wire)
    }
    do {
        // A heartbeat started before "ok" is still outstanding. Even a
        // perfectly matching Idle response to that query is too old.
        let s=TwoBars.setup(),b=s.board,c=s.c
        let old=b.probes+3
        b.dropAck=[4];b.dropReports.formUnion(old...(old+3))
        c.run(kind,plan:PagePlan())
        s.wait("awaiting fourth ack"){b.payload.count>=4 || c.phase != .send}
        s.drain();s.advance(0.25);s.drain()
        check(c.acknowledged==3 && b.probes==old && b.payload.count==4,"Missing earlier heartbeat")
        b.reply("ok");s.drain()
        check(c.acknowledged==4 && b.probes==old && b.payload.count==4,"Reused an outstanding probe")
        b.reply(b.status());s.drain()
        check(c.acknowledged==4 && b.probes==old+1 && b.payload.count==4,
              "Earlier heartbeat released first ink movement")
        b.reply(b.status());s.drain()
        let nextGate=kind == .handProof ? 9:5
        s.wait("fresh acknowledgement"){c.acknowledged==nextGate || c.phase != .send}
        check(c.acknowledged==nextGate && b.probes==old+2 && b.payload==Array(wire.prefix(nextGate)),
              "A fresh confirmation did not release exactly one leg")
        c.stop();TwoBars.stopped(s,line:nextGate,"manual stop while waiting for feedback",transcript:wire)
    }
    print("PASS \(kind) · lost acks/status, stale pre-ack probe, Run, timeout and stop, no movement replay")
}

// Expected pen timing for the handwritten trial, derived independently from
// the two fixed fixture strokes. X and Y are already in machine coordinates.
private enum HandTrial {
    static let gates=[2,3,4,9,10,11,12,19,20,21]
    static let path:Glyph=[
        [Pt(-1.7,1.125),Pt(-1.45,1.1),Pt(-0.575,1.225),Pt(0.55,1.4),Pt(1.25,1.5),Pt(1.625,1.45)],
        [Pt(-3,-1.475),Pt(-2.725,-1.5),Pt(-1.8,-1.35),Pt(-0.6,-1.2),
         Pt(0.7,-1.1),Pt(1.825,-1.075),Pt(2.675,-1.125),Pt(3,-1.225)]]
    static let targets:[XYZ]={
        let a=TwoBars.a
        func at(_ p:Pt,_ down:Bool)->XYZ {
            XYZ(x:a.x+p.x,y:a.y+p.y,z:a.z+(down ? 5:0))
        }
        var result=[a]
        for s in path {
            result += [at(s[0],false),at(s[0],true),at(s.last!,true),at(s.last!,false)]
        }
        return result+[a]
    }()
    static func transcript(orientation:PaperOrientation = .normal,drop:Double=5,park:Bool=false)->[String] {
        let a=TwoBars.a,up="G53 G1 Z0.750 F2400",down="G53 G1 Z\(fixed(0.75+drop)) F2400"
        let sign=orientationSigns(orientation)
        func xy(_ p:Pt,_ rate:Int)->String {
            "G53 G1 X\(fixed(a.x+p.x*sign.x)) Y\(fixed(a.y+p.y*sign.y)) F\(rate)"
        }
        var lines=["G21 G90 G94",up]
        for s in path {
            lines += [xy(s[0],2400),down]
            lines += s.dropFirst().map{xy($0,1800)}
            lines.append(up)
        }
        if !park {lines.append("G53 G1 X12.375 Y-8.625 F2400")}
        return lines+["G4 P0.02"]
    }
    static let raw=transcript()
    static let wire=raw.map{$0+"\n"}
}
private func testHandTranscript(){
    let s=TwoBars.setup(),c=s.c,b=s.board
    let plan=PagePlan()
    check(Motion.handSample==HandTrial.path && HandTrial.path.map(\.count)==[6,8],"Expected 6 and 8 vertices")
    let program=try? Motion.build(.handProof,plan:plan,p:c.profile,origin:TwoBars.a,reg:c.registration)
    check(program?.kind == .handProof && program?.lines==HandTrial.raw && program?.expect==TwoBars.a &&
          program?.finalStrokeAt==[10,20] && program?.penStops.keys.sorted()==HandTrial.gates,
          "Hand trial changed sequence or timing: \(program?.lines ?? [])")
    let initial=b.probes
    b.dropReports.formUnion((initial+1)...(initial+12))
    // Positive controls. During continuous writing the real pen may still
    // occupy an earlier segment when a later vertex has been accepted.
    b.earlyFeedback[3]="<Run|MPos:11.525,-8.0625,0.750|FS:2400,0|Pn:XY>"
    b.earlyFeedback[9]="<Run|MPos:10.925,-7.525,5.750|FS:1800,0|Pn:XY>"
    b.earlyFeedback[19]="<Run|MPos:10.575,-9.975,5.750|FS:1800,0|Pn:XY>"
    c.run(.handProof,plan:plan)
    check(c.count==22 && c.runKind == .handProof && !c.checkedLift && c.framed==nil,"Hand trial not started")
    for (i,line) in HandTrial.gates.enumerated() {
        let probe=initial+i+1,point=HandTrial.targets[i]
        s.wait("hand gate \(line)"){b.probes>=probe || c.phase != .send};s.drain()
        check(c.phase == .send && c.acknowledged==line && b.point.near(point,tol:0.00051) &&
              b.probes==probe && b.sent.last=="?" && b.payload==Array(HandTrial.wire.prefix(line)) &&
              program?.penStops[line]?.near(point,tol:0.00051)==true,"Hand gate \(line) changed: \(b.sent)")
        let before=b.sent
        c.run(.proof,plan:plan);c.run(.handProof,plan:plan);c.run(.write,plan:s.page)
        check(b.sent==before && !c.checkedLift && c.framed==nil && c.lastOK==nil,"Proof permission leak")
        b.reply(b.status())
    }
    s.wait("hand finish"){c.phase != .send};s.drain()
    check(c.phase == .finish && b.probes==initial+11 && c.acknowledged==22 &&
          c.lastOK==nil && b.payload==HandTrial.wire && b.point==TwoBars.a,"Hand trial did not return pens-up")
    b.reply(b.status());b.reply(b.status());s.drain()
    check(c.phase == .finish && c.lastOK==nil,"Duplicate final Idle completed hand trial")
    s.wait("hand second probe"){b.probes>=initial+12 || c.phase != .finish}
    check(b.probes==initial+12 && c.phase == .finish && c.lastOK==nil,"No fresh final hand probe")
    b.reply(b.status());s.wait("hand idle"){!c.phase.busy}
    let end=b.sent
    c.run(.frame,plan:s.page);c.run(.write,plan:s.page)
    check(c.idle && c.lastOK == .handProof && !c.parkedProof && !c.waitingAtEnd &&
          c.position==TwoBars.a && b.probes==initial+12 &&
          c.framed==nil && !c.checkedLift && b.sent==end,"Hand trial retained full-page privileges")
    print("PASS Hand proof · 22 lines, 10 gates, F2400 lift and travel, F1800 writing, no write privileges")
}
private func testHandFaults(){
    // All of these could previously pass as a valid position. The first
    // point is on the bounding rectangle but far from its diagonal. The
    // WPos line corresponds to the exact target if stale WCO is reused.
    for (n,status) in [
        (3,"<Run|MPos:10.675,-8.625,0.750|FS:2400,0|Pn:XY>"),
        (4,"<Idle|WPos:-9.925,-79.325,0.750|Pn:XY>"),
        (4,"<Idle|MPos:10.675,-7.500,5.750|MPos:10.675,-7.500,5.750|Pn:XY>"),
        (4,"<Idle|MPos:10.675,-7.500,5.750|WPos:-9.925,-79.325,0.750|Pn:XY>"),
        (4,"<Run|MPos:10.685,-7.500,2.750|Pn:XY>"),
        (4,"<Run|MPos:10.675,-7.510,2.750|Pn:XY>"),
        (5,"<Run|MPos:11.800,-7.400,5.750|Pn:XY>")] { // vertex not sent yet
        let s=TwoBars.setup()
        s.board.earlyFeedback[n]=status
        s.c.run(.handProof,plan:PagePlan())
        TwoBars.stopped(s,line:n,"inconsistent hand status",transcript:HandTrial.wire)
    }
    for (i,line) in HandTrial.gates.enumerated() {
        let s=TwoBars.setup(),b=s.board,c=s.c
        let gate=b.probes+i+1
        b.dropReports=[gate]
        c.run(.handProof,plan:PagePlan())
        s.wait("wrong hand position \(line)"){b.probes>=gate || c.phase != .send};s.drain()
        check(c.acknowledged==line && b.probes==gate,"Unexpected hand gate")
        let old=i==0 ? XYZ(x:12.385,y:-8.625,z:0.75):HandTrial.targets[i-1]
        b.reply("<Idle|MPos:\(old.x),\(old.y),\(old.z)|FS:0,0|Pn:XY>")
        TwoBars.stopped(s,line:line,"wrong hand position \(line)",transcript:HandTrial.wire)
    }
    // The middle vertices have no query of their own. Inject a report
    // asynchronously while the controller is still waiting for each "ok".
    for line in [5,6,7,8,9,13,14,15,16,17,18,19] {
        let s=TwoBars.setup(),p=line<10 ? HandTrial.path[0][line-4]:HandTrial.path[1][line-12]
        let a=TwoBars.a
        s.board.earlyFeedback[line]="<Run|MPos:\(a.x+p.x),\(a.y+p.y),5.730|FS:1800,0|Pn:XY>"
        s.c.run(.handProof,plan:PagePlan())
        TwoBars.stopped(s,line:line,"Z drift while writing \(line)",transcript:HandTrial.wire)
    }
    print("PASS Hand proof · every wrong gate and off-axis feedback at all 12 writing vertices")
}

// Calibration is a temporary override in one confirmed Jinqian session.
// A successful height probe only makes the candidate available for review.
private enum HeightTrial {
    static let values=[5.0,5.5,6.0,6.2]
    static func wire(_ drop:Double)->[String] {
        let z:[Double:String]=[5:"5.750",5.5:"6.250",6:"6.750",6.2:"6.950"]
        return ["G21 G90 G94\n","G53 G1 Z0.750 F600\n","G53 G1 Z\(z[drop]!) F600\n",
                "G4 P2\n","G53 G1 Z0.750 F600\n","G4 P0.02\n"]
    }
    static func reject(_ s:Session,_ d:Double,_ label:String) {
        let c=s.c,b=s.board,before=b.sent
        c.probeHeight(d);c.acceptHeight();s.drain()
        check(b.sent==before && !c.phase.busy && c.probedDrop==nil && c.acceptedDrop==nil,
              "Height probe accepted \(label)")
    }
    static func probe(_ s:Session,_ drop:Double) {
        let c=s.c,b=s.board,initial=b.probes,first=b.payload.count
        let expected=wire(drop),a=TwoBars.a,prior=c.effectiveDrop
        check(c.armed && c.atOrigin && c.origin==a && c.jinqianActive,"Height trial setup")
        b.dropReports.formUnion((initial+1)...(initial+5))
        c.probeHeight(drop)
        check(c.phase == .send && c.runKind == .height && c.count==6 &&
              !c.checkedLift && c.framed==nil,"Calibration inherited a previous job")
        for (i,line) in [2,3,5].enumerated() {
            let gate=initial+i+1,target=XYZ(x:a.x,y:a.y,z:a.z+(line==3 ? drop:0))
            s.wait("height gate \(line)"){b.probes>=gate || c.phase != .send};s.drain()
            check(c.acknowledged==line && b.probes==gate && b.point==target &&
                  Array(b.payload.dropFirst(first))==Array(expected.prefix(line)),
                  "Height probe advanced without stop \(line): \(b.payload)")
            c.acceptHeight();c.probeHeight(drop);c.run(.write,plan:s.page)
            check(b.payload.count==first+line && c.runKind == .height && c.probedDrop==nil &&
                  c.effectiveDrop==prior && !c.checkedLift && c.framed==nil,
                  "Incomplete height probe granted calibration or accepted a job")
            b.reply(b.status())
        }
        s.wait("height finish"){c.phase != .send};s.drain()
        check(c.phase == .finish && c.acknowledged==6 && b.probes==initial+4 &&
              Array(b.payload.dropFirst(first))==expected && b.point==a,
              "Wrong height transcript, return or dwell")
        b.reply(b.status());b.reply(b.status());s.drain()
        c.acceptHeight()
        check(c.phase == .finish && c.probedDrop==nil && c.effectiveDrop==prior,
              "Duplicate Idle or premature approval accepted the candidate")
        if b.probes==initial+4 {s.advance(0.25)}
        check(c.phase == .finish && b.probes==initial+5 && c.probedDrop==nil,
              "Height trial skipped second independent final query")
        b.reply(b.status());s.wait("height idle"){!c.phase.busy}
        check(c.idle && c.probedDrop==drop && c.effectiveDrop==prior &&
              !c.checkedLift && c.framed==nil && c.reason(.write,plan:s.page) != nil,
              "Unconfirmed height applied or counted as a formal test")
    }
    static func accept(_ s:Session,_ drop:Double){
        let c=s.c,sent=s.board.sent
        c.acceptHeight()
        check(c.acceptedDrop==drop && c.effectiveDrop==drop && c.profile == .jinqianSettings &&
              c.jinqianProfile == .jinqianSettings && !c.checkedLift && c.framed==nil &&
              c.reason(.write,plan:s.page) != nil && s.board.sent==sent,
              "Height approval edited a preset, moved the pen or granted write permission")
    }
    static func proof(_ s:Session,_ kind:RunKind,_ drop:Double) {
        let c=s.c,b=s.board,first=b.payload.count
        let base=kind == .proof ? TwoBars.wire:HandTrial.wire
        let target=fixed(TwoBars.a.z+drop)
        let expected=base.map{$0.replacingOccurrences(of:" Z5.750 ",with:" Z\(target) ")}
        c.run(kind,plan:PagePlan())
        s.wait("calibrated \(kind) stop"){c.phase != .send};s.drain()
        if c.phase == .finish {s.advance(0.25)}
        s.wait("calibrated \(kind) idle"){!c.phase.busy}
        check(c.idle && c.lastOK==kind && !c.checkedLift && c.framed==nil &&
              Array(b.payload.dropFirst(first))==expected && c.position==TwoBars.a,
              "\(kind) ignored accepted height \(drop) or changed its XY path")
    }
}

private func testHeightPermissions() {
    let s=Session(.jinqian),c=s.c
    let p=confirmedPreset(s)
    HeightTrial.reject(s,5.5,"fresh connection")
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
    HeightTrial.reject(s,5.5,"XY-only")
    c.disarmXYOnly()
    c.setProfile(.demo);c.allowManual(true,noXYLimitSwitches:true);c.capture()
    HeightTrial.reject(s,5.5,"ordinary profile")
    c.setProfile(p);c.allowManual(true,noXYLimitSwitches:false)
    HeightTrial.reject(s,5.5,"unconfirmed switches")
    c.allowManual(true,noXYLimitSwitches:true)
    HeightTrial.reject(s,5.5,"A not captured")
    c.capture()
    check(Motion.heightChoices==HeightTrial.values,"Unexpected height choices")
    for d in [-6.0,0,4.99,5.001,5.49,5.501,5.9,6.01,6.1999,6.2001,6.21,8,Double.nan,.infinity,-.infinity] {
        HeightTrial.reject(s,d,"unlisted height \(d)")
        let direct=try? Motion.build(.height,plan:PagePlan(),p:p,origin:TwoBars.a,penDrop:d)
        check(direct==nil,"Height planner accepted \(d)")
    }
    let missing=try? Motion.build(.height,plan:PagePlan(),p:p,origin:TwoBars.a)
    let ordinary=try? Motion.build(.height,plan:PagePlan(),p:.demo,origin:TwoBars.a,penDrop:6)
    let withPage=try? Motion.build(.height,plan:s.page,p:p,origin:TwoBars.a,penDrop:6)
    check(missing==nil && ordinary==nil && withPage==nil,"Height planner bypassed the explicit choice or machine")
    let before=s.board.sent
    c.run(.height,plan:s.page);c.run(.height,plan:PagePlan());s.drain()
    check(s.board.sent==before && !c.phase.busy,"Generic job bypassed height selection")
    let pending=TwoBars.setup()
    HeightTrial.probe(pending,6)
    let waiting=pending.board.sent
    pending.c.jog("X",1);pending.c.jog("Z",0.1);pending.c.goToB()
    pending.c.capture(.engineHeader);pending.c.realign();pending.c.probeHeight(6.2)
    check(pending.board.sent==waiting && pending.c.origin==TwoBars.a &&
          pending.c.registration.refs == .corner(210) && pending.c.probedDrop==6,
          "Pending calibration was replaced or repositioned without review")
    pending.c.discardHeight();pending.c.acceptHeight()
    check(pending.c.probedDrop==nil && pending.c.acceptedDrop==nil && pending.c.effectiveDrop==5,
          "Discarded height could still be approved")
    // Neither trial nor the formal check may consume an unreviewed drop.
    for kind in [RunKind.proof,.handProof,.test] {
        let trial=TwoBars.setup(),controller=trial.c
        HeightTrial.probe(trial,6.2)
        let before=trial.board.payload,plan=kind.isProof ? PagePlan():trial.page
        check(controller.reason(kind,plan:plan) != nil,"Unreviewed height offered \(kind)")
        controller.run(kind,plan:plan)
        check(trial.board.payload==before,"Blocked \(kind) emitted motion")
        check(controller.acceptedDrop==nil && controller.effectiveDrop==5,"Unreviewed height reached \(kind)")
    }
    print("PASS Height calibration · authorization, allow-list, explicit review and discard")
}

private func testHeightConsumers(){
    for drop in HeightTrial.values {
        let s=TwoBars.setup(),c=s.c,b=s.board
        s.run(.test);s.run(.frame)
        check(c.checkedLift && c.framed==s.page.bounds,"Height regression precondition")
        HeightTrial.probe(s,drop)
        check(c.acceptedDrop==nil && c.effectiveDrop==5,"Probe applied before approval")
        HeightTrial.accept(s,drop)
        HeightTrial.proof(s,.proof,drop);HeightTrial.proof(s,.handProof,drop)
        let test=b.payload.count
        s.run(.test,expectedDrop:drop)
        var expected=HeightTrial.wire(drop);expected[3]="G4 P0.3\n"
        check(Array(b.payload.dropFirst(test))==expected && c.checkedLift && c.framed==nil,
              "Formal lift test used wrong amount or calibration dwell")
        let frame=b.payload.count
        s.run(.frame)
        check(!b.payload.dropFirst(frame).contains{$0.contains(" Z")} && c.framed==s.page.bounds,
              "Calibrated frame lowered the pen")
        let write=b.payload.count
        s.run(.write)
        let z=fixed(TwoBars.a.z+drop)
        let actual=Array(b.payload.dropFirst(write))
        check(actual==["G21 G90 G94\n","G53 G1 Z0.750 F8000\n",
                       "G53 G1 X34.375 Y-43.625 F3000\n","G53 G1 Z\(z) F8000\n",
                       "G53 G1 X38.375 Y-46.625 F5000\n","G53 G1 Z0.750 F8000\n",
                       "G53 G1 X12.375 Y-8.625 F3000\n","G4 P0.02\n"],
              "Writing at \(drop) changed feeds, path or pen height: \(actual)")
        check(c.acceptedDrop==drop && c.profile==MachineProfile.jinqianSettings &&
              !b.payload.contains{$0.hasPrefix("$") || $0.contains("G92") || $0.contains("M3")},
              "Height polluted the preset or emitted a configuration write")
    }
    print("PASS Height calibration · 5/5.5/6/6.2 mm at nonzero Z, two trials, lift test, pen-up frame and write")
}

private func testHeightLifetime() {
    for confirmed in [false,true] {
        for event in ["reconnect","profile","reset"] {
            let s=TwoBars.setup(),c=s.c,b=s.board
            HeightTrial.probe(s,5.5)
            if confirmed {HeightTrial.accept(s,5.5)}
            let before=b.payload
            switch event {
            case "reconnect":
                s.reconnect(.jinqian)
                c.setProfile(confirmedPreset(s));c.allowManual(true,noXYLimitSwitches:true);c.capture()
            case "profile":
                c.setProfile(.demo);c.setProfile(.jinqianSettings)
                c.allowManual(true,noXYLimitSwitches:true);c.capture()
            default:
                b.reply("Grbl 1.1h ['$' for help]");s.drain()
                check(c.phase == .failed && !c.isOpen && !c.armed,"Unexpected restart did not close")
            }
            c.acceptHeight()
            check(c.probedDrop==nil && c.acceptedDrop==nil && b.payload==before &&
                  !c.checkedLift && c.framed==nil,"Height survived \(event), confirmed=\(confirmed)")
            if event != "reset" {
                check(c.effectiveDrop==5 && c.profile == .jinqianSettings,"Height persisted to preset after \(event)")
            }
        }
    }
    let s=TwoBars.setup(),c=s.c
    HeightTrial.probe(s,5.5);HeightTrial.accept(s,5.5)
    s.run(.test,expectedDrop:5.5);s.run(.frame)
    HeightTrial.probe(s,6.2)
    check(c.acceptedDrop==5.5 && c.effectiveDrop==5.5 && c.probedDrop==6.2,
          "Second measurement replaced an accepted height before approval")
    HeightTrial.accept(s,6.2)
    s.run(.test,expectedDrop:6.2);s.run(.frame)
    let sent=s.board.sent
    c.discardHeight()
    check(c.acceptedDrop==nil && c.effectiveDrop==5 && !c.checkedLift &&
          c.framed==nil && c.reason(.write,plan:s.page) != nil && s.board.sent==sent,
          "Discard after a completed frame left stale write permissions")
    print("PASS Height calibration · pending/approved values cleared on reconnect, profile change and reset")
}

private func testHeightFaults() {
    let expected=HeightTrial.wire(6)
    for (line,position) in [
        (2,"12.375,-8.625,0.760"),(3,"12.375,-8.625,5.750"),(5,"12.375,-8.625,6.750")] {
        let s=TwoBars.setup(),c=s.c,b=s.board
        let query=b.probes+(line==5 ? 3:line-1)
        b.dropReports=[query]
        c.probeHeight(6)
        s.wait("wrong calibration position"){b.probes>=query || c.phase != .send}
        s.drain()
        check(c.acknowledged==line && b.payload==Array(expected.prefix(line)),"Unconfirmed height reached dwell")
        b.reply("<Idle|MPos:\(position)|FS:0,0|Pn:XY>")
        TwoBars.stopped(s,line:line,"wrong calibration position",transcript:expected)
        c.acceptHeight()
        check(c.acceptedDrop==nil && c.probedDrop==nil,"Fault granted an approval")
    }
    for feedback in ["<Run|MPos:12.385,-8.625,3|Pn:XY>","<Run|MPos:12.375,-8.635,3|Pn:XY>",
                     "<Run|MPos:12.375,-8.625,0.740|Pn:XY>","<Run|MPos:12.375,-8.625,6.760|Pn:XY>",
                     "<Idle|WPos:-8.225,-80.450,1.750|Pn:XY>","error:20"] {
        let s=TwoBars.setup()
        s.board.earlyFeedback[3]=feedback
        s.c.probeHeight(6)
        TwoBars.stopped(s,line:3,"invalid height feedback",transcript:expected)
        check(s.c.acceptedDrop==nil && s.c.probedDrop==nil,"Height fault not cleared")
    }
    for missingAck in [true,false] {
        let s=TwoBars.setup(),c=s.c,b=s.board
        if missingAck {b.dropAck=[3]} else {b.dropReports.formUnion((b.probes+2)...(b.probes+10))}
        c.probeHeight(6)
        s.wait("missing height reply"){b.payload.count>=3 || c.phase != .send}
        s.drain();s.advance(0.48);s.drain()
        check(c.phase == .send && c.acknowledged==(missingAck ? 2:3) && b.payload.count==3,
              "Calibration advanced or replayed a motion")
        s.advance(4.6)
        TwoBars.stopped(s,line:3,"missing calibration reply",transcript:expected)
        check(c.acceptedDrop==nil && c.probedDrop==nil,"Missing reply granted calibration")
    }
    print("PASS Height calibration · 3 wrong gates, X/Y drift, Z range, WPos, errors, missed ack and missed MPos")
}

private func testRotationAndNudges() {
    let s=Session(.jinqian),c=s.c
    let original=confirmedPreset(s)
    var turned=original;turned.rotated180=true
    let legacy=try! JSONEncoder().encode(original),saved=try! JSONEncoder().encode(turned)
    check(!String(decoding:legacy,as:UTF8.self).contains("rotated180") &&
          (try? JSONDecoder().decode(MachineProfile.self,from:legacy))==original &&
          (try? JSONDecoder().decode(MachineProfile.self,from:saved))==turned,
          "Orientation preference broke older profiles or was not saved")
    let v=Pt(3.25,-7.5)
    check(turned.validation==nil && original.map(v)==Pt(3.25,7.5) && turned.map(v)==Pt(-3.25,-7.5) &&
          turned.unmap(Pt(-3.25,-7.5))==v,"Half-turn mirrored a single axis")
    var scaled=turned;scaled.scaleX=1.025;scaled.scaleY=0.98
    check(scaled.unmap(scaled.map(v)).dist(v)<1e-10,"Scale was applied twice on inverse registration")
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true,rotated180:true)
    check(c.xyOnly && c.jinqianActive && c.paperRotated && !c.armed,"Rotated XY-only mode unavailable")
    func arrows() {
        let before=c.position!
        for d in [2.0,-2.0] {
            s.jog("X",-d,5000){c.nudgePaper(Pt(d,0),xyRate:5000)}
            s.jog("Y",d,5000){c.nudgePaper(Pt(0,d),xyRate:5000)}
        }
        check(c.position==before && c.paperRotated,"Rotated paper jog failed to return")
    }
    arrows();s.noJob("Rotated XY-only")
    c.disarmXYOnly()
    check(!c.paperRotated,"XY-only orientation leaked into the next trial")
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
    s.jog("X",2){c.nudgePaper(Pt(2,0))};s.jog("Y",-2){c.nudgePaper(Pt(0,2))}
    c.disarmXYOnly()
    c.setProfile(turned);c.allowManual(true,noXYLimitSwitches:true)
    check(c.armed && c.jinqianActive && c.paperRotated,"Stored orientation unavailable")
    arrows()
    s.jog("Z",0.5);s.jog("Z",-0.5)
    print("PASS 180 degrees · legacy and rotated profiles, both signed paper axes, XY-only trial, unchanged Z")
}

private func testRotatedWriting() {
    let s=TwoBars.setup(),b=s.board,c=s.c,a=TwoBars.a
    var rotated=c.profile;rotated.rotated180=true
    let refs=ReferencePair(name:"A",a:Pt(35,40),b:Pt(115,40))
    c.setProfile(rotated);c.allowManual(true,noXYLimitSwitches:true);c.capture(refs)
    check(c.origin==a && c.paperRotated && c.registration.refs==refs,"Missing rotated A")
    HeightTrial.probe(s,6.2);c.acceptHeight()
    check(c.effectiveDrop==6.2 && c.profile==rotated,"Rotation cleared the accepted height")

    // Explicit reflection of both machine coordinates around the captured A.
    // The unrotated fixtures are independent of Motion.build and profile.map.
    func turn(_ line:String)->String {
        let words=line.split(whereSeparator:{$0.isWhitespace})
        if words.count==5 && words[2].first=="X" && words[3].first=="Y" {
            let x=Double(words[2].dropFirst())!,y=Double(words[3].dropFirst())!
            return "G53 G1 X\(fixed(2*a.x-x)) Y\(fixed(2*a.y-y)) \(words[4])\n"
        }
        return line.replacingOccurrences(of:" Z5.750 ",with:" Z6.950 ")
    }
    func finish(_ kind:RunKind) {
        s.wait("rotated \(kind) first confirmation"){c.phase != .send};s.drain()
        if c.phase == .finish {s.advance(0.25)}
        s.wait("rotated \(kind) idle"){!c.phase.busy}
        check(c.idle && c.lastOK==kind && c.position?.z==a.z,"Bad \(kind) result: \(c.message)")
    }
    for kind in [RunKind.proof,.handProof] {
        let first=b.payload.count
        let expected=(kind == .proof ? TwoBars.wire:HandTrial.wire).map(turn)
        c.run(kind,plan:PagePlan());finish(kind)
        check(Array(b.payload.dropFirst(first))==expected && c.position==a && !c.checkedLift,
              "Half-turn altered the \(kind) pen height, order, or pivot")
    }
    let move=b.payload.count
    c.goToB();finish(.locate)
    check(c.checkingB && c.position==XYZ(x:-67.625,y:-8.625,z:0.75) &&
          Array(b.payload.dropFirst(move))==["G21 G90 G94\n","G53 G1 X-67.625 Y-8.625 F1200\n","G4 P0.02\n"],
          "B was not 80 mm to the rotated right of A")
    s.jog("X",-1){c.nudgePaper(Pt(1,0))}
    s.jog("Y",2){c.nudgePaper(Pt(0,2))}
    let adjusted=Pt(-81,2)
    check(c.profile.unmap(adjusted)==Pt(81,2),"B returned a mirrored page correction")
    let back=b.payload.count
    c.acceptB(scaleContent:true);finish(.returnA)
    let reg=c.registration
    check(c.position==a && !c.checkingB && c.atOrigin && reg.twoPoints &&
          abs(reg.angle-atan2(2.0,81.0))<1e-10 && abs(reg.scale-hypot(81.0,2.0)/80)<1e-10 &&
          rotated.map(reg.project(refs.b)).dist(adjusted)<1e-10 &&
          Array(b.payload.dropFirst(back))==["G21 G90 G94\n","G53 G1 X12.375 Y-8.625 F1200\n","G4 P0.02\n"],
          "A/B inverse correction or return changed the captured origin")

    // Two unequal, asymmetric marks distinguish mirroring, a second half-turn
    // and rotating about the page center instead of A. A black test image is
    // carried separately and must contribute no new toolpath geometry.
    var f=Format();f.choose(.a4)
    let z=Zone(name:"方向检查",text:"",area:Area(x:43,y:44,w:16,h:12),kind:.drawing,
               paths:[[Pt(0,0),Pt(0.75,0),Pt(0.75,1)],[Pt(0.25,2.0/3),Pt(1,1.0/3)]])
    var doc=Manuscript(style:f,zones:[z],reference:refs)
    let plain=Typesetter.make(doc).pages[0]
    doc.background=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
    s.page=Typesetter.make(doc).pages[0]
    check(PaperScan.from(doc.background) != nil && s.page.valid && s.page.strokes==plain.strokes &&
          s.page.strokes==[[Pt(43,44),Pt(55,44),Pt(55,56)],[Pt(47,52),Pt(59,48)]],
          "Backdrop contaminated source geometry")
    s.run(.test,expectedDrop:6.2)
    let frame=b.payload.count
    s.run(.frame)
    // For this specific pair, a page displacement (x,y) maps to
    // (-(81x-2y)/80,(2x+81y)/80) before adding the machine origin.
    // Convex hull visits all five ink vertices, not the old empty rectangle corners.
    let expectedFrame=["G21 G90 G94","G53 G1 X4.375 Y-4.375 F1200",
                       "G53 G1 X-7.775 Y-4.075 F1200","G53 G1 X-11.725 Y0.075 F1200",
                       "G53 G1 X-7.475 Y8.075 F1200","G53 G1 X0.525 Y3.825 F1200",
                       "G53 G1 X4.375 Y-4.375 F1200",
                       "G53 G1 X12.375 Y-8.625 F1200","G4 P0.02"]
    check(Array(b.payload.dropFirst(frame))==expectedFrame.map{$0+"\n"},"Frame orientation incorrect: \(b.payload.dropFirst(frame))")
    let write=b.payload.count
    s.run(.write)
    let up="G53 G1 Z0.750 F8000",down="G53 G1 Z6.950 F8000"
    let expectedInk=["G21 G90 G94",up,"G53 G1 X4.375 Y-4.375 F3000",down,
                     "G53 G1 X-7.775 Y-4.075 F5000","G53 G1 X-7.475 Y8.075 F5000",up,
                     "G53 G1 X0.525 Y3.825 F3000",down,"G53 G1 X-11.725 Y0.075 F5000",up,
                     "G53 G1 X12.375 Y-8.625 F3000","G4 P0.02"]
    check(Array(b.payload.dropFirst(write))==expectedInk.map{$0+"\n"} && c.position==a,
          "Writing differs from rotated frame or pen height: \(b.payload.dropFirst(write))")
    s.run(.frame)
    check(c.framed != nil && c.checkedLift && c.acceptedDrop==6.2,"Missing prior permissions")
    let end=b.sent
    c.setProfile(.jinqianSettings)
    check(!c.armed && !c.paperRotated && c.origin==nil && c.registration == .identity &&
          c.acceptedDrop==nil && !c.checkedLift && c.framed==nil && b.sent==end,
          "An orientation change retained old registration or lift privileges")
    print("PASS 180 degrees · nonzero A, both proofs, B correction, backdrop isolation, frame and final strokes, invalidation")
}

// Two unequal strokes, with a nonzero paper reference and machine origin.
// One terminal coordinate falls between the board's 1/80 mm XY steps.
private enum EndOfPage {
    static let refs=ReferencePair(name:"A",a:Pt(35,40),b:Pt(115,40))
    static let a=TwoBars.a
    static func endpoint(_ turned:Bool,rounded:Bool=false)->XYZ {
        if rounded {
            return XYZ(x:turned ? 6.375:18.375,y:turned ? -3.625:-13.625,z:0.75)
        }
        return XYZ(x:turned ? 6.369:18.381,y:turned ? -3.619:-13.631,z:0.75)
    }
    static func wire(_ park:Bool,turned:Bool=false)->[String] {
        let up="G53 G1 Z0.750 F8000",down="G53 G1 Z5.750 F8000"
        let xy=turned
            ? ["X10.375 Y-7.625","X9.375 Y-6.625","X8.375 Y-5.625","X7.375 Y-4.625","X6.369 Y-3.619"]
            : ["X14.375 Y-9.625","X15.375 Y-10.625","X16.375 Y-11.625","X17.375 Y-12.625","X18.381 Y-13.631"]
        var lines=["G21 G90 G94",up,"G53 G1 \(xy[0]) F3000",down,"G53 G1 \(xy[1]) F5000",up,
                   "G53 G1 \(xy[2]) F3000",down,"G53 G1 \(xy[3]) F5000","G53 G1 \(xy[4]) F5000",up]
        if !park {lines.append("G53 G1 X12.375 Y-8.625 F3000")}
        return (lines+["G4 P0.02"]).map{$0+"\n"}
    }
    static let returnA=["G21 G90 G94\n","G53 G1 X12.375 Y-8.625 F1200\n","G4 P0.02\n"]
    static func setup(turned:Bool=false)->Session {
        let s=TwoBars.setup(),c=s.c
        if turned {
            var profile=c.profile;profile.rotated180=true
            c.setProfile(profile);c.allowManual(true,noXYLimitSwitches:true)
        }
        c.capture(refs)
        s.page=PagePlan()
        s.page.append([Pt(37,41),Pt(38,42)])
        s.page.append([Pt(39,43),Pt(40,44),Pt(41.006,45.006)])
        s.run(.test);s.run(.frame)
        check(c.reason(.write,plan:s.page)==nil && !c.waitingAtEnd,"Missing page permissions")
        return s
    }
    static func write(_ s:Session,park:Bool,rounded:Bool=false) {
        let b=s.board,c=s.c,first=b.payload.count,base=b.probes
        let expected=wire(park,turned:c.paperRotated),end=endpoint(c.paperRotated,rounded:rounded)
        b.dropReports.formUnion((base+1)...(base+4))
        c.run(.write,plan:s.page,parkAtLastStroke:park)
        for (i,n) in [2,11].enumerated() {
            let query=base+i+1
            s.wait("writing height gate \(n)"){b.probes>=query || c.phase != .send};s.drain()
            check(c.phase == .send && c.runKind == .write && !c.waitingAtEnd &&
                  c.acknowledged==n && b.probes==query && b.sent.last=="?" &&
                  Array(b.payload.dropFirst(first))==Array(expected.prefix(n)),
                  "Unexpected path before writing gate \(n): \(b.payload.dropFirst(first))")
            let pending=b.sent
            c.run(.write,plan:s.page,parkAtLastStroke:!park)
            c.returnAfterWriting();c.run(.handProof,plan:PagePlan())
            check(b.sent==pending && c.runKind == .write,"Queued a job before first or final lift confirmation")
            b.reply(b.status(at:n==2 ? a:end))
        }
        s.wait("writing first terminal query"){c.phase != .send};s.drain()
        check(c.phase == .finish && !c.waitingAtEnd && c.lastOK==nil &&
              b.probes==base+3 && Array(b.payload.dropFirst(first))==expected,
              "Unexpected XY after lift or premature completion, park=\(park)")
        let final=park ? end:a
        b.reply(b.status(at:final));b.reply(b.status(at:final));s.drain()
        check(c.phase == .finish && !c.waitingAtEnd && c.lastOK==nil,"One final query counted twice")
        if b.probes==base+3 {s.advance(0.25)}
        check(b.probes==base+4 && c.phase == .finish && c.lastOK==nil,"Missing second terminal query")
        b.reply(b.status(at:final));s.wait("completed writing"){!c.phase.busy}
        check(c.idle && c.position==final && c.origin==a && c.waitingAtEnd==park && !c.parkedProof &&
              c.registration.refs==refs && c.lastOK == .write && c.framed==nil &&
              Array(b.payload.dropFirst(first))==expected,"Writing completion lost A or wrong final position")
    }
}

private func testEndOfPage() {
    for turned in [false,true] {
        let s=EndOfPage.setup(turned:turned),b=s.board,c=s.c
        EndOfPage.write(s,park:true,rounded:turned)
        let before=b.payload,point=c.position
        // Leave the board at its measured (possibly step-rounded) position.
        // An ordinary status heartbeat must not discard the pending return.
        b.reply(b.status(at:point));s.drain()
        c.run(.write,plan:s.page);c.run(.write,plan:s.page,parkAtLastStroke:true)
        c.run(.test,plan:s.page);c.run(.frame,plan:s.page)
        c.run(.proof,plan:PagePlan());c.run(.handProof,plan:PagePlan())
        c.jog("X",1);c.jog("Z",0.1);c.nudgePaper(Pt(0,1));c.probeHeight(6.2)
        c.realign();c.capture(.engineHeader);c.goToB();c.acceptB(scaleContent:false)
        s.drain()
        check(c.waitingAtEnd && c.origin==EndOfPage.a && c.registration.refs==EndOfPage.refs &&
              c.position==point && b.payload==before && !c.phase.busy,
              "Parked page allowed another job, jog, pen height or registration change")
        let queries=b.probes
        b.dropReports.formUnion((queries+1)...(queries+2))
        c.returnAfterWriting();c.returnAfterWriting()
        s.wait("return after writing"){c.phase != .send};s.drain()
        check(c.phase == .finish && b.probes==queries+1 && c.waitingAtEnd,"Return ended before first query")
        b.reply(b.status());b.reply(b.status());s.drain()
        check(c.phase == .finish && c.waitingAtEnd,"Repeated final Idle completed the return")
        s.advance(0.25)
        check(c.phase == .finish && b.probes==queries+2 && c.waitingAtEnd,"Missing second return probe")
        b.reply(b.status())
        s.wait("returned from end"){!c.phase.busy}
        check(c.idle && c.atOrigin && c.position==EndOfPage.a && !c.waitingAtEnd &&
              Array(b.payload.dropFirst(before.count))==EndOfPage.returnA,"Unexpected return or extra Z motion")
        let returned=b.payload
        c.returnAfterWriting()
        check(b.payload==returned,"Duplicate return to A")
    }
    let ordinary=EndOfPage.setup()
    EndOfPage.write(ordinary,park:false,rounded:true)
    let end=ordinary.board.payload
    ordinary.c.returnAfterWriting()
    check(ordinary.board.payload==end && ordinary.c.atOrigin,"Traditional return left a pending job")
    let disconnected=EndOfPage.setup()
    EndOfPage.write(disconnected,park:true)
    let old=disconnected.board,oldWire=old.payload
    disconnected.reconnect(.jinqian)
    disconnected.c.returnAfterWriting()
    check(!disconnected.c.waitingAtEnd && disconnected.c.origin==nil &&
          old.payload==oldWire && disconnected.board.payload.isEmpty,"Disconnect replayed or retained return")
    print("PASS End of page · both orientations, independent Z and Idle gates, parked controls locked, manual return and reconnect")
}

private func testEndFaults() {
    let old=Session(),other=old.c
    other.setProfile(.demo);other.allowManual(true,noXYLimitSwitches:true);other.capture()
    old.run(.test);old.run(.frame)
    let prior=old.board.sent
    other.run(.write,plan:old.page,parkAtLastStroke:true)
    let built=try? Motion.build(.write,plan:old.page,p:other.profile,origin:.zero,parkAtLastStroke:true)
    check(old.board.sent==prior && built==nil && !other.waitingAtEnd,"Ordinary profile allowed parking")
    old.run(.write)
    check(other.atOrigin && !other.waitingAtEnd,"Ordinary return behavior changed")
    let armed=EndOfPage.setup()
    let ready=armed.board.sent
    for kind in [RunKind.height,.test,.proof,.frame] {
        let input=kind == .frame ? armed.page:PagePlan()
        armed.c.run(kind,plan:input,parkAtLastStroke:true)
        let job=try? Motion.build(kind,plan:input,p:armed.c.profile,origin:TwoBars.a,parkAtLastStroke:true)
        check(armed.board.sent==ready && job==nil,"Non-writing job accepted parking: \(kind)")
    }
    for park in [false,true] {
        let a=TwoBars.a,end=EndOfPage.endpoint(false)
        let bad:[(Int,String)]=[
            (2,"<Idle|MPos:12.375,-8.625,0.754|Pn:XY>"),
            (2,"<Idle|MPos:12.395,-8.625,0.750|Pn:XY>"),
            (2,"<Idle|WPos:-8.225,-80.450,-4.250|Pn:XY>"),
            (11,"<Idle|MPos:18.381,-13.631,0.754|Pn:XY>"),
            (11,"<Idle|MPos:18.392,-13.631,0.750|Pn:XY>"),
            (11,"<Idle|MPos:18.381,-13.620,0.750|Pn:XY>"),
            (11,"<Idle|WPos:-2.219,-85.456,-4.250|Pn:XY>"),
            (11,"<Idle|MPos:18.381,-13.631,0.750|MPos:18.381,-13.631,0.750|Pn:XY>")]
        for (n,status) in bad {
            let s=EndOfPage.setup(),c=s.c,b=s.board,first=b.payload.count
            let transcript=b.payload+EndOfPage.wire(park)
            let query=b.probes+(n==2 ? 1:2)
            b.dropReports=[query]
            c.run(.write,plan:s.page,parkAtLastStroke:park)
            s.wait("missing writing gate"){b.probes>=query || c.phase != .send};s.drain()
            check(b.point.near(n==2 ? a:end,tol:0.0001) && c.acknowledged==n && b.probes==query,
                  "Moved past writing gate \(n)")
            b.reply(status)
            TwoBars.stopped(s,line:first+n,"incorrect writing position at \(n)",transcript:transcript)
            check(!c.waitingAtEnd,"Failed writing retained a pending return")
        }
        // Query before the acknowledgement, then deliver that old Idle after
        // it. Only a fresh post-ack report can allow travel or final dwell.
        for n in [2,11] {
            let s=EndOfPage.setup(),c=s.c,b=s.board,first=b.payload.count
            let transcript=b.payload+EndOfPage.wire(park),query=b.probes+(n==2 ? 1:2)
            b.dropAck=[first+n]
            b.dropReports.formUnion(query...(query+4))
            c.run(.write,plan:s.page,parkAtLastStroke:park)
            s.wait("pending writing acknowledgement"){b.payload.count>=first+n || c.phase != .send}
            s.drain();s.advance(0.25);s.drain()
            check(c.acknowledged==n-1 && b.probes==query,"Missing old probe at \(n)")
            b.reply("ok");s.drain();b.reply(b.status());s.drain()
            check(b.probes==query+1 && c.acknowledged==n && b.payload.count==first+n,
                  "Pre-ack Idle released a move")
            b.reply(b.status("Run"));s.drain();s.advance(0.25);s.drain()
            check(b.probes==query+2 && b.payload.count==first+n,"Run released travel or dwell")
            s.advance(4.6)
            TwoBars.stopped(s,line:first+n,"lost confirmation at \(n)",transcript:transcript)
        }
    }
    do {
        let s=EndOfPage.setup(),c=s.c,b=s.board
        EndOfPage.write(s,park:true)
        let before=b.payload
        var drift=b.point;drift.z+=0.004
        b.reply(b.status(at:drift));s.drain();c.returnAfterWriting()
        check(b.payload==before && c.origin==nil && !c.checkedLift && !c.waitingAtEnd,
              "Stationary height drift still allowed return")
    }
    do {
        let s=EndOfPage.setup(),c=s.c,b=s.board
        EndOfPage.write(s,park:true)
        let first=b.payload.count,transcript=b.payload+EndOfPage.returnA
        var drift=b.point;drift.z+=0.004
        b.earlyFeedback[first+1]=b.status("Run",at:drift)
        c.returnAfterWriting()
        TwoBars.stopped(s,line:first+1,"return height drift before XY",transcript:transcript)
        check(!c.waitingAtEnd,"Return failed but remained armed")
    }
    print("PASS End faults · restricted jobs, stale probes, lost MPos, XY/Z mismatch, parked and returning height drift")
}

// Signs relative to the normal axes. The Jinqian profile subsequently
// reverses paper Y. HandTrial's fixture already has that reversal applied.
private func orientationSigns(_ o:PaperOrientation)->Pt {
    switch o {
    case .normal:return Pt(1,1)
    case .turn:return Pt(-1,-1)
    case .flipX:return Pt(-1,1)
    case .flipY:return Pt(1,-1)
    }
}
private func parkHandTrial(_ s:Session) {
    let c=s.c,b=s.board,a=TwoBars.a,initial=b.probes,first=b.payload.count
    let signs=orientationSigns(c.paperOrientation),drop=c.effectiveDrop
    let raw=HandTrial.transcript(orientation:c.paperOrientation,drop:drop,park:true)
    let expected=raw.map{$0+"\n"},gates=[2,3,4,9,10,11,12,19,20]
    let end=XYZ(x:signs.x<0 ? 9.375:15.375,y:signs.y<0 ? -7.4:-9.85,z:0.75)
    guard let job=try? Motion.build(.handProof,plan:PagePlan(),p:c.profile,origin:a,
                                    reg:c.registration,penDrop:c.acceptedDrop,parkAtLastStroke:true) else {
        check(false,"Hand parking did not build");return
    }
    check(job.parkAtLastStroke && job.lines==raw && raw.count==21 && job.expect?.near(end,tol:1e-8)==true &&
          job.finalStrokeAt==[10,20] && job.penStops.keys.sorted()==gates &&
          job.proofPath.keys.sorted()==Array(2...20),"Hand parking kept a return move, gate or path vertex")
    // Decode each fixture line to verify the endpoint used by the live guard.
    // The first status belongs to A even though job.expect is the raised end.
    var position=a
    for n in 2...20 {
        for token in raw[n-1].split(separator:" ") {
            guard let v=Double(token.dropFirst()) else{continue}
            switch token.first {
            case "X":position.x=v
            case "Y":position.y=v
            case "Z":position.z=v
            default:break
            }
        }
        check(job.proofPath[n]?.near(position,tol:1e-8)==true &&
              (!gates.contains(n) || job.penStops[n]?.near(position,tol:1e-8)==true),
              "Hand parking target \(n) is inconsistent with the fixture")
    }
    b.earlyFeedback[first+1]=b.status()
    b.dropReports.formUnion((initial+1)...(initial+11))
    c.run(.handProof,plan:PagePlan(),parkAtLastStroke:true)
    for (i,n) in gates.enumerated() {
        let query=initial+i+1
        s.wait("parked hand gate \(n)"){b.probes>=query || c.phase != .send};s.drain()
        check(c.phase == .send && c.runKind == .handProof && c.acknowledged==n &&
              !c.waitingAtEnd && !c.checkedLift && c.framed==nil && b.probes==query &&
              job.penStops[n]?.near(b.point,tol:1e-8)==true &&
              Array(b.payload.dropFirst(first))==Array(expected.prefix(n)),
              "Parked hand sample advanced before verifying line \(n): \(b.payload.dropFirst(first))")
        let sent=b.sent
        c.returnAfterWriting();c.run(.handProof,plan:PagePlan(),parkAtLastStroke:true)
        check(b.sent==sent,"Early return or duplicate trial during hand sample")
        b.reply(b.status())
    }
    s.wait("hand park finish"){c.phase != .send};s.drain()
    check(c.phase == .finish && b.probes==initial+10 && c.acknowledged==21 && !c.waitingAtEnd &&
          b.point==end && Array(b.payload.dropFirst(first))==expected,"Hand sample moved after final lift")
    b.reply(b.status());b.reply(b.status());s.drain()
    check(c.phase == .finish && c.lastOK==nil && !c.waitingAtEnd,"Duplicate Idle parked the hand trial")
    if b.probes==initial+10 {s.advance(0.25)}
    check(b.probes==initial+11 && c.phase == .finish && !c.waitingAtEnd,"Missing final hand query")
    b.reply(b.status());s.wait("hand parked"){!c.phase.busy}
    check(c.idle && c.parkedProof && c.waitingAtEnd && c.origin==a && c.position==end &&
          c.lastOK == .handProof && !c.checkedLift && c.framed==nil &&
          Array(b.payload.dropFirst(first))==expected,"Hand trial did not remain at its raised endpoint")
}

private func testHandParkReturn() {
    for orientation in PaperOrientation.allCases {
        let s=TwoBars.setup(),b=s.board,c=s.c
        if orientation != .normal {
            var p=c.profile;p.orientation=orientation;c.setProfile(p)
            c.allowManual(true,noXYLimitSwitches:true);c.capture(EndOfPage.refs)
            HeightTrial.probe(s,6.2);c.acceptHeight()
            check(c.effectiveDrop==6.2,"Rotated height setup")
            s.run(.test,expectedDrop:6.2);s.run(.frame)
        }
        check(c.paperOrientation==orientation,"Hand trial used a different orientation")
        let before=b.payload
        c.run(.handProof,plan:s.page,parkAtLastStroke:true)
        check(b.payload==before && !c.phase.busy,"Caller paths entered a parked hand trial")
        parkHandTrial(s)
        let parked=b.payload,position=c.position,registration=c.registration
        b.reply(b.status());s.drain()
        c.run(.handProof,plan:PagePlan(),parkAtLastStroke:true)
        c.run(.handProof,plan:PagePlan());c.run(.proof,plan:PagePlan())
        c.run(.test,plan:s.page);c.run(.frame,plan:s.page);c.run(.write,plan:s.page)
        c.probeHeight(5);c.jog("X",1);c.jog("Z",0.1);c.nudgePaper(Pt(0,1))
        c.realign();c.capture(.engineHeader);c.goToB();s.drain()
        check(c.parkedProof && c.waitingAtEnd && c.registration==registration &&
              c.position==position && c.origin==TwoBars.a && b.payload==parked,
              "Hand parking permitted another job or registration change")
        let initial=b.probes
        b.dropReports.formUnion((initial+1)...(initial+2))
        c.returnAfterWriting();c.returnAfterWriting()
        s.wait("hand return first query"){c.phase != .send};s.drain()
        check(c.phase == .finish && c.runKind == .returnA && b.probes==initial+1 &&
              Array(b.payload.dropFirst(parked.count))==EndOfPage.returnA,"Unexpected hand return transcript")
        b.reply(b.status());b.reply(b.status());s.drain()
        check(c.phase == .finish && c.waitingAtEnd && c.lastOK==nil,"Hand return trusted duplicate feedback")
        s.advance(0.25)
        check(c.phase == .finish && b.probes==initial+2,"Hand return skipped its second query")
        b.reply(b.status());s.wait("hand return complete"){!c.phase.busy}
        let done=b.payload
        c.returnAfterWriting();c.run(.frame,plan:s.page);c.run(.write,plan:s.page)
        check(c.idle && c.atOrigin && c.position==TwoBars.a && !c.parkedProof && !c.waitingAtEnd &&
              c.lastOK == .returnA && !c.checkedLift && c.framed==nil &&
              c.reason(.frame,plan:s.page) != nil && c.reason(.write,plan:s.page) != nil &&
              b.payload==done,"Hand return granted formal lift or frame permissions")
    }
    print("PASS Hand park · 21 lines, 9 gates, four orientations, explicit F1200 return, no formal permission")
}

private func testHandParkFaults() {
    let noPrivilege=Session(),plain=noPrivilege.c
    plain.setProfile(.demo);plain.allowManual(true,noXYLimitSwitches:true);plain.capture()
    plain.run(.handProof,plan:PagePlan(),parkAtLastStroke:true)
    check(noPrivilege.board.payload.isEmpty && !plain.parkedProof,"Ordinary profile allowed hand parking")
    let raw=HandTrial.transcript(park:true).map{$0+"\n"}
    for n in [1,20] {
        let s=TwoBars.setup(),c=s.c,b=s.board
        if n==1 {
            // The actual endpoint is a dangerous false positive for initial A.
            b.earlyFeedback[1]=b.status(at:XYZ(x:15.375,y:-9.85,z:0.75))
        } else {b.dropAck=[20]}
        c.run(.handProof,plan:PagePlan(),parkAtLastStroke:true)
        if n==20 {
            s.wait("hand lost final lift ack"){b.payload.count>=20 || c.phase != .send};s.drain()
            s.advance(0.25);s.drain()
            check(b.payload==Array(raw.prefix(20)) && c.acknowledged==19,"Hand lift replayed on a lost ack")
            s.advance(4.6)
        }
        TwoBars.stopped(s,line:n,"bad start or missing final hand acknowledgment",transcript:raw)
        check(!c.parkedProof && !c.waitingAtEnd,"Failed hand trial retained a return")
    }
    for fault in ["disconnect","XY","Z","return"] {
        let s=TwoBars.setup(),c=s.c,b=s.board
        parkHandTrial(s)
        let parked=b.payload
        var p=b.point
        if fault=="XY" {p.x+=0.05} else {p.z+=0.01}
        if fault=="disconnect" {
            s.reconnect(.jinqian);c.returnAfterWriting()
            check(b.payload==parked && s.board.payload.isEmpty,"Reconnect replayed a parked sample")
        } else if fault=="return" {
            b.earlyFeedback[parked.count+1]=b.status("Run",at:p)
            c.returnAfterWriting()
            TwoBars.stopped(s,line:parked.count+1,"hand return drift",transcript:parked+EndOfPage.returnA)
        } else {
            b.reply(b.status(at:p));s.drain();c.returnAfterWriting()
            check(b.payload==parked,"Drift allowed a stale hand return")
        }
        check(!c.parkedProof && !c.waitingAtEnd && c.origin==nil && !c.checkedLift && c.framed==nil,
              "Hand parking survived \(fault)")
    }
    print("PASS Hand park faults · initial endpoint spoof, lost lift ack, XY/Z drift, interrupted return and reconnect")
}

private func testOrientationTransforms() {
    let choices:[PaperOrientation]=[.normal,.turn,.flipX,.flipY]
    check(Set(PaperOrientation.allCases)==Set(choices),"Expected four independent orientation choices")
    let a=TwoBars.a,refs=EndOfPage.refs,theta=Double.pi/180
    for orientation in choices {
        let sign=orientationSigns(orientation)
        let turned=orientation == .turn || orientation == .flipY
        let mirrored=orientation == .flipX || orientation == .flipY
        check(PaperOrientation(turned:turned,mirrored:mirrored)==orientation &&
              orientation.turned==turned && orientation.mirrored==mirrored,"Unexpected orientation encoding")
        var p=MachineProfile.jinqianSettings;p.orientation=orientation
        let bytes=try! JSONEncoder().encode(p)
        let saved=try! JSONDecoder().decode(MachineProfile.self,from:bytes)
        check(saved.orientation==orientation && saved.validation==nil &&
              saved.map(Pt(7,3))==Pt(sign.x*7,-sign.y*3),"Incorrect stored Jinqian axes for \(orientation)")
        // An exactly one-degree correction must preserve its sign after the
        // inverse mapping, including either single-axis reflection.
        let atB=XYZ(x:a.x+80*cos(theta)*sign.x,y:a.y-80*sin(theta)*sign.y,z:a.z)
        let initial=PaperRegistration(refs:refs,size:Pt(210,297))
        guard let corrected=try? initial.corrected(from:a,to:atB,profile:saved,scaleContent:true) else{
            check(false,"Could not correct mirrored paper");return
        }
        check(abs(corrected.angleDegrees-1)<1e-9 && abs(corrected.scale-1)<1e-9 &&
              saved.map(corrected.project(refs.b)).dist(Pt(atB.x-a.x,atB.y-a.y))<1e-9,
              "One-degree correction reversed for \(orientation)")
        // Deliberately use a different, unrestricted test profile for swapped
        // axes. A Jinqian hardware preset cannot itself be changed to swap.
        var custom=MachineProfile.demo
        custom.orientation=orientation;custom.swap=true;custom.invertX=true;custom.invertY=false
        custom.scaleX=1.021;custom.scaleY=0.973
        for point in [Pt(7,-3),Pt(-1.25,0.5),Pt(0,12),Pt(15,0)] {
            let expected=Pt(-point.y*sign.y*1.021,point.x*sign.x*0.973)
            check(custom.map(point).dist(expected)<1e-9 && custom.unmap(expected).dist(point)<1e-9,
                  "\(orientation) applied after swap or before inverse scaling")
        }
    }
    print("PASS Orientation math · four encodings, exact one-degree correction, unequal scales, swap and inverse")
}

private func testFourWayWriting() {
    let a=TwoBars.a,refs=EndOfPage.refs
    for orientation in PaperOrientation.allCases {
        let s=Session(.jinqian),c=s.c,b=s.board
        var p=confirmedPreset(s);p.orientation=orientation
        let sign=orientationSigns(orientation)
        b.setInitialPoint(a);s.drain()
        func jogBothAxes() {
            check(c.paperOrientation==orientation && c.paperRotated==(orientation == .turn),
                  "Wrong controller orientation for \(orientation)")
            for d in [2.0,-2.0] {
                s.jog("X",d*sign.x,5000){c.nudgePaper(Pt(d,0),xyRate:5000)}
                s.jog("Y",-d*sign.y,5000){c.nudgePaper(Pt(0,d),xyRate:5000)}
            }
            check(c.position==a && c.jinqianActive,"Paper nudges failed to return to A")
        }
        c.allowXYOnly(noXYLimitSwitches:true,jinqian:true,rotated180:orientation.turned,mirrored:orientation.mirrored)
        jogBothAxes();s.noJob("Four-way XY trial")
        c.disarmXYOnly()
        check(c.paperOrientation == .normal,"Leaked an XY-only orientation")
        c.setProfile(p);c.allowManual(true,noXYLimitSwitches:true)
        jogBothAxes();c.capture(refs)
        func finish(_ kind:RunKind) {
            s.wait("four-way registration"){c.phase != .send};s.drain()
            if c.phase == .finish {s.advance(0.25)}
            s.wait("four-way idle"){!c.phase.busy}
            check(c.lastOK==kind && c.idle && c.position?.z==a.z,"Registration \(kind) failed for \(orientation)")
        }
        c.goToB();finish(.locate)
        check(c.position==XYZ(x:a.x+80*sign.x,y:a.y,z:a.z),"Wrong B direction")
        // The simulated board reports millimetres to three decimals. A 1.396
        // mm nudge on the 80 mm baseline gives a one-degree correction to
        // within 0.001 degrees. The test above uses an exact one degree.
        s.jog("Y",-1.396*sign.y){c.nudgePaper(Pt(0,1.396))}
        c.acceptB(scaleContent:true);finish(.returnA)
        check(c.atOrigin && c.position==a && c.registration.twoPoints &&
              abs(c.registration.angleDegrees-1)<0.001,"Wrong A/B correction after \(orientation)")
        let strokes:Glyph=[[Pt(8,4),Pt(20,4),Pt(20,16)],[Pt(12,12),Pt(24,8)]]
        s.page=PagePlan()
        for stroke in strokes {s.page.append(stroke.map{$0+refs.a})}
        // Independent hand-computed matrix: [1,-k; k,1], followed by signed
        // paper axes, then the nonzero machine origin. Never reuse map/project.
        func xy(_ q:Pt,_ speed:Int)->String {
            let k=1.396/80
            let x=a.x+sign.x*(q.x-k*q.y),y=a.y-sign.y*(q.y+k*q.x)
            return "G53 G1 X\(fixed(x)) Y\(fixed(y)) F\(speed)\n"
        }
        s.run(.test)
        let f=b.payload.count
        s.run(.frame)
        let corners=[Pt(8,4),Pt(20,4),Pt(24,8),Pt(20,16),Pt(12,12),Pt(8,4),.zero]
        let frame=["G21 G90 G94\n"]+corners.map{xy($0,1200)}+["G4 P0.02\n"]
        check(Array(b.payload.dropFirst(f))==frame,"Four-way frame mismatch for \(orientation)")
        let w=b.payload.count,up="G53 G1 Z0.750 F8000\n",down="G53 G1 Z5.750 F8000\n"
        s.run(.write)
        let expected=["G21 G90 G94\n",up,xy(strokes[0][0],3000),down,
                      xy(strokes[0][1],5000),xy(strokes[0][2],5000),up,
                      xy(strokes[1][0],3000),down,xy(strokes[1][1],5000),up,xy(.zero,3000),"G4 P0.02\n"]
        check(Array(b.payload.dropFirst(w))==expected && c.position==a,"Double reflection or rotation for \(orientation)")
        p.orientation=orientation.mirrored ? .normal:.flipX
        c.setProfile(p)
        check(c.origin==nil && !c.checkedLift && !c.armed && !c.waitingAtEnd,"Mirror switch retained stale checks")
    }
    print("PASS Four-way writing · XY-only and armed jogs, nonzero A, B correction, asymmetric frame, ink and Z")
}

// This is the sole pre-authorization movement. Its target is an absolute
// machine Z, independent of paper, saved profiles and the eventual pen depth.
private enum SetupLift {
    static let wire=["G21 G90 G94\n","G53 G1 Z-0.500 F300\n","G4 P0.02\n"]
    static let from=XYZ(x:12.375,y:-8.625,z:0),raised=XYZ(x:12.375,y:-8.625,z:-0.5)
    static func reject(_ s:Session,_ label:String) {
        let c=s.c,b=s.board,sent=b.sent
        check(!c.canRaiseForSetup,"Setup lift offered for \(label)")
        c.raiseForSetup(noXYLimitSwitches:true)
        c.run(.setupLift,plan:PagePlan());c.run(.setupLift,plan:s.page)
        check(b.sent==sent && c.runKind==nil,"Setup motion accepted for \(label)")
    }
    static func lift(_ s:Session) {
        let c=s.c,b=s.board,base=b.probes
        b.setInitialPoint(from);s.drain()
        check(c.canRaiseForSetup && !c.armed && c.origin==nil,"Setup lift not offered at Z0")
        let before=b.sent
        c.raiseForSetup(noXYLimitSwitches:false)
        c.run(.setupLift,plan:PagePlan());c.run(.setupLift,plan:s.page)
        check(c.canRaiseForSetup && b.sent==before && c.idle,"Setup skipped the on-site confirmation")
        b.dropReports.formUnion((base+1)...(base+3))
        b.earlyFeedback[2]=b.status("Run",at:XYZ(x:from.x,y:from.y,z:-0.250))
        c.raiseForSetup(noXYLimitSwitches:true)
        s.wait("setup lift target probe"){b.probes>base || c.phase != .send};s.drain()
        check(c.phase == .send && c.runKind == .setupLift && c.acknowledged==2 &&
              c.count==3 && b.probes==base+1 && b.point==raised && b.sent==before+Array(wire.prefix(2))+["?"] &&
              !c.canRaiseForSetup && !c.armed && !c.xyOnly && c.origin==nil,
              "Setup lift did not wait at its single Z gate: \(b.sent)")
        let held=b.sent
        c.raiseForSetup(noXYLimitSwitches:true);c.allowManual(true,noXYLimitSwitches:true)
        c.allowXYOnly(noXYLimitSwitches:true,jinqian:true);c.capture();c.jog("X",0.5)
        check(b.sent==held && c.runKind == .setupLift && !c.armed && !c.xyOnly && c.origin==nil,
              "Setup lift allowed a concurrent action")
        b.reply(b.status());s.wait("setup lift dwell"){c.phase != .send};s.drain()
        check(c.phase == .finish && c.lastOK==nil && c.acknowledged==3 &&
              b.sent==held+[wire[2],"?"] && b.probes==base+2,"Setup dwell not gated by target Idle")
        b.reply(b.status());b.reply(b.status());s.drain()
        check(c.phase == .finish && c.lastOK==nil,"Setup accepted duplicate Idle from a single poll")
        if b.probes==base+2 {s.advance(0.25)}
        check(c.phase == .finish && b.probes==base+3 && b.sent==held+[wire[2],"?","?"],
              "Setup lift requires two separate terminal polls")
        b.reply(b.status());s.wait("setup lift complete"){!c.phase.busy}
        check(c.idle && c.lastOK == .setupLift && c.position==raised && b.payload==wire &&
              !c.armed && !c.xyOnly && !c.jinqianActive && !c.checkedLift && c.framed==nil &&
              c.origin==nil && c.probedDrop==nil && c.acceptedDrop==nil && !c.waitingAtEnd,
              "Setup lift granted additional movement or lost the raised position")
        reject(s,"repeated lift");s.locked("after setup lift")
    }
}

private func testSetupPermissions() {
    var changed=BoardInfo.jinqian;changed.settings[112]=7999
    var noPins=BoardInfo.jinqian;noPins.pins=""
    for info in [BoardInfo(),changed,noPins] {
        let s=Session(info)
        SetupLift.reject(s,"board without matched identity, settings and XY signal")
    }
    let s=Session(.jinqian),c=s.c,b=s.board
    let p=confirmedPreset(s)
    for z in [-0.5,-0.001,0.001,0.5] {
        b.setInitialPoint(XYZ(x:0,y:0,z:z));s.drain()
        SetupLift.reject(s,"initial Z\(z)")
    }
    for report in ["WPos:-20.600,-71.825,-5.000","MPos:0,0,0|WPos:-20.600,-71.825,-5",
                   "MPos:0,0,0|MPos:0,0,0","MPos:0,0,0,0"] {
        b.reply("<Idle|\(report)|Pn:XY>");s.drain()
        SetupLift.reject(s,"ambiguous or calculated Z0 \(report)")
    }
    b.setInitialPoint(.zero);s.drain()
    let poll=b.probes+1
    b.dropReports.insert(poll);s.advance(2.6)
    SetupLift.reject(s,"expired status")
    b.reply(b.status());s.drain()
    check(c.canRaiseForSetup,"Fresh direct MPos did not restore the setup offer")
    c.allowXYOnly(noXYLimitSwitches:true,jinqian:true)
    check(c.xyOnly,"Missing XY-only session");SetupLift.reject(s,"XY-only session")
    c.disarmXYOnly();c.setProfile(p);c.allowManual(true,noXYLimitSwitches:true)
    check(c.armed,"Missing armed session");SetupLift.reject(s,"armed with no origin")
    c.capture();check(c.origin == .zero,"Missing setup fixture origin")
    SetupLift.reject(s,"registered origin")
    s.run(.test);s.run(.frame)
    SetupLift.reject(s,"armed and framed sheet")
    check((try? Motion.build(.setupLift,plan:s.page,p:p,origin:.zero))==nil,
          "Generic document builder accepted setup motion")
    c.disconnect();SetupLift.reject(s,"disconnected board")
    print("PASS Setup lift permissions · exact machine Z0, matching board, fresh direct MPos, no generic or armed entry")
}

private func testSetupLift() {
    let s=Session(.jinqian),c=s.c,b=s.board,p=confirmedPreset(s)
    SetupLift.lift(s)
    c.setProfile(p);c.allowManual(true,noXYLimitSwitches:false)
    check(!c.armed,"Setup confirmation authorized normal operation")
    c.allowManual(true,noXYLimitSwitches:true);c.capture()
    check(c.origin==SetupLift.raised && c.atOrigin && !c.checkedLift && c.framed==nil,
          "Paper registration ignored the new raised Z")
    c.probeHeight(6.2)
    s.wait("negative Z height probe"){c.phase != .send};s.drain()
    check(c.phase == .finish && c.probedDrop==nil,"Height probe skipped terminal confirmation")
    s.advance(0.25);s.wait("negative Z height complete"){!c.phase.busy}
    let calibration=["G21 G90 G94\n","G53 G1 Z-0.500 F600\n","G53 G1 Z5.700 F600\n",
                     "G4 P2\n","G53 G1 Z-0.500 F600\n","G4 P0.02\n"]
    check(c.probedDrop==6.2 && c.effectiveDrop==5 && c.position==SetupLift.raised &&
          b.payload==SetupLift.wire+calibration,"A.Z -0.5 plus 6.2 did not produce 5.7")
    HeightTrial.accept(s,6.2)
    let first=b.payload.count
    c.run(.handProof,plan:PagePlan())
    s.wait("negative Z trial"){c.phase != .send};s.drain()
    if c.phase == .finish {s.advance(0.25)}
    s.wait("negative Z trial complete"){!c.phase.busy}
    let up="G53 G1 Z-0.500 F2400\n",down="G53 G1 Z5.700 F2400\n"
    check(c.lastOK == .handProof && c.position==SetupLift.raised && !c.checkedLift &&
          b.payload.dropFirst(first).filter{$0.contains(" Z")} == [up,down,up,down,up],
          "Hand sample did not use the raised pen baseline")
    let second=b.payload.count
    s.run(.test,expectedDrop:6.2);s.run(.frame);s.run(.write)
    let heights=b.payload.dropFirst(second).filter{$0.contains(" Z")}
    check(heights==[calibration[1],calibration[2],calibration[4],"G53 G1 Z-0.500 F8000\n",
                    "G53 G1 Z5.700 F8000\n","G53 G1 Z-0.500 F8000\n"] && c.position==SetupLift.raised,
          "Lift test, frame or writing changed the calibrated Z pair: \(heights)")
    s.jog("Z",0.5);c.allowManual(false);c.pageReferenceChanged()
    check(c.position==SetupLift.from && !c.armed && c.origin==nil,"Missing return to Z0 fixture")
    SetupLift.reject(s,"same session at Z0 after a jog and disarm")
    s.reconnect(.jinqian,point:SetupLift.raised)
    check(c.idle && c.position==SetupLift.raised && c.acceptedDrop==nil,"Reconnect lost reported Z")
    SetupLift.reject(s,"reconnect with Z already at -0.5")
    s.reconnect(.jinqian)
    check(c.canRaiseForSetup && s.board.payload.isEmpty,"Fresh connection at Z0 did not reset the one-shot")
    print("PASS Setup lift · fixed 3-line in-place move, target and two final polls, single use, -0.5 + 6.2 = 5.7 through writing")
}

private func testSetupFaults() {
    let wire=SetupLift.wire
    let bad:[(Int,String)]=[
        (1,"<Run|MPos:0,0,-0.020|Pn:XY>"),
        (2,"<Run|MPos:0.004,0,-0.250|Pn:XY>"),(2,"<Run|MPos:0,-0.004,-0.250|Pn:XY>"),
        (2,"<Run|MPos:0,0,0.004|Pn:XY>"),(2,"<Run|MPos:0,0,-0.504|Pn:XY>"),
        (2,"<Idle|WPos:-20.600,-71.825,-5.500|Pn:XY>"),
        (2,"<Run|MPos:0,0,-0.250|MPos:0,0,-0.250|Pn:XY>"),
        (2,"<Run|MPos:0,0,-0.250|WPos:-20.600,-71.825,-5.250|Pn:XY>"),
        (2,"<Run|MPos:0,0,-0.250|Pn:X>"),(2,"ALARM:1"),
        (3,"<Idle|MPos:0,0,-0.496|Pn:XY>"),(3,"<Idle|MPos:0.004,0,-0.500|Pn:XY>")]
    for (n,report) in bad {
        let s=Session(.jinqian)
        s.board.earlyFeedback[n]=report
        s.c.raiseForSetup(noXYLimitSwitches:true)
        TwoBars.stopped(s,line:n,"unsafe setup lift \(report)",transcript:wire)
        SetupLift.reject(s,"aborted setup lift")
    }
    for n in 1...3 {
        let s=Session(.jinqian),b=s.board,c=s.c
        b.dropAck=[n];c.raiseForSetup(noXYLimitSwitches:true)
        s.wait("lost setup ack"){b.payload.count>=n || c.phase != .send};s.drain()
        s.advance(0.25);s.drain()
        check(c.phase == .send && c.acknowledged==n-1 && b.payload==Array(wire.prefix(n)),
              "Idle replaced a setup acknowledgement at \(n)")
        s.advance(4.6)
        TwoBars.stopped(s,line:n,"lost setup acknowledgement \(n)",transcript:wire)
    }
    for poll in 1...3 {
        let s=Session(.jinqian),b=s.board,c=s.c,base=b.probes
        b.dropReports.formUnion((base+poll)...(base+10))
        c.raiseForSetup(noXYLimitSwitches:true)
        s.wait("setup target or terminal poll"){b.probes>=base+min(2,poll) || c.phase == .stopping}
        s.drain()
        if poll==3 {s.advance(0.25);s.drain()}
        let n=poll==1 ? 2:3
        check(b.probes==base+poll && b.payload==Array(wire.prefix(n)) && c.lastOK==nil,
              "Setup advanced past missing poll \(poll)")
        if poll==1 {
            b.reply(b.status("Run"));s.drain();s.advance(0.25);s.drain()
            check(b.payload.count==2 && b.probes==base+2 && c.phase == .send,
                  "Run at the target released the dwell or repeated movement")
        }
        b.reply(b.status(at:XYZ(x:0,y:0,z:-0.496)))
        TwoBars.stopped(s,line:n,"wrong Z at setup poll \(poll)",transcript:wire)
    }
    do {
        let s=Session(.jinqian),b=s.board,c=s.c,base=b.probes
        b.dropReports.formUnion((base+1)...(base+10))
        c.raiseForSetup(noXYLimitSwitches:true)
        s.wait("setup gate timeout"){b.probes>base};s.drain()
        s.advance(0.3);check(b.probes==base+1,"Overlapping setup probes")
        s.advance(0.18);s.drain()
        check(b.probes==base+2 && b.payload==Array(wire.prefix(2)),"Lost status replayed setup motion")
        s.advance(4.6)
        TwoBars.stopped(s,line:2,"lost setup height report",transcript:wire)
    }
    print("PASS Setup faults · both XY and Z bounds, WPos, wrong gate and terminal samples, missing replies, no replay")
}

private func testParkObservation() {
    for proof in [false,true] {
        let s=proof ? TwoBars.setup():EndOfPage.setup(),c=s.c,b=s.board
        let initial=b.sent
        c.recordPenFall()
        check(c.armed && b.sent==initial && c.parkedSeconds==0,"Pen fall accepted outside a parked job")
        if proof {parkHandTrial(s)} else {EndOfPage.write(s,park:true)}
        let end=c.position,oldA=c.origin,prior=c.registration,moves=b.payload
        var elapsed=0.0
        check(c.parkedSeconds==0,"Park timer includes travel time")
        for dt in [0.25,1.25,2.0,0.75] {
            s.advance(dt);s.drain();elapsed+=dt
            let sent=b.sent
            c.pageReferenceChanged()
            check(c.waitingAtEnd && c.parkedProof==proof && c.parkedSeconds==elapsed &&
                  c.position==end && c.origin==oldA && c.registration==prior && c.armed &&
                  c.lastOK==(proof ? .handProof:.write) && b.sent==sent && b.payload==moves,
                  "Editing a page released or reset a physical clearance check")
            SetupLift.reject(s,"pending end-of-page clearance")
        }
        let sent=b.sent
        c.recordPenFall()
        check(c.idle && c.connected && c.isOpen && !b.closed && c.position==end &&
              !c.armed && !c.xyOnly && !c.waitingAtEnd && !c.parkedProof && c.parkedSeconds==0 &&
              c.lastOK==nil && c.origin==nil && !c.checkedLift && c.framed==nil && b.sent==sent &&
              c.message.contains("回落"),"Pen fall moved the pen or retained job privileges")
        c.recordPenFall();c.returnAfterWriting();c.raiseForSetup(noXYLimitSwitches:true)
        s.locked("reported pen fall")
        s.advance(1);s.drain()
        check(c.idle && c.isOpen && !b.closed && c.position==end && c.parkedSeconds==0 &&
              b.sent==sent+["?"] && b.payload==moves,"Pen fall triggered a reset, return or disconnect")
    }
    print("PASS Park observation · monotonic elapsed time, sheet edits preserve pending clearance, pen fall locks without moving or closing")
}

// Two asymmetric strokes, including a multi-segment stroke. Verified and
// fluid send identical motor commands. Fast uses the same endpoints.
private enum TempoTrial {
    static let modes:[WritingTempo]=[.verified,.fluid,.fast]
    static func wire(_ park:Bool,tempo:WritingTempo = .verified)->[String] {
        let up="G53 G1 Z0.750 F\(fixed(tempo.upRate))\n"
        let down="G53 G1 Z5.750 F\(fixed(tempo.downRate))\n"
        let travel="F\(fixed(tempo.travelRate))\n"
        let ink="F\(fixed(tempo.inkRate))\n"
        let body=["G21 G90 G94\n",up,"G53 G1 X14.375 Y-9.625 \(travel)",down,
                  "G53 G1 X15.375 Y-10.625 \(ink)",up,"G53 G1 X16.375 Y-11.625 \(travel)",down,
                  "G53 G1 X17.375 Y-12.625 \(ink)","G53 G1 X18.381 Y-13.631 \(ink)",up]
        return body+(park ? []:["G53 G1 X12.375 Y-8.625 \(travel)"])+["G4 P0.02\n"]
    }
    static let stops:[Int:XYZ]=[
        2:TwoBars.a,3:XYZ(x:14.375,y:-9.625,z:0.75),4:XYZ(x:14.375,y:-9.625,z:5.75),
        5:XYZ(x:15.375,y:-10.625,z:5.75),6:XYZ(x:15.375,y:-10.625,z:0.75),
        7:XYZ(x:16.375,y:-11.625,z:0.75),8:XYZ(x:16.375,y:-11.625,z:5.75),
        10:XYZ(x:18.381,y:-13.631,z:5.75),11:EndOfPage.endpoint(false)]
    static func gates(_ tempo:WritingTempo)->[Int] {
        tempo == .verified ? [2,3,4,5,6,7,8,10,11]:[2,4,6,8,11]
    }
    static func setup(_ tempo:WritingTempo)->Session {
        let s=EndOfPage.setup(),c=s.c,b=s.board,sent=b.sent
        check(c.tempo == .original && c.framed==s.page.bounds,"Missing original tempo fixture")
        c.selectTempo(tempo)
        check(c.tempo==tempo && c.checkedLift && c.origin==TwoBars.a && c.registration.refs==EndOfPage.refs &&
              c.framed==nil && c.reason(.frame,plan:s.page)==nil && c.reason(.write,plan:s.page) != nil,
              "Changing tempo lost the pen check or reused old framing")
        c.run(.write,plan:s.page,parkAtLastStroke:true)
        check(b.sent==sent,"Tempo switch moved or allowed writing without a new frame")
        s.run(.frame)
        c.selectTempo(tempo)
        check(c.framed==s.page.bounds && c.reason(.write,plan:s.page)==nil,"Same tempo invalidated frame")
        return s
    }
    static func gate(_ s:Session,_ n:Int,query:Int,first:Int,withClock:Bool=false) {
        let b=s.board,c=s.c,tempo=c.tempo
        if withClock {
            s.wait("timed gate ack \(n)"){c.acknowledged>=n || c.phase != .send}
            if b.probes<query {s.advance(0.35)}
        }
        s.wait("timed motion at \(n)"){b.probes>=query || c.phase != .send};s.drain()
        check(c.phase == .send && c.runKind == .write && c.acknowledged==n && b.probes==query &&
              b.sent.last=="?" && !c.waitingAtEnd && c.lastOK==nil && b.point.near(stops[n]!,tol:1e-8) &&
              Array(b.payload.dropFirst(first))==Array(wire(true,tempo:tempo).prefix(n)),
              "Wrong \(tempo) gate \(n), got \(c.acknowledged) and \(b.payload.dropFirst(first))")
        let sent=b.sent
        c.selectTempo(.original);c.run(.write,plan:s.page);c.returnAfterWriting()
        check(c.tempo==tempo && b.sent==sent && c.runKind == .write,"Tempo change or new job while writing")
    }
}

private func testTempoPrograms() {
    let s=EndOfPage.setup(),c=s.c
    for park in [false,true] {
        let original=try! Motion.build(.write,plan:s.page,p:c.profile,origin:TwoBars.a,
                                       reg:c.registration,parkAtLastStroke:park)
        check(original.tempo == .original && original.queryDelay.isEmpty &&
              original.penStops.keys.sorted()==[2,11] &&
              original.lines.map{$0+"\n"}==EndOfPage.wire(park),"Default writing preset changed")
        var jobs=[WritingTempo:Program]()
        for tempo in TempoTrial.modes {
            let job=try! Motion.build(.write,plan:s.page,p:c.profile,origin:TwoBars.a,
                                      reg:c.registration,parkAtLastStroke:park,tempo:tempo)
            jobs[tempo]=job
            let gates=TempoTrial.gates(tempo)
            check(job.tempo==tempo && job.parkAtLastStroke==park && job.finalStrokeAt==[6,11] &&
                  job.lines.map{$0+"\n"}==TempoTrial.wire(park,tempo:tempo) && job.penStops.keys.sorted()==gates &&
                  job.expect?.near(park ? EndOfPage.endpoint(false):TwoBars.a,tol:1e-8)==true,
                  "Wrong measured writing program or stop count for \(tempo)")
            check(job.queryDelay.keys.sorted()==Array(gates.dropFirst()) &&
                  job.queryDelay.values.allSatisfy{$0.isFinite && $0>0} &&
                  gates.allSatisfy{job.penStops[$0]?.near(TempoTrial.stops[$0]!,tol:1e-8)==true},
                  "Measured timing or gate positions differ from actual commands")
        }
        let a=jobs[.verified]!,b=jobs[.fluid]!,f=jobs[.fast]!
        check(a.lines==b.lines,"Changing between measured tempos changed motor commands")
        let geometry:([String])->[String]={lines in lines.map{$0.components(separatedBy:" F")[0]}}
        check(geometry(a.lines)==geometry(f.lines) && f.penStops.keys.sorted()==[2,4,6,8,11],
              "Fast tempo changed geometry or required gates")
        for (previous,stop) in [(3,4),(5,6),(7,8),(10,11)] {
            let combined=a.queryDelay[previous]!+a.queryDelay[stop]!
            check(abs(combined-b.queryDelay[stop]!)<0.000001,"Merged leg \(stop) lost XY or Z time")
            check(f.queryDelay[stop]!<b.queryDelay[stop]!,"Fast leg \(stop) did not shorten estimated delay")
        }
    }
    for tempo in TempoTrial.modes {
        for kind in [RunKind.frame,.height,.test,.handProof,.proof] {
            let input=kind == .frame ? s.page:PagePlan()
            let job=try? Motion.build(kind,plan:input,p:c.profile,origin:TwoBars.a,penDrop:6.2,tempo:tempo)
            check(job==nil,"\(tempo) accepted outside writing: \(kind)")
        }
        let other=try? Motion.build(.write,plan:s.page,p:.demo,origin:TwoBars.a,tempo:tempo)
        check(other==nil,"Generic profile accepted measured feeds")
    }
    print("PASS Tempo programs · unchanged original, identical F3600/3000/2400/4800 motion, fast F4200/4200/3000/6000 geometry, 9 vs 5 stops, combined delays")
}

private func testTempoSelection() {
    let locked=Session(.jinqian),controller=locked.c
    controller.selectTempo(.verified)
    check(controller.tempo == .original,"Unarmed tempo switch")
    controller.allowXYOnly(noXYLimitSwitches:true,jinqian:true);controller.selectTempo(.fluid)
    check(controller.xyOnly && controller.tempo == .original,"XY-only tempo switch")
    controller.disarmXYOnly();controller.setProfile(.demo);controller.allowManual(true,noXYLimitSwitches:true)
    controller.selectTempo(.verified)
    check(controller.armed && controller.tempo == .original,"Generic profile changed to measured feeds")
    for tempo in TempoTrial.modes {
        let s=TwoBars.setup(),b=s.board,c=s.c
        HeightTrial.probe(s,6.2);c.selectTempo(tempo)
        check(c.tempo == .original && c.probedDrop==6.2,"Changed tempo during pending pen review")
        HeightTrial.accept(s,6.2);s.run(.test,expectedDrop:6.2);s.run(.frame)
        c.selectTempo(tempo)
        check(c.tempo==tempo && c.checkedLift && c.framed==nil && c.acceptedDrop==6.2 && c.origin==TwoBars.a,
              "Tempo change lost calibrated lift or reused a frame")
        HeightTrial.proof(s,.handProof,6.2)
        let first=b.payload.count
        s.run(.test,expectedDrop:6.2)
        let expected=HeightTrial.wire(6.2).map{$0=="G4 P2\n" ? "G4 P0.3\n":$0}
        check(Array(b.payload.dropFirst(first))==expected && c.tempo==tempo,
              "Tempo affected the test feed or pen-up command")
        s.run(.frame);c.selectTempo(.original)
        check(c.tempo == .original && c.checkedLift && c.acceptedDrop==6.2 && c.framed==nil,
              "Switch back to original did not require new framing")
        c.selectTempo(tempo);s.reconnect(.jinqian)
        check(c.tempo == .original && !c.armed && c.acceptedDrop==nil,"Reconnect retained measured feeds")
    }
    print("PASS Tempo controls · confirmed session only, fresh frame, calibrated lift retained, trial and test unchanged")
}

private func testTimedWriting() {
    for tempo in TempoTrial.modes {
        for park in [true,false] {
            let s=TempoTrial.setup(tempo),b=s.board,c=s.c,first=b.payload.count
            var query=b.probes
            b.dropReports.formUnion((query+1)...(query+16))
            c.run(.write,plan:s.page,parkAtLastStroke:park)
            for n in TempoTrial.gates(tempo) {
                query+=1
                TempoTrial.gate(s,n,query:query,first:first,withClock:!park)
                if n==4 {
                    // The board may already report target XYZ while the pen
                    // is moving. Retry the read, never the motor command.
                    let sent=b.payload
                    b.reply(b.status("Run"));s.drain()
                    query+=1
                    s.wait("Run re-query"){b.probes>=query || c.phase != .send};s.drain()
                    check(b.probes==query && b.payload==sent && c.acknowledged==4 && c.phase == .send,
                          "Timed Run at target released the next leg")
                }
                b.reply(b.status())
            }
            s.wait("timed finish"){c.phase != .send};s.drain()
            let expected=TempoTrial.wire(park,tempo:tempo)
            check(c.phase == .finish && !c.waitingAtEnd && b.probes==query+1 &&
                  Array(b.payload.dropFirst(first))==expected,"Timed writing skipped terminal confirmation")
            c.selectTempo(.original)
            b.reply(b.status());b.reply(b.status());s.drain()
            check(c.phase == .finish && c.lastOK==nil && c.tempo==tempo,"Duplicate timed terminal Idle accepted")
            s.wait("second timed final query"){b.probes>=query+2 || c.phase != .finish}
            check(c.phase == .finish && b.probes==query+2,"Missing independent final query")
            b.reply(b.status());s.wait("timed write complete"){!c.phase.busy}
            check(c.lastOK == .write && c.waitingAtEnd==park && c.checkedLift && c.framed==nil &&
                  c.position==(park ? EndOfPage.endpoint(false):TwoBars.a) &&
                  Array(b.payload.dropFirst(first))==expected,"Timed writing ended at the wrong point")
            if park {
                let sent=b.sent
                c.selectTempo(.original)
                check(c.tempo==tempo && c.waitingAtEnd && b.sent==sent,"Parked job changed tempo")
            }
        }
    }
    print("PASS Timed writing · actual delayed polls and fake-clock pulses, Run re-query, double Idle, park and return")
}

private func testTimedFaults() {
    for tempo in TempoTrial.modes {
        let gates=TempoTrial.gates(tempo)
        // Deliberately reject each scheduled gate, including the extra
        // pre-contact and end-of-ink positions of the verified preset.
        for n in gates {
            let s=TempoTrial.setup(tempo),c=s.c,b=s.board,first=b.payload.count
            let transcript=b.payload+TempoTrial.wire(true,tempo:tempo),query=b.probes+gates.firstIndex(of:n)!+1
            b.dropReports.insert(query)
            c.run(.write,plan:s.page,parkAtLastStroke:true)
            for stop in gates.prefix(while:{$0<=n}) {
                s.wait("acknowledged \(stop)"){c.acknowledged>=stop || c.phase != .send}
                if c.acknowledged==stop && b.probes<query {s.advance(0.35);s.drain()}
            }
            TempoTrial.gate(s,n,query:query,first:first,withClock:true)
            var wrong=b.point
            if n==2 || n==6 || n==11 {wrong.z+=0.004} else {wrong.x+=0.011}
            b.reply(b.status(at:wrong))
            TwoBars.stopped(s,line:first+n,"\(tempo) mismatched gate \(n)",transcript:transcript)
        }
        for fault in ["WPos","lost ack","stale","lost status"] {
            let s=TempoTrial.setup(tempo),c=s.c,b=s.board,first=b.payload.count
            let transcript=b.payload+TempoTrial.wire(true,tempo:tempo),query=b.probes+gates.firstIndex(of:4)!+1
            b.dropReports.formUnion(query...(query+12))
            if fault=="lost ack" || fault=="stale" {b.dropAck.insert(first+4)}
            c.run(.write,plan:s.page,parkAtLastStroke:true)
            s.wait("timed down command"){b.payload.count>=first+4 || c.phase != .send};s.drain()
            if fault=="lost ack" || fault=="stale" {
                s.advance(0.35);s.drain()
                check(c.acknowledged==3 && b.probes==query && b.payload.count==first+4,
                      "Missing timed heartbeat before ACK")
                if fault=="stale" {
                    b.reply("ok");s.drain()
                    b.reply(b.status());s.drain()
                    check(c.acknowledged==4 && b.probes==query+1 && b.payload.count==first+4,
                          "Old heartbeat released the first ink stroke")
                } else {
                    b.reply(b.status());s.drain()
                    check(c.acknowledged==3 && b.payload.count==first+4,"Idle substituted for a timed ACK")
                }
            } else {
                TempoTrial.gate(s,4,query:query,first:first)
                if fault=="WPos" {
                    // WCO would project this to the exact expected XYZ.
                    b.reply("<Idle|WPos:-6.225,-81.450,0.750|Pn:XY>")
                    TwoBars.stopped(s,line:first+4,"\(tempo) WPos-only",transcript:transcript)
                    continue
                }
                s.advance(0.25);s.drain()
                check(b.probes==query && b.payload.count==first+4,"Overlapping measured polls")
                s.advance(0.22);s.drain()
                check(b.probes==query+1 && b.payload.count==first+4,"A lost status repeated a motion")
            }
            s.advance(4.6)
            TwoBars.stopped(s,line:first+4,"\(tempo) \(fault)",transcript:transcript)
        }
    }
    print("PASS Timed faults · every gate, WPos-only, lost ack or status and stale heartbeat, no movement replay")
}

// Independent fast fixture. A 28 mm gap and a 0.75 mm gap exercise both
// acceleration regimes. The second stroke bends, so using its chord for
// the query time would miss 4 mm of ink. None of the expected rates or
// positions below are read from the production tempo or path builder.
private func testFastCalibratedPage() {
    let s=Session(.jinqian),c=s.c,b=s.board,p=confirmedPreset(s)
    SetupLift.lift(s)
    c.setProfile(p);c.allowManual(true,noXYLimitSwitches:true);c.capture()
    c.probeHeight(6.2)
    s.wait("fast calibration finish"){c.phase != .send};s.drain()
    s.advance(0.25);s.wait("fast calibration complete"){!c.phase.busy}
    HeightTrial.accept(s,6.2)
    s.page=PagePlan()
    s.page.append([Pt(28,0),Pt(31,4)])
    s.page.append([Pt(31,4.75),Pt(34,8.75),Pt(37,4.75)])
    c.selectTempo(.fast);s.run(.test,expectedDrop:6.2);s.run(.frame)
    let origin=XYZ(x:12.375,y:-8.625,z:-0.5),end=XYZ(x:49.375,y:-13.375,z:-0.5)
    let up="G53 G1 Z-0.500 F6000",down="G53 G1 Z5.700 F4200"
    let lines=["G21 G90 G94",up,"G53 G1 X40.375 Y-8.625 F4200",down,
               "G53 G1 X43.375 Y-12.625 F3000",up,"G53 G1 X43.375 Y-13.375 F4200",down,
               "G53 G1 X46.375 Y-17.375 F3000","G53 G1 X49.375 Y-13.375 F3000",up,"G4 P0.02"]
    let job=try! Motion.build(.write,plan:s.page,p:p,origin:origin,penDrop:6.2,
                              parkAtLastStroke:true,tempo:.fast)
    check(c.origin==origin && c.acceptedDrop==6.2 && c.tempo == .fast && job.lines==lines &&
          job.expect==end && job.penStops.keys.sorted()==[2,4,6,8,11],
          "Fast geometry or feed changed on the calibrated -0.5 to 5.7 page")
    // 70 mm/s down and in transit, 50 mm/s writing and 100 mm/s up.
    let fall=6.2/70+70.0/8000+0.009,rise=6.2/100+100.0/8000+0.009
    let gaps=[28.0/70+70.0/3000+0.007,2*sqrt(0.75/3000)+0.007]
    let draws=[5.0/50+0.016,10.0/50+0.016]
    let delays=[4:gaps[0]+fall,6:draws[0]+rise,8:gaps[1]+fall,11:draws[1]+rise]
    check(job.queryDelay.count==4 && delays.allSatisfy{abs((job.queryDelay[$0.key] ?? -1)-$0.value)<1e-7},
          "Fast query delays lost an XY, bend or calibrated lift: \(job.queryDelay)")
    var active=p;active.zDrop=6.2
    let parked=Timeline(s.page,active,tempo:.fast,parkAtLastStroke:true)
    let returned=Timeline(s.page,active,tempo:.fast)
    let total=delays.values.reduce(0,+)+4*0.008
    check(abs(parked.total-total)<1e-7 && abs(returned.total-total-hypot(37,4.75)/70)<1e-7 &&
          abs(parked.travel-28.75)<1e-7 && parked.completed(at:parked.end[0])==1 &&
          parked.completed(at:parked.total)==2,"Fast preview time disagrees with relative pen height or parking")
    let first=b.payload.count,base=b.probes
    b.dropReports.formUnion((base+1)...(base+7))
    c.run(.write,plan:s.page,parkAtLastStroke:true)
    for (i,n) in [2,4,6,8,11].enumerated() {
        s.wait("fast calibrated line \(n)"){c.acknowledged>=n || c.phase != .send}
        if b.probes<base+i+1 {s.advance(0.35)}
        s.wait("fast query \(n)"){b.probes>=base+i+1 || c.phase != .send}
        check(c.phase == .send && c.acknowledged==n && b.probes==base+i+1 &&
              Array(b.payload.dropFirst(first))==lines.prefix(n).map{$0+"\n"},
              "Fast calibrated move escaped gate \(n)")
        b.reply(b.status())
    }
    s.wait("fast terminal checks"){c.phase != .send};s.drain()
    check(c.phase == .finish && b.probes==base+6,"Missing first fast terminal poll")
    b.reply(b.status());s.drain()
    if b.probes==base+6 {s.advance(0.25)}
    check(c.phase == .finish && b.probes==base+7,"Missing second fast terminal poll")
    b.reply(b.status());s.wait("fast parked at last stroke"){!c.phase.busy}
    check(c.waitingAtEnd && c.position==end && c.lastOK == .write && c.origin==origin &&
          Array(b.payload.dropFirst(first))==lines.map{$0+"\n"},"Fast page did not stop at the last stroke")
    // The firmware can keep reporting a perfect Z while the mechanism sticks.
    // The operator's observation must block even a deliberate return request.
    let moves=b.payload
    for _ in 0..<3 {s.advance(1);s.drain()}
    check(c.position==end && c.waitingAtEnd && c.parkedSeconds==3 && b.payload==moves,
          "Stationary MPos silently approved mechanical clearance")
    let sent=b.sent
    c.recordPenFall();c.returnAfterWriting();c.run(.write,plan:s.page)
    check(c.isOpen && c.idle && !c.waitingAtEnd && !c.armed && !c.checkedLift &&
          c.acceptedDrop==nil && c.origin==nil && b.sent==sent,
          "Mechanical obstruction report retained authorization or triggered a move")
    print("PASS Fast calibrated page · independent feeds, -0.5 to 5.7, combined timing and human lock despite matching MPos")
}

private func testFastLiftFaults() {
    // Keep a status stream alive at the first inter-stroke lift. Even a
    // matching MPos must not release XY while Run persists without progress.
    for fault in ["stalled","no lift","early stop"] {
        let s=TempoTrial.setup(.fast),b=s.board,c=s.c,first=b.payload.count,base=b.probes
        let transcript=b.payload+TempoTrial.wire(true,tempo:.fast)
        b.dropReports.formUnion((base+3)...(base+32))
        c.run(.write,plan:s.page,parkAtLastStroke:true)
        s.wait("fast first inter-stroke lift"){c.acknowledged>=6 || c.phase != .send}
        if fault=="early stop" {
            // An already scheduled query cannot resume a cancelled leg.
            c.stop()
        } else {
            TempoTrial.gate(s,6,query:base+3,first:first,withClock:true)
            if fault=="no lift" {
                b.reply(b.status(at:XYZ(x:15.375,y:-10.625,z:5.75)))
            } else {
                for _ in 0..<18 {
                    b.reply(b.status("Run"));s.drain()
                    check(b.payload.count==first+6 && c.phase == .send,
                          "Repeated Run at the first lift released the second stroke")
                    s.advance(1);s.drain()
                    if c.phase == .stopping {break}
                }
            }
        }
        TwoBars.stopped(s,line:first+6,"fast inter-stroke \(fault)",transcript:transcript)
    }
    print("PASS Fast lift faults · frozen Run, still-down Idle and cancellation stop before next XY")
}

@main enum WriterDeviceTests {
    static func main(){
        testXYOnly()
        testProfile()
        testInvalidBoards()
        testInputGuards()
        testJogFaults()
        testJinqianIdentity()
        testJinqianTrial()
        testJinqianWrite()
        testJinqianLiftFaults()
        testTwoBarsPermissions()
        testTwoBarsTranscript()
        testTwoBarsFaults()
        testProofLostReplies(.proof,TwoBars.wire)
        testHandTranscript()
        testHandFaults()
        testProofLostReplies(.handProof,HandTrial.wire)
        testHeightPermissions()
        testHeightConsumers()
        testHeightLifetime()
        testHeightFaults()
        testRotationAndNudges()
        testRotatedWriting()
        testEndOfPage()
        testEndFaults()
        testHandParkReturn()
        testHandParkFaults()
        testOrientationTransforms()
        testFourWayWriting()
        testSetupPermissions()
        testSetupLift()
        testSetupFaults()
        testParkObservation()
        testTempoPrograms()
        testTempoSelection()
        testTimedWriting()
        testTimedFaults()
        testFastCalibratedPage()
        testFastLiftFaults()
        print("WriterDeviceTests OK · nonvirtual in-memory board only")
    }
}
