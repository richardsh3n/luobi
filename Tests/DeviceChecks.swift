import Foundation
import Darwin
func expect(_ ok:@autoclosure ()->Bool,_ title:String,file:String=#file,line:Int=#line) {
    if !ok(){print("FAIL \(title) (\(file):\(line))");exit(3)}
    print("PASS",title)
}
func spin(_ label:String,_ seconds:Double=4,when:()->Bool) {
    let t=Date().addingTimeInterval(seconds)
    while !when() && Date()<t {RunLoop.current.run(until:Date().addingTimeInterval(0.005))}
    expect(when(),label)
}
final class TrapPort:PlotPort {
    var virtual=true
    var extraSettings=[String]()
    var options="V"
    var sendOptions=true
    var skipSettings=Set<Int>()
    var failStopping=Set<String>()
    var overrideReading="|Ov:100,100,100"
    var coords="0,0,0"
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    var sent=[String]()
    var handshake=true
    var version="1.1h"
    var laser=false
    var autoIdle=false
    var inch=false
    var asWPOS=false
    var state="Idle"
    func start()throws {}
    func close(){}
    func send(_ bytes:String)throws {
        sent.append(bytes)
        if handshake {
            switch bytes {
            case "?":onLine?(asWPOS ? "<Idle|WPos:1,1,-1|WCO:1,2,3>":"<Idle|MPos:\(coords)\(overrideReading)>");if sent.count>=4{handshake=false}
            case "$I\n":onLine?("[VER:\(version).test]");if sendOptions {onLine?("[OPT:\(options),15,128]")};onLine?("ok")
            case "$$\n":
                let defaults=[(13,inch ? 1:0),(20,0),(22,0),(23,0),(30,1000),(31,0),(32,laser ? 1:0),(130,300),(131,400),(132,10)]
                for (key,value) in defaults where !skipSettings.contains(key) && !extraSettings.contains(where:{$0.hasPrefix("$\(key)=")}) {
                    onLine?("$\(key)=\(value)")
                }
                extraSettings.forEach{onLine?($0)};onLine?("ok")
            default:break
            }
        } else if failStopping.contains(bytes) {throw LuobiError("模拟端口不可写")}
        else if autoIdle && bytes=="?"{onLine?("<\(state)|MPos:0,0,0>")}
    }
}
// No motor devices and no real preferences are touched by these fixtures.
final class ProfileMemory:UserDefaults {
    var values=[String:Data]()
    override func set(_ value:Any?,forKey key:String) {values[key]=value as? Data}
    override func data(forKey key:String)->Data? {values[key]}
}
func progressChecks() {
    var now=100.0
    let c=Controller(uptime:{now})
    var page=PagePlan();page.append([Pt(20,20),Pt(185,260)])
    func readyForFrame()->TrapPort {
        let q=TrapPort();c.attach(q,name:"Frame")
        c.allowManual(true);c.capture();c.run(.test,plan:page)
        for _ in 0..<c.count {q.onLine?("ok")}
        for _ in 1...2 {q.onLine?("<Idle|MPos:0,0,0>")}
        c.run(.frame,plan:page)
        for _ in 1..<c.count {q.onLine?("ok")}
        expect(c.phase == .send && q.sent.last=="G4 P0.02\n","G4 waits for planner")
        return q
    }
    let q=readyForFrame()
    for i in 1...24 {
        now+=2;q.onLine?("<Run|MPos:\(i),-20,0>");c.pulse()
    }
    expect(c.phase == .send && c.acknowledged==c.count-1,"48 seconds of movement keeps pending G4 alive")
    c.togglePause()
    q.onLine?("<Hold:1|MPos:25,-20,0>")
    c.togglePause()
    expect(c.phase == .pausing && !q.sent.contains("~"),"no premature resume during deceleration")
    q.onLine?("<Hold:0|MPos:26,-20,0>")
    for _ in 1...12 {now+=2;q.onLine?("<Hold:0|MPos:26,-20,0>");c.pulse()}
    expect(c.phase == .hold,"intentional pause suspends progress timeout")
    c.togglePause();q.onLine?("<Hold:0|MPos:26,-20,0>")
    expect(c.phase == .resuming,"resume needs controller acknowledgement")
    q.onLine?("<Run|MPos:27,-20,0>")
    for i in 28...38 {now+=2;q.onLine?("<Run|MPos:\(i),-20,0>");c.pulse()}
    q.onLine?("ok")
    for _ in 1...2 {q.onLine?("<Idle|MPos:0,0,0>")}
    expect(c.idle && c.framed==page.bounds && q.sent.filter{$0=="G4 P0.02\n"}.count==2,"pause and resume never retransmit G4")
    c.disconnect()
    let stalled=readyForFrame()
    for _ in 1...8 {now+=2;stalled.onLine?("<Run|MPos:0,0,0>");c.pulse()}
    expect(c.phase == .failed && !c.armed && c.origin==nil,"unchanged Run cannot mask a stalled link")
    let lost=readyForFrame()
    c.togglePause();lost.onLine?("<Hold:0|MPos:0,0,0>")
    now+=5;c.pulse()
    expect(c.phase == .failed && !c.isOpen && c.origin==nil && !lost.sent.contains("~"),"loss of status while paused closes and disarms")
}
func penReuseChecks() {
    let c=Controller()
    var page=PagePlan()
    page.append([Pt(30,70),Pt(38,70)])
    func tested()->TrapPort {
        let port=TrapPort()
        c.attach(port,name:"Reuse")
        c.allowManual(true);c.capture(.engineHeader);c.run(.test,plan:page)
        for _ in 0..<c.count {port.onLine?("ok")}
        for _ in 1...2 {port.onLine?("<Idle|MPos:0,0,0>")}
        precondition(c.atOrigin && c.checkedLift && c.idle)
        return port
    }
    let drift=tested()
    c.realign()
    drift.onLine?("<Idle|MPos:0.1,0,0>")
    c.capture(.engineHeader)
    expect(!c.checkedLift && c.reason(.frame,plan:page) != nil,"uncommanded XY drift between A points voids the test")
    let high=tested()
    high.onLine?("<Idle|MPos:0,0,0.01>")
    expect(!c.checkedLift && c.origin==nil,"a change in reported pen height voids registration")
    let wrong=tested()
    c.realign();c.jog("X",0.5)
    wrong.onLine?("ok")
    for _ in 1...2 {
        let n=wrong.sent.count
        spin("position verification requests a fresh sample"){wrong.sent.count>n && wrong.sent.last=="?"}
        wrong.onLine?("<Idle|MPos:1,0,0>")
    }
    expect(c.phase == .failed && !c.checkedLift && !c.isOpen,"jog must end at commanded position")
    let lowered=tested()
    c.run(.frame,plan:page)
    lowered.onLine?("<Run|MPos:0,0,-0.05>")
    expect(c.phase == .failed && !c.checkedLift && lowered.sent.suffix(2)==["!","\u{18}"],"unexpected Z during dry run stops the queue")
    let final=tested()
    c.run(.test,plan:page)
    for _ in 0..<c.count {final.onLine?("ok")}
    for _ in 1...2 {final.onLine?("<Idle|MPos:0,0,-0.05>")}
    expect(c.phase == .failed && !c.checkedLift,"pen test cannot pass at a nearby but lowered Z")
    let previous=tested()
    c.disconnect()
    c.attach(TrapPort(),name:"Reuse");c.allowManual(true);c.capture()
    previous.onLine?("<Idle|MPos:0,0,0>")
    expect(!c.checkedLift && c.reason(.frame,plan:page) != nil,"same device label after reconnect cannot restore prior test")
    _=tested()
    var change=c.profile;change.waitMS+=1
    c.setProfile(change)
    expect(!c.checkedLift && !c.armed && c.origin==nil,"any confirmed profile change invalidates pen verification")
    let alarm=tested()
    c.realign();c.jog("X",1)
    alarm.onLine?("ALARM:1")
    expect(c.phase == .failed && !c.checkedLift && c.origin==nil,"failed XY jog cannot leave a reusable lift check")
}
func travelChecks()throws {
    let c=Controller(),q=TrapPort()
    q.coords="-10,-10,-5"
    q.extraSettings=["$20=1","$22=1","$23=1","$130=210","$131=297","$132=10"]
    c.attach(q,name:"Standard");c.allowManual(true);c.capture()
    let commands=q.sent.count
    c.goToB()
    expect(q.sent.count==commands && c.idle && !c.checkingB,"G53 X200 rejected before travel to B from X-10")
    c.jog("X",10);expect(q.sent.last?.hasPrefix("$J=")==true,"jog exactly to X0 allowed")
    c.stop()
    let z=TrapPort()
    z.coords="-5,-10,-9.8";z.extraSettings=q.extraSettings
    c.attach(z,name:"Boundaries");c.allowManual(true);c.capture()
    c.jog("X",6)
    expect(c.idle && c.atOrigin && !z.sent.contains(where:{$0.hasPrefix("$J=")}),"jog beyond X0 rejected")
    c.run(.test,plan:PagePlan())
    expect(c.idle && !c.checkedLift && !z.sent.contains(where:{$0.hasPrefix("G")}),"Z drop beyond negative limit rejected")
    var page=PagePlan();page.append([Pt(20,20),Pt(185,260)])
    let ordinary=MachineEnvelope(settings:c.limits)
    for kind in [RunKind.frame,.write] {
        let result=try? Motion.build(kind,plan:page,p:.demo,origin:XYZ(x:-10,y:-10,z:-5),envelope:ordinary)
        expect(result==nil,"absolute travel preflight for \(kind.rawValue)")
    }
    c.disconnect()
    let forced=TrapPort()
    forced.coords="0,-10,-5";forced.extraSettings=q.extraSettings;forced.options="VZ"
    c.attach(forced,name:"Forced origin");c.allowManual(true);c.capture();c.goToB()
    forced.onLine?("ok")
    expect(forced.sent.last=="G53 G1 X210 Y-10 F1200\n","Grbl OPT:Z follows positive axis mask in $23")
    c.stop()
    let h=ReferencePair.engineHeader,r=PaperRegistration(refs:h,size:Pt(210,297))
    var narrow=MachineProfile.demo;narrow.maxX=165
    var header=PagePlan();header.append([h.a,h.b])
    let ok=try Motion.build(.frame,plan:header,p:narrow,origin:XYZ(x:-170,y:-10,z:-5),reg:r,envelope:ordinary)
    expect(ok.lines.contains("G53 G1 X-8.964 Y-10 F1200"),"161.036 mm header fits 165 mm travel")
    let turned=PaperRegistration(refs:h,size:Pt(210,297),angle:0.07)
    let out=try? Motion.build(.frame,plan:page,p:.demo,origin:XYZ(x:-200,y:-10,z:-5),reg:turned,envelope:ordinary)
    expect(out==nil,"rotation can move a corner beyond a machine limit")
}
func servoChecks() {
    var p=MachineProfile.demo;p.mode = .servo;p.servoUp=5.0001;p.servoDown=5.0002
    expect(p.validation != nil,"distinct inputs must remain distinct after G-code rounding")
    p.servoUp=120;p.servoDown=160
    let c=Controller(),q=TrapPort();q.extraSettings=["$30=100","$31=0"]
    c.attach(q,name:"PWM");c.setProfile(p);c.allowManual(true);c.capture();c.run(.test,plan:PagePlan())
    expect(!c.armed && c.profileIssue != nil && q.sent.count==4,"out-of-range PWM never reaches controller")
    p.servoUp=10;p.servoDown=10.01;c.setProfile(p);c.allowManual(true)
    expect(!c.armed,"same 8-bit PWM level rejected")
    p.servoUp=0;p.servoDown=80;c.setProfile(p);c.allowManual(true)
    expect(c.armed && c.profileIssue==nil,"distinct PWM within firmware range accepted")
    c.disconnect()
}
func liveSafetyChecks() {
    var clock=100.0
    func connect(_ port:TrapPort,_ profile:MachineProfile = .demo)->Controller {
        let c=Controller(settings:ProfileMemory(),uptime:{clock})
        port.virtual=false
        c.attach(port,name:"/dev/ttys-review")
        clock+=2;c.pulse()
        if c.idle {c.setProfile(profile);c.allowManual(true);c.capture(.engineHeader)}
        return c
    }
    func rejected(_ port:TrapPort,_ title:String) {
        let c=connect(port)
        c.goToB();c.jog("X",0.1);c.run(.test,plan:PagePlan())
        expect(c.phase == .failed && !c.isOpen && !c.armed && c.origin==nil &&
               port.sent.allSatisfy{["?","$I\n","$$\n"].contains($0)},title)
    }
    for key in [13,20,22,32,130,131,132] {
        let port=TrapPort();port.skipSettings=[key]
        rejected(port,"missing $\(key) blocks every motion before arming")
    }
    let partial=TrapPort();partial.coords="-5,-5,-5";partial.skipSettings=[20,22]
    rejected(partial,"lost limit flags cannot authorize a move to positive X")
    for raw in [["$20=bad","$22=bad"],["$13=2"],["$13=0","$13=1"],["$130=0"],["$132=nan"],["$22=1","$20=1","$22=0"]] {
        let port=TrapPort();port.extraSettings=raw
        rejected(port,"reject damaged or conflicting settings \(raw)")
    }
    let wrong=TrapPort();wrong.version="1.10h";rejected(wrong,"1.10 is not a Grbl 1.1 minor release")
    let missing=TrapPort();missing.sendOptions=false;rejected(missing,"missing build options cannot guess origin mode")
    let garbled=TrapPort();garbled.overrideReading="|Ov:100,100,"
    rejected(garbled,"malformed override status fails closed")
    let fixed=TrapPort();fixed.options="";fixed.overrideReading=""
    let z=connect(fixed)
    z.run(.test,plan:PagePlan());fixed.onLine?("ok")
    expect(z.armed && fixed.sent.last=="G53 G1 Z0 F300\n","ordinary Grbl 1.1h Z pen need not advertise PWM or Ov")
    z.stop();fixed.onFailure?("lost")
    var p=MachineProfile.demo;p.mode = .servo;p.servoUp=700;p.servoDown=900
    for (flags,ov) in [("N","|Ov:100,100,100"),("V",""),("V","|Ov:100,100,150")] {
        let port=TrapPort();port.options=flags;port.overrideReading=ov;let c=connect(port,p)
        c.run(.test,plan:PagePlan())
        expect(c.idle && !c.armed && port.sent.count==4 && c.profileIssue != nil,"servo interlock \(flags) \(ov)")
        c.disconnect()
    }
    let pwm=TrapPort();pwm.options="V";pwm.overrideReading=""
    let servo=connect(pwm,p)
    pwm.onLine?("<Idle|MPos:0,0,0|Ov:100,100,100>")
    pwm.onLine?("<Idle|MPos:0,0,0>")
    servo.allowManual(true);servo.capture();servo.run(.test,plan:PagePlan())
    pwm.onLine?("ok")
    expect(servo.armed && pwm.sent.last=="M3 S700\n","delayed Ov confirms variable spindle and survives omitted intermediate Ov")
    pwm.onLine?("<Run|MPos:0,0,0|Ov:100,100,150>")
    expect(servo.phase == .stopping && !servo.armed && pwm.sent.suffix(2)==["!","\u{18}"],"spindle override during servo job aborts")
    pwm.onFailure?("lost")
    for outcome in ["Idle","Alarm","timeout","lost","write failed","only reset failed"] {
        let port=TrapPort(),c=connect(port)
        c.run(.test,plan:PagePlan())
        if outcome=="write failed" {port.failStopping=["!","\u{18}"]}
        if outcome=="only reset failed" {port.failStopping=["\u{18}"]}
        c.stop()
        let n=port.sent.count
        expect(port.sent.suffix(2)==["!","\u{18}"] && !c.armed && c.origin==nil && c.runKind==nil,"clear job and request hold/reset for \(outcome)")
        if port.failStopping.isEmpty {
            c.stop();c.togglePause()
            port.onLine?("ok");port.onLine?("<Idle|MPos:0,0,0>");port.onLine?("<Idle|MPos:0,0,0>")
            expect(port.sent.count==n && c.phase == .stopping,"stale Idle/ok cannot confirm reset or dispatch a line")
            if outcome=="timeout" {clock+=5;c.pulse()}
            else if outcome=="lost" {port.onFailure?("unplugged")}
            else {
                port.onLine?("Grbl 1.1h ['$' for help]")
                port.onLine?("<Idle>");port.onLine?("<Idle>")
                port.onLine?("<\(outcome)|MPos:0.5,0,0>")
                port.onLine?("<\(outcome)|MPos:0,0,0>")
                expect(c.phase == .stopping,"malformed or changing positions cannot confirm stop")
                clock+=0.5;c.pulse()
                port.onLine?("<\(outcome)|MPos:0,0,0>")
            }
        }
        expect(c.phase == .failed && !c.isOpen && !c.armed && c.origin==nil &&
               port.sent.dropFirst(n).allSatisfy{$0=="?"},"stop cannot send motion, unlock or reconnect after \(outcome)")
        let confirmed=outcome=="Idle" || outcome=="Alarm"
        expect(confirmed ? c.message.contains("复位及 "+outcome):c.message.contains("未确认实机停稳"),"honest stop outcome for \(outcome)")
    }
}
func profileChecks() {
    let memory=ProfileMemory()
    var now=100.0
    let a="/dev/cu.usbserial-Test",b="/dev/cu.usbserial-test"
    func fresh()->Controller {Controller(settings:memory,uptime:{now})}
    func attach(_ c:Controller,_ path:String,virtual:Bool=false) {
        let q=TrapPort();q.virtual=virtual;c.attach(q,name:path)
        now+=2;c.pulse()
        expect(c.idle && !c.armed && c.origin==nil && !c.checkedLift,"fresh session for \(path)")
    }
    let c=fresh()
    attach(c,a)
    var first=MachineProfile.demo;first.zDrop = -1.25
    c.setProfile(first)
    expect(memory.values.isEmpty,"edits alone do not persist")
    c.allowManual(true);c.capture()
    expect(memory.values.count==1 && c.atOrigin,"only a confirmed profile is persisted")
    attach(c,a,virtual:true)
    expect(c.profile == .demo,"simulator does not inherit hardware settings")
    c.setProfile(.demo);c.allowManual(true)
    attach(c,b)
    expect(c.profile.mode == .unset,"exact path distinguishes different devices")
    var second=MachineProfile.demo;second.invertY=false
    c.setProfile(second);c.allowManual(true)
    c.disconnect()
    let reopened=fresh()
    expect(reopened.phase == .offline && !reopened.isOpen && !reopened.armed && reopened.origin==nil,"no launch-time connection or origin")
    attach(reopened,a)
    expect(reopened.profile==first,"profile restored after restart without permission to move")
    attach(reopened,b)
    expect(reopened.profile==second,"second profile remains independent")
    attach(reopened,"/dev/ttys999")
    reopened.setProfile(.demo);reopened.allowManual(true)
    expect(memory.values.count==2,"PTY settings are never saved")
    reopened.disconnect()
}
// Drive the jog protocol one solicited response at a time. This is a RAM
// transport including the non-virtual controller path. No device is opened.
private func rapidJogChecks() {
    var now=100.0
    let c=Controller(uptime:{now})
    func open(_ virtual:Bool=true,_ extra:[String]=[])->TrapPort {
        if c.phase.busy {c.stop()}
        if c.phase == .stopping {now+=5;c.pulse()}
        c.disconnect()
        let q=TrapPort();q.virtual=virtual;q.extraSettings=extra
        c.attach(q,name:"Memory");if !virtual {now+=2;c.pulse()}
        c.setProfile(.demo);c.allowManual(true)
        precondition(c.armed && c.idle)
        return q
    }
    func waitSample(_ q:TrapPort,_ before:Int,_ text:String) {
        spin(text,1.0){q.sent.count>before && q.sent.last=="?"}
    }
    func pair(_ q:TrapPort,_ point:String) {
        for _ in 0..<2 {
            let before=q.sent.count
            waitSample(q,before,"new independent status request")
            q.onLine?("<Idle|MPos:\(point)>")
        }
    }
    var q=open()
    c.jog("X",0.1)
    let before=q.sent.count
    for _ in 1...10 {c.jog("X",-0.1)}
    q.onLine?("<Idle|MPos:0,0,0>");now+=0.25;c.pulse()
    expect(c.phase == .send && before==q.sent.count,"no jog repeats or extra probes awaiting ok")
    q.onLine?("ok")
    q.onLine?("<Idle|MPos:0.1,0,0>")
    q.onLine?("<Idle|MPos:0.1,0,0>")
    expect(c.phase == .finish,"unsolicited Idle pair after ok cannot re-arm")
    waitSample(q,before,"first requested jog report")
    let n=q.sent.count
    q.onLine?("<Idle|MPos:0.1,0,0>");q.onLine?("<Idle|MPos:0.1,0,0>")
    expect(c.phase == .finish && q.sent.count==n,"duplicate in same read cannot complete a jog")
    waitSample(q,n,"second requested jog report")
    q.onLine?("<Idle|MPos:0.1,0,0>")
    expect(c.idle && c.lastOK == .jog && q.sent.filter{$0.hasPrefix("$J=")}.count==1 &&
           c.log.last?.contains("确认停稳")==true,"one jog and timing log after independent confirmations")
    q=open()
    now+=1;c.pulse() // A ready-state heartbeat is still on its way.
    c.jog("X",0.1);q.onLine?("ok")
    let pending=q.sent.count
    RunLoop.main.run(until:Date().addingTimeInterval(0.01))
    expect(q.sent.count==pending && !c.idle,"new check waits for pre-jog status to drain")
    q.onLine?("<Idle|MPos:0,0,0>")
    pair(q,"0.1,0,0")
    expect(c.idle && c.position?.x==0.1,"late old position did not count as the first new sample")

    q=open();c.jog("Y",0.1);q.onLine?("ok")
    waitSample(q,q.sent.count,"initial Y request")
    q.onLine?("<Idle|MPos:0,0.1,0>")
    waitSample(q,q.sent.count,"lost second Y reply")
    let missing=q.sent.count
    now+=0.21;c.pulse()
    expect(q.sent.count==missing,"no probes piled on top of an outstanding reply")
    now+=0.3;c.pulse()
    expect(q.sent.count==missing+1 && q.sent.last=="?","lost reply retried by heartbeat")
    q.onLine?("<Idle|MPos:0,0.1,0>")
    expect(!c.idle,"a retry discards the earlier half of a pair")
    waitSample(q,q.sent.count,"fresh second sample after retry")
    q.onLine?("<Idle|MPos:0,0.1,0>")
    expect(c.idle,"recovers after a lost status")
    q=open();c.jog("X",0.05);q.onLine?("ok");pair(q,"0,0,0")
    expect(c.phase == .failed,"a missing 0.05 mm movement cannot pass the old 0.08 mm tolerance")
    q=open();c.jog("Y",0.1);q.onLine?("ok");q.onLine?("<Jog|MPos:0.01,0.05,0>")
    expect(c.phase == .failed && !c.armed,"unexpected cross-axis displacement fails immediately")
    q=open();c.jog("X",0.1);q.onLine?("<Jog|MPos:0.02,0,-0.005>")
    expect(c.phase == .failed,"XY step detects pen height change before the first lift test")
    q=open();c.jog("X",1);q.onLine?("ok")
    for i in 0..<10 {
        now+=2;q.onLine?("<Jog|MPos:\(i%2==0 ? "0.1":"0.2"),0,0>");c.pulse()
    }
    expect(c.phase == .failed,"oscillating position is not unbounded forward progress")
    q=open();c.jog("X",0.1);q.onLine?("ok");c.stop()
    let previous=q.sent
    let replacement=open()
    RunLoop.main.run(until:Date().addingTimeInterval(0.06))
    expect(q.sent==previous && replacement.sent.count==4 && c.idle,"cancelled callback cannot touch replacement port")
    q=open();c.jog("X",0.1);q.onLine?("ok");c.togglePause()
    q.onLine?("<Hold:0|MPos:0.1,0,0>")
    let held=q.sent
    RunLoop.main.run(until:Date().addingTimeInterval(0.02))
    expect(c.phase == .hold && q.sent==held,"pending completion poll suppressed on hold")
    c.togglePause();q.onLine?("<Idle|MPos:0.1,0,0>")
    pair(q,"0.1,0,0")
    expect(c.idle && q.sent.filter{$0.hasPrefix("$J=")}.count==1,"resume requests two new samples and never repeats the jog")
    q=open(false)
    expect(c.xyJogRates(for:1)==[400],"no opt-in speedup if device limits are unavailable")
    c.jog("X",1,xyRate:800)
    expect(c.idle && q.sent.count==4,"higher speed rejected when firmware limits are absent")
    let info=["$100=80.000","$101=80.000","$110=1600","$111=900","$120=100.000","$121=300.000"]
    q=open(false,info)
    expect(c.xyJogRates(for:1)==[400,800] && c.xyJogRates(for:0.5)==[400],"coarse menu respects slower axis and fine step")
    c.jog("X",1,xyRate:1200);c.jog("Y",0.1,xyRate:800);c.jog("Z",1,xyRate:800)
    expect(c.idle && q.sent.count==4,"unsafe speed on slower axis, small jog or Z is blocked")
    var profile=MachineProfile.demo;profile.travelFeed=700
    c.setProfile(profile);c.allowManual(true)
    expect(c.xyJogRates(for:10)==[400],"confirmed profile also limits high speed")
    c.setProfile(.demo);c.allowManual(true)
    c.nudgePaper(Pt(1,0),xyRate:800)
    expect(q.sent.last=="$J=G91 G21 X1 F800\n","coarse speed changes only the explicitly requested jog")
    q.onLine?("ok")
    let ackCount=q.sent.count
    RunLoop.main.run(until:Date().addingTimeInterval(0.10))
    expect(q.sent.count==ackCount && !c.idle,"uses firmware acceleration without assuming completion")
    pair(q,"1,0,0")
    c.jog("Y",-0.1)
    expect(q.sent.last=="$J=G91 G21 Y-0.100 F400\n","fine jog defaults back to 400")
    q.onLine?("ok");pair(q,"1,-0.1,0")
    c.jog("Z",-0.1)
    expect(q.sent.last=="$J=G91 G21 Z-0.100 F100\n","Z speed remains 100")
    q.onLine?("ok");pair(q,"1,-0.1,-0.1")
    expect(c.idle && !q.sent.contains(where:{$0.range(of:#"^\$[0-9]+="#,options:.regularExpression) != nil}),"rate selection never changes firmware settings")
    c.disconnect()
}

@main struct Checks {
static func main()throws {
    let args=CommandLine.arguments
    let c=Controller()
    if args.count>1 {
        guard args[1].hasPrefix("/dev/ttys"),isatty(STDIN_FILENO)==0 else {exit(2)}
        c.attach(SerialPort(args[1]),name:"test-pty")
    } else {c.connect(path:nil,baud:115200)}
    spin("handshake + recorded machine position",12){c.idle || c.phase == .failed}
    print(c.message,c.log)
    expect(c.idle && c.position==XYZ.zero,"GRBL idle")
    c.setProfile(.demo);c.allowManual(true)
    if args.count==3 && args[2]=="--stop" {
        c.capture();c.run(.test,plan:PagePlan());c.stop()
        expect(c.phase == .stopping && !c.armed && c.origin==nil,"PTY stop clears queue before reset")
        spin("PTY reset and stable position",7){c.phase == .failed}
        expect(!c.isOpen && c.message.contains("复位及 Alarm"),"PTY alarm confirmation never unlocks the controller")
        return
    }
    c.jog("X",0.1)
    spin("jog"){c.idle && c.lastOK == .jog}
    c.capture()
    expect(c.atOrigin && c.origin?.x==0.1,"no G92 / measured origin")
    let s=Typesetter.make(Manuscript(text:"试写第一行。A12\n回到起点。")).pages[0]
    expect(c.reason(.write,plan:s) != nil,"requires lift")
    c.run(.test,plan:s)
    spin("pen cycle"){c.idle && c.checkedLift}
    expect(c.reason(.write,plan:s) != nil,"requires frame")
    c.run(.frame,plan:s)
    spin("frame without contact"){c.idle && c.framed==s.bounds}
    c.run(.write,plan:s)
    c.togglePause()
    spin("hold confirmation"){c.phase == .hold}
    let n=c.acknowledged
    RunLoop.current.run(until:Date().addingTimeInterval(0.12))
    expect(c.acknowledged<=n+1,"no extra sending while paused")
    c.togglePause()
    spin("resume and drain",10){c.idle && c.lastOK == .write}
    expect(c.position==c.origin && c.framed==nil,"return + recheck required for next sheet")
    c.disconnect()
    if args.count>1 {return}
    let q=TrapPort();c.attach(q,name:"Test")
    expect(q.sent==["?","$I\n","$$\n","?"],"no motor commands on connect")
    c.allowManual(true);c.capture();c.run(.test,plan:s)
    let total=c.count
    for _ in 0..<total {q.onLine?("ok")}
    expect(c.phase == .finish && !c.checkedLift,"ok does not indicate completion")
    q.onLine?("<Run|MPos:0,0,0>")
    q.onLine?("<Idle|MPos:0,0,0>")
    expect(c.phase == .finish,"one Idle not enough")
    q.onLine?("<Idle|MPos:0,0,0>")
    expect(c.idle && c.checkedLift,"drained after second idle")
    c.run(.frame,plan:s)
    q.onLine?("error:20")
    expect(c.phase == .failed && !c.isOpen && c.origin==nil && q.sent.suffix(2)==["!","\u{18}"],"error aborts + clears")
    for event in ["ALARM:1","Grbl 1.1h ['$' for help]","disconnect","stop","timeout","<Idle|MPos:nan,2,3>"] {
        let port=TrapPort();c.attach(port,name:"Recovery",timeoutSeconds:0.005)
        c.allowManual(true);c.capture();c.run(.test,plan:s)
        if event=="disconnect"{port.onFailure?("offline")}
        else if event=="stop"{c.stop()}
        else if event=="timeout"{RunLoop.current.run(until:Date().addingTimeInterval(0.02));c.pulse()}
        else {port.onLine?(event)}
        expect(c.phase == .failed && !c.isOpen && c.origin==nil,"stop on \(event)")
    }
    let inch=TrapPort();inch.inch=true;inch.asWPOS=true;c.attach(inch,name:"Offsets")
    expect(c.position?.near(XYZ(x:50.8,y:76.2,z:50.8))==true,"WCO plus WPos converted from inches")
    c.disconnect()
    let bad=TrapPort();bad.laser=true;c.attach(bad,name:"Laser")
    expect(c.phase == .failed && !c.isOpen,"laser mode locked")
    let v=TrapPort();v.version="0.9";c.attach(v,name:"Legacy")
    expect(c.phase == .failed && !c.isOpen,"legacy firmware locked")
    let p=MachineProfile.demo
    var small=p;small.maxY=7
    expect(small.blockReason(s) != nil,"travel limit")
    var swap=p;swap.swap=true
    expect(swap.map(Pt(2,3)) == Pt(3,-2),"machine axis permutation")
    var servo=p;servo.mode = .servo;servo.servoUp=5;servo.servoDown=10
    let test=try Motion.build(.test,plan:s,p:servo,origin:.zero)
    expect(test.lines.filter{$0.hasPrefix("M3")}==["M3 S5","M3 S10","M3 S5"],"servo exact sequence")
    expect(Motion.jog(axis:"Z",delta:3)==nil,"unsafe jog rejected")
    progressChecks();rapidJogChecks();penReuseChecks();try travelChecks();servoChecks();profileChecks();liveSafetyChecks()
    print("Device suite complete.")
}}
