import Foundation
import Darwin

// Real-device UI gates, exercised via a deterministic in-memory GRBL link.
// No AppKit application, serial device, or saved machine profile is needed.
private final class SheetPort:PlotPort {
    let virtual=false
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    var sent=[String]()
    var replyAt:String?
    func start()throws {}
    func close(){}
    func send(_ s:String)throws {
        sent.append(s)
        switch s {
        case "?" where sent.count<=4:onLine?("<Idle|MPos:0,0,0>")
        case "?":if let replyAt {onLine?("<Idle|MPos:\(replyAt)>")}
        case "$I\n":onLine?("[VER:1.1h.fixture]");onLine?("[OPT:,15,128]");onLine?("ok")
        case "$$\n":
            ["$13=0","$20=0","$22=0","$32=0","$130=210","$131=297","$132=10","ok"].forEach{onLine?($0)}
        default:break
        }
    }
    func finish(_ c:Controller,_ coordinates:String="0,0,0") {
        let jogging=c.runKind == .jog
        if jogging {replyAt=coordinates}
        defer {replyAt=nil}
        for _ in 0..<c.count {onLine?("ok")}
        if jogging {AlignChecks.wait(c)}
        else {for _ in 1...2 {onLine?("<Idle|MPos:\(coordinates)>")}}
    }
}

@main struct AlignChecks {
    static func yes(_ condition:Bool,_ message:String) {
        guard condition else {print("FAIL",message);exit(1)}
        print("PASS",message)
    }
    static func wait(_ c:Controller) {
        let end=Date().addingTimeInterval(5)
        while !c.idle && c.phase != .failed && Date()<end {RunLoop.current.run(until:Date().addingTimeInterval(0.01))}
        yes(c.idle,"idle \(c.lastOK?.rawValue ?? "demo")")
    }
    static func reviewSequence() {
        var now=10.0
        let c=Controller(uptime:{now}),port=SheetPort()
        c.attach(port,name:"/dev/ttys-review");now+=2;c.pulse()
        c.setProfile(.demo);c.allowManual(true)
        var screen=SheetReview()
        screen.begin(c)
        c.capture(.engineHeader)
        var sheet=PagePlan()
        sheet.append([Pt(35,60),Pt(38,61)])
        yes(!c.simulated && c.atOrigin && !screen.mayFrame(c) && c.reason(.frame,plan:sheet) != nil,"first paper must test the pen")
        c.run(.test,plan:sheet);port.finish(c)
        let tests=port.sent.filter{$0=="G4 P0.3\n"}.count
        yes(tests==1 && c.checkedLift && !screen.mayFrame(c),"one deliberate test, then human confirmation")
        screen.pen=true
        yes(screen.mayFrame(c) && !screen.mayWrite(c),"human pen confirmation cannot skip the frame")
        c.run(.frame,plan:sheet);port.finish(c)
        yes(!screen.mayWrite(c) && c.framed==sheet.bounds,"real frame needs a fresh acknowledgement")
        screen.frame=true
        yes(screen.mayWrite(c) && c.reason(.write,plan:sheet)==nil,"first paper ready")
        c.run(.write,plan:sheet);port.finish(c)
        yes(c.lastOK == .write && !screen.mayWrite(c) && c.atOrigin,"complete returns to A and consumes frame")
        let firstCount=port.sent.count
        screen.begin(c)
        yes(c.lastOK==nil && c.checkedLift && !screen.pen && !screen.frame && !screen.mayFrame(c),"reopen same sheet clears old completion and shows both checks")
        yes(firstCount==port.sent.count,"reopening never sends a command")
        screen.pen=true
        c.run(.frame,plan:sheet);port.finish(c)
        yes(c.framed==sheet.bounds && c.lastOK == .frame,"reopened sheet can frame again")
        screen.begin(c)
        yes(c.framed==nil && c.lastOK==nil && c.checkedLift && !screen.mayWrite(c),"discard an unconsumed old frame when changing sheets")
        c.realign();screen.begin(c)
        c.jog("X",0.5);port.finish(c,"0.5,0,0")
        c.jog("Y",-1);port.finish(c,"0.5,-1,0")
        c.capture(.engineHeader)
        yes(c.checkedLift && c.atOrigin && !screen.mayFrame(c) && !screen.mayWrite(c),"XY-only realignment preserves test, never human checks")
        screen.pen=true
        yes(screen.mayFrame(c) && c.reason(.frame,plan:sheet)==nil,"next sheet may frame after confirmation")
        let beforeFrame=port.sent.count
        c.run(.frame,plan:sheet);port.finish(c,"0.5,-1,0")
        yes(!port.sent.dropFirst(beforeFrame).contains(where:{$0.contains(" Z") || $0.hasPrefix("M3")}),"no pen commands during dry run")
        screen.frame=true
        yes(screen.mayWrite(c),"second paper ready")
        c.run(.write,plan:sheet);port.finish(c,"0.5,-1,0")
        yes(c.lastOK == .write && port.sent.filter{$0=="G4 P0.3\n"}.count==1,"two papers have exactly one deliberate test")
        c.realign();c.jog("Z",0.1);port.finish(c,"0.5,-1,0.1")
        c.jog("Z",-0.1);port.finish(c,"0.5,-1,0")
        c.capture()
        yes(!c.checkedLift && c.reason(.frame,plan:sheet) != nil,"even returning Z to same height requires a new test")
        c.disconnect()
    }
    static func main()throws {
        reviewSequence()
        let refs=ReferencePair.engineHeader
        let a=XYZ(x:12,y:20,z:1)
        let s=Pt(210,297)
        let r=PaperRegistration(refs:refs,size:s)
        var draft=DeviceDraft(MachineProfile.demo)
        draft.zDrop="−0,90"
        let verified=try draft.result([130:210,131:297,132:10])
        yes(verified.zDrop == -0.9,"signed comma decimal accepted")
        for invalid in ["", "-", "0","NaN","99","-999999","inf"] {
            draft.zDrop=invalid
            yes((try? draft.result([:]))==nil,"bad input rejected: \(invalid)")
        }
        draft=DeviceDraft(MachineProfile.demo);draft.measuredY="0"
        yes((try? draft.result([:]))==nil,"invalid scale rejected")
        draft=DeviceDraft(MachineProfile.demo);draft.measuredX="99.2";draft.measuredY="100.8"
        let p=try draft.result([:])
        yes(abs(p.scaleX-100/99.2)<0.000001 && abs(p.scaleY-100/100.8)<0.000001,"100 mm calibration")
        var variants=0
        for swap in [false,true] {
            for x in [false,true] {
                for y in [false,true] {
                    var profile=p;profile.swap=swap;profile.invertX=x;profile.invertY=y
                    profile.maxX=400;profile.maxY=400
                    for angle in [-4.0,-0.38,0,2.0,4.0] {
                        for k in [0.95,1,1.03] {
                            let expected=PaperRegistration(refs:refs,size:s,angle:angle*Double.pi/180,scale:k,twoPoints:true)
                            let q=profile.map(expected.project(refs.b))
                            let b=XYZ(x:a.x+q.x,y:a.y+q.y,z:a.z)
                            let corrected=try r.corrected(from:a,to:b,profile:profile,scaleContent:true)
                            guard abs(corrected.angleDegrees-angle)<0.000001,abs(corrected.scale-k)<0.000001,
                                  corrected.project(refs.a) == .zero,profile.map(corrected.project(refs.b)).dist(q)<0.000001 else{exit(2)}
                            let rotation=try r.corrected(from:a,to:b,profile:profile,scaleContent:false)
                            guard abs(rotation.angleDegrees-angle)<0.000001,rotation.scale==1 else{exit(3)}
                            variants+=1
                        }
                    }
                }
            }
        }
        yes(variants==120,"angle, scale and axis map combinations")
        for b in [XYZ(x:100,y:17,z:1),XYZ(x:173,y:50,z:1),XYZ(x:173,y:20,z:2)] {
            yes((try? r.corrected(from:a,to:b,profile:.demo,scaleContent:true))==nil,"invalid endpoint rejected")
        }
        var plan=PagePlan()
        plan.append([Pt(30,71),Pt(105,71),Pt(105,145)])
        let pilot=try Motion.build(.frame,plan:plan,p:.demo,origin:a,reg:r)
        yes(pilot.lines.contains("G53 G1 X17.531 Y-31.823 F1200"),"paper coordinates offset from header")
        yes(pilot.lines.dropLast().last=="G53 G1 X12 Y20 F1200","return exactly to A")
        yes(!pilot.lines.contains(where:{$0.contains(" Z") || $0.contains("M3")}),"boundary check with no pen actuation")
        let c=Controller();c.connect(path:nil,baud:115200);wait(c)
        c.allowManual(true);c.capture(refs,size:s)
        c.goToB();wait(c)
        yes(c.checkingB && c.position?.x==161.036,"arrived at B")
        c.nudgePaper(Pt(0,1));wait(c)
        yes(c.position?.y == -1,"paper-relative downward nudge")
        c.jog("Z",0.5)
        yes(c.idle && c.position?.z==0,"Z locked during second reference")
        c.acceptB(scaleContent:false);wait(c)
        yes(c.atOrigin && c.registration.twoPoints && !c.checkingB && abs(c.registration.angleDegrees-0.3558)<0.001,"angle corrected, A restored")
        c.run(.test,plan:plan);wait(c)
        c.run(.frame,plan:plan);wait(c)
        c.run(.write,plan:plan);wait(c)
        yes(c.lastOK == .write && c.atOrigin && c.framed==nil && c.registration.twoPoints,"completed and A reusable")
        c.forgetBounds()
        yes(c.origin != nil && c.checkedLift && c.reason(.write,plan:plan) != nil,"next sheet rechecks frame")
        c.disconnect()
        yes(c.origin==nil && !c.armed && !c.checkedLift,"disconnect clears registration")
    }
}
