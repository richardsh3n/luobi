import AppKit
import SwiftUI

// DeviceView enumerates ports on appearance. Expose an empty list, and fail
// immediately if anything attempts a physical connection. The test script
// deliberately excludes the complete production SerialPort implementation.
final class SerialPort:PlotPort {
    let virtual=false
    var onLine:((String)->Void)?
    var onFailure:((String)->Void)?
    static func devices()->[String] {[]}
    init(_ path:String,baud:Int) {fatalError("Physical connection forbidden")}
    func start()throws {fatalError()}
    func send(_ bytes:String)throws {fatalError()}
    func close() {fatalError()}
}

// A virtual BtWriter with no physical X/Y limit switches, reporting Pn:XY.
// No board identifier or settings from the user's machine are consumed.
private final class VirtualWriter:PlotPort {
    let virtual=true
    var matchesJinqian=false
    var holdNextAck=false
    private(set) var ackHeld=false
    func releaseAck() {
        guard ackHeld else{return}
        ackHeld=false;onLine?("ok")
    }
    private let demo=DemoPort()
    var position:XYZ {demo.position}
    private(set) var motion=[String]()
    private(set) var queries=[Int]()
    var onFailure:((String)->Void)? {
        get {demo.onFailure}
        set {demo.onFailure=newValue}
    }
    var onLine:((String)->Void)?
    func start()throws {
        demo.onLine={ [weak self] line in
            guard let self else{return}
            if holdNextAck && line=="ok" {holdNextAck=false;ackHeld=true;return}
            if line.hasPrefix("[VER:") {
                onLine?("[VER:1.3a.20221114:]")
            } else if line.hasPrefix("[OPT:") {
                onLine?("[OPT:MPHB]")
                onLine?("[MSG:Mode=BT:Name=BtWriter(00:00:00:00:00:00):Status=Not connected]")
            } else if line.hasPrefix("$13=") {
                if matchesJinqian {onLine?("$3=7");onLine?("$10=1")}
                for value in ["$5=1","$21=0","$100=80","$101=80","$102=100","$110=5000","$111=5000","$112=8000","$120=3000","$121=3000","$122=8000",line] {
                    onLine?(value)
                }
            } else if matchesJinqian && line.hasPrefix("$23=") {
                onLine?("$23=7")
            } else if ["$130=","$131=","$132="].contains(where:line.hasPrefix) {
                onLine?(String(line.prefix(5))+"300.000")
            } else if line.hasPrefix("<") {
                onLine?(line.replacingOccurrences(of:"|FS:",with:"|Pn:XY|FS:"))
            } else {onLine?(line)}
        }
        try demo.start()
    }
    func close(){demo.close()}
    func send(_ bytes:String)throws {
        let line=bytes.trimmingCharacters(in:.whitespacesAndNewlines)
        if line=="?" {queries.append(motion.count)}
        if !["?","$I","$$"].contains(line) {motion.append(line)}
        try demo.send(bytes)
    }
}

@main struct WriterPanelJogChecks {
    @MainActor static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance=NSAppearance(named:.aqua)
        setbuf(stdout,nil)
        Task { @MainActor in await run();exit(0) }
        app.run()
    }

    @MainActor static func run() async {
        let suite="VirtualWriter-"+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        let c=Controller(settings:defaults)
        let simulator=VirtualWriter()
        var count=0
        func check(_ condition:Bool,_ label:String,line:Int=#line) {
            if !condition {
                print("FAIL",line,label,c.phase.rawValue,c.message,c.log.suffix(15))
                exit(2)
            }
            count+=1
            print("PASS",label)
        }
        func wait(_ seconds:Double) async {
            try? await Task.sleep(nanoseconds:UInt64(seconds*1e9))
        }
        func ready() async {
            for _ in 0..<200 where !c.idle && c.phase != .failed {await wait(0.02)}
            check(c.idle && c.simulated && c.isBtWriter && c.needsXYConfirmation,"isolated BtWriter ready")
            await wait(0.12)
        }
        let setupBoard=VirtualWriter()
        setupBoard.matchesJinqian=true
        c.attach(setupBoard,name:suite)
        await ready()
        c.setProfile(MachineProfile())
        check(!c.armed && !c.xyOnly && c.profile.mode == .unset,"no assumed pen mode")
        var page=Manuscript()
        page.reference = .engineHeader
        page.style.choose(.a4)
        var closeCount=0
        let view=DeviceView(controller:c,page:page,plan:PagePlan(),background:nil,pageName:"仅 XY 点动检查",isSample:true,onClose:{closeCount+=1})
        let w=NSWindow(contentRect:.init(x:-7400,y:-6700,width:940,height:650),styleMask:.borderless,backing:.buffered,defer:false)
        w.alphaValue=0;w.isReleasedWhenClosed=false;w.backgroundColor = .white
        var host=NSHostingView(rootView:view)
        host.safeAreaRegions=[];host.sizingOptions=[]
        host.frame=NSRect(x:0,y:0,width:940,height:650)
        w.contentView=host
        w.orderBack(nil)
        defer {w.orderOut(nil);c.disconnect()}
        await wait(0.42)
        func shot(_ name:String) {
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else {fatalError("Cannot capture panel")}
            host.cacheDisplay(in:host.bounds,to:rep)
            let data=rep.representation(using:.png,properties:[:])!
            let url=URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(name+".png")
            do {try data.write(to:url,options:.atomic)} catch {fatalError(error.localizedDescription)}
            print("SHOT",url.path)
        }
        func arrows(_ v:NSView)->[NSButton] {
            var result=[NSButton]()
            if let b=v as? NSButton,b.identifier?.rawValue.hasPrefix("Luobi.jog.")==true {result.append(b)}
            return result+v.subviews.flatMap(arrows)
        }
        func event(_ type:NSEvent.EventType,_ p:NSPoint) {
            let e=NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                     windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
            w.sendEvent(e)
        }
        // Coordinates are points from the top-left of this 940 × 650 window.
        // No CGEvent posting, desktop automation or input outside it.
        func click(_ x:Double,_ y:Double) async {
            let p=NSPoint(x:x,y:650-y)
            event(.leftMouseDown,p)
            await wait(0.035)
            event(.leftMouseUp,p)
            await wait(0.12)
        }
        func tapRight(_ distance:Double,_ speed:Int=400,using board:VirtualWriter?=nil) async {
            let writer=board ?? simulator
            guard let b=arrows(host).first(where:{$0.identifier?.rawValue=="Luobi.jog.right"}) else {
                fatalError("Missing X control")
            }
            let point=b.convert(.init(x:b.bounds.midX,y:b.bounds.midY),to:nil)
            let before=writer.motion.count
            let x=writer.position.x
            event(.leftMouseDown,point)
            check(writer.motion.count==before+1 && writer.motion.last=="$J=G91 G21 X\(fixed(distance)) F\(speed)",
                  "one immediate X step at \(speed) for \(distance) mm")
            event(.leftMouseUp,point)
            await ready()
            check(writer.motion.count==before+1 && abs(writer.position.x-x-distance)<0.001 &&
                  writer.position.z==0 && c.xyOnly != c.armed,"no extra motion or Z displacement")
        }
        func tapDown(_ distance:Double,using board:VirtualWriter) async {
            guard let b=arrows(host).first(where:{$0.identifier?.rawValue=="Luobi.jog.down"}) else {
                fatalError("Missing Y control")
            }
            let point=b.convert(.init(x:b.bounds.midX,y:b.bounds.midY),to:nil)
            let before=board.motion.count, position=board.position
            event(.leftMouseDown,point)
            check(board.motion.last=="$J=G91 G21 Y\(fixed(distance)) F5000","one immediate Y step with the selected sign")
            event(.leftMouseUp,point)
            await ready()
            check(board.motion.count==before+1 && abs(board.position.y-position.y-distance)<0.001 &&
                  board.position.x==position.x && board.position.z==position.z,"Y step does not also change X or Z")
        }

        check(c.canRaiseForSetup && c.position==XYZ.zero && !c.armed,"verified board at Z0 permits a separate setup lift")
        await click(714,101)
        await click(844,101);await click(845,153)
        shot("00a-lift-entry")
        await click(714,101)
        shot("00b-lift-dialog")
        let upperY=371.0,personY=397.0,switchesY=423.0,confirmY=464.0
        await click(624,confirmY);await click(905,33);await click(765,543)
        check(setupBoard.motion.isEmpty && closeCount==0 && !c.armed,"unchecked lift blocks background controls and cannot move")
        await click(262,upperY);await click(262,personY);await click(624,confirmY)
        check(setupBoard.motion.isEmpty && c.canRaiseForSetup,"independent switch check required before a setup lift")
        await click(527,confirmY);await click(714,101)
        await click(262,switchesY);await click(624,confirmY)
        check(setupBoard.motion.isEmpty && c.canRaiseForSetup,"cancelling clears previously checked lift permission")
        await click(262,upperY);await click(262,personY)
        shot("00c-lift-ready")
        setupBoard.holdNextAck=true
        await click(624,confirmY)
        check(setupBoard.ackHeld && c.phase.busy && c.runKind == .setupLift && !c.armed && !c.xyOnly,
              "lift can start without prior clearance of the pen for XY")
        shot("00d-lift-active")
        await click(714,101);await click(765,543);await click(905,33)
        check(setupBoard.motion.count==1 && !c.armed && closeCount==0,"no repeat or closure while raising")
        setupBoard.releaseAck();await ready()
        let setupMoves=setupBoard.motion
        check(setupMoves==["G21 G90 G94","G53 G1 Z-0.500 F300","G4 P0.02"] &&
              c.position==XYZ(x:0,y:0,z:-0.5) && c.lastOK == .setupLift && !c.canRaiseForSetup &&
              !c.armed && !c.xyOnly && !c.checkedLift && c.origin==nil && c.profile.mode == .unset,
              "one 0.5 mm Z lift at F300, no XY and no profile, position or test authorization")
        shot("00e-lift-result")
        await click(714,101);await click(765,543);await click(537,543)
        check(setupBoard.motion==setupMoves && !c.armed && !c.xyOnly,"lift cannot repeat or authorize ordinary movement")
        await click(424,484);await click(537,543)
        check(!c.xyOnly,"separate lift switch check does not transfer to ordinary XY")
        await click(424,461);await click(765,543)
        check(!c.armed,"new pen clearance still required for the page")
        await click(424,507);await click(765,543)
        check(c.armed && c.jinqianActive && c.paperOrientation == .flipY && setupBoard.motion==setupMoves,
              "new operator checks preserve both the uncommitted preset and chosen direction")
        c.disconnect();await wait(0.18)
        c.attach(simulator,name:suite);c.setProfile(MachineProfile());await ready()
        check(!c.jinqianAvailable && !c.canRaiseForSetup,"mismatched virtual board gets neither a preset nor a lift")
        shot("01-setup")
        await click(537,543)
        check(!c.xyOnly && !c.armed,"blocked before confirmations")
        await click(424,507);await click(537,543)
        check(!c.xyOnly && !c.armed,"presence alone is insufficient")
        await click(424,507);await click(424,484);await click(537,543)
        check(!c.xyOnly && !c.armed,"limit confirmation alone is insufficient")
        await click(424,507);await click(765,543)
        check(!c.xyOnly && !c.armed && simulator.motion.isEmpty,"full mode requires a known pen profile")
        shot("02-confirmed")
        await click(537,543)
        check(c.xyOnly && !c.armed && c.origin==nil && c.profile.mode == .unset && simulator.motion.isEmpty,
              "enter unarmed XY mode without moving or writing settings")
        check(arrows(host).count==4,"four native arrow buttons")
        shot("03-xy")
        await tapRight(0.1)
        await click(485,32)
        check(c.xyOnly && arrows(host).count==4 && !c.armed,"write shortcut disabled")
        await click(535,297);await tapRight(0.5)
        await click(572,297);await tapRight(1)
        await click(655,546)
        check(!c.xyOnly && !c.armed && arrows(host).isEmpty && c.profile.mode == .unset,"exit without changing pen settings")
        await click(536,543)
        check(!c.xyOnly,"exit clears operator presence")
        await click(424,507);await click(537,543)
        check(c.xyOnly,"repeat trial explicitly")
        await tapRight(0.1)
        await click(905,33)
        check(closeCount==1 && !c.xyOnly && !c.armed && simulator.motion.count==4,"sheet close clears XY authorization")

        // A second virtual connection now supplies a known demo Z profile.
        // Presence and limit confirmations from the first session must expire.
        c.disconnect()
        await wait(0.15)
        let second=VirtualWriter()
        c.attach(second,name:suite)
        await ready()
        check(c.profile.mode == .z && !c.xyOnly && !c.armed,"fresh virtual connection")
        shot("04-reconnected")
        await click(424,484);await click(537,543)
        check(!c.xyOnly && !c.armed,"limit confirmation expired on reconnect")
        await click(424,461);await click(765,543)
        check(!c.xyOnly && !c.armed,"full mode requires separate pen confirmation")
        await click(537,543)
        check(c.xyOnly && !c.armed && second.motion.isEmpty,"known Z setup can still choose XY only")
        shot("05-xy-with-z-profile")
        await click(820,336);await click(820,404)
        check(c.xyOnly && second.motion.isEmpty && c.position?.z==0,"full-mode Z button locations are inert in trial")
        await click(300,33)
        check(!c.xyOnly && !c.armed && arrows(host).isEmpty,"setup tab revokes trial")
        await click(424,484);await click(424,507);await click(765,543)
        check(c.armed && !c.xyOnly && second.motion.isEmpty && arrows(host).count==4,"explicit full mode remains available")
        shot("06-full-mode")
        await click(300,33);await click(537,543)
        check(!c.armed && c.xyOnly && second.motion.isEmpty,"choosing trial from a configured session revokes full authorization")
        w.contentView=nil
        await wait(0.2)
        check(!c.armed && !c.xyOnly && second.motion.isEmpty,"removing the sheet without its close button also disarms it")
        c.disconnect()
        let third=VirtualWriter()
        third.matchesJinqian=true
        c.attach(third,name:suite)
        c.setProfile(MachineProfile())
        await ready()
        check(c.jinqianAvailable && !c.jinqianActive && c.jinqianIssue==nil,"exact board match only offers, never activates, a preset")
        guard let preset=c.jinqianProfile else {fatalError("Missing preset")}
        let roundTrip=try? DeviceDraft(preset).result(c.limits)
        check(roundTrip?.jinqian==true && roundTrip?.zDrop==5 && roundTrip?.zFeed==8000 &&
              roundTrip?.writeFeed==5000 && roundTrip?.waitMS==0 && roundTrip?.travelFeed==3000 &&
              roundTrip?.swap==false && roundTrip?.invertX==false && roundTrip?.invertY==true,
              "preset round trip preserves axis mapping, positive Z and capped feeds")
        w.contentView=host
        await wait(0.3)
        shot("07-jinqian-offer")
        await click(844,101)
        shot("08-jinqian-draft")
        await click(537,543);await click(765,543)
        check(!c.xyOnly && !c.armed && !c.jinqianActive && c.profile.mode == .unset && third.motion.isEmpty,
              "choosing the preset only fills draft fields")
        await click(424,461);await click(424,484)
        await click(765,543)
        check(!c.armed && !c.xyOnly,"full preset requires confirmation of pen height and Z direction")
        await click(537,543)
        check(c.xyOnly && !c.armed && c.jinqianActive && third.motion.isEmpty && c.profile.mode == .unset,
              "temporary 2 mm mode requires operator clearance and sends no motion")
        shot("09-jinqian-xy")
        await tapRight(2,5000,using:third)
        await click(491,291);await tapRight(0.1,using:third)
        await click(535,291);await tapRight(0.5,using:third)
        await click(572,291);await tapRight(1,using:third)
        await click(471,454);await tapRight(2,5000,using:third)
        await click(650,545)
        check(!c.xyOnly && !c.armed && !c.jinqianActive && c.profile.mode == .unset,
              "exit discards the fast temporary permission")
        await click(844,101)
        shot("10-jinqian-cancelled")
        await click(844,101)
        await click(520,400)
        shot("11-jinqian-edited")
        await click(424,484);await click(537,543)
        check(c.xyOnly && !c.jinqianActive && !c.armed,"editing a parameter automatically restores ordinary trial mode")
        await tapRight(0.1,using:third)
        await click(650,545)
        await click(844,101)
        await click(424,484);await click(424,507);await click(765,543)
        shot("12-jinqian-full")
        check(c.armed && !c.xyOnly && c.jinqianActive && c.profile.jinqian==true && c.profile.zDrop==5,
              "only full confirmed preset updates the profile")
        await tapRight(2,5000,using:third)
        await click(491,291);await tapRight(0.1,using:third)
        await click(471,454);await tapRight(2,5000,using:third)
        let beforeZ=third.motion.count
        await click(819,330)
        await ready()
        check(third.motion.count==beforeZ+1 && third.motion.last=="$J=G91 G21 Z1 F100","Z remains one slow step with XY shortcut active")
        await click(819,399)
        await ready()
        check(third.motion.last=="$J=G91 G21 Z-1 F100" && third.position.z==0,"Z return is also slow")
        await click(705,545)
        check(c.origin != nil && c.atOrigin && !c.checkingB,"A point recorded with the preset")
        let priorB=third.motion.count
        c.goToB()
        await ready()
        check(c.checkingB && c.xyJogRates(for:2)==[400] &&
              !third.motion.dropFirst(priorB).contains(where:{$0.contains("F5000")}),
              "B does not retain the 2 mm fast speed")
        shot("13-jinqian-B")
        await tapRight(0.1,using:third)
        c.acceptB(scaleContent:false,skip:true)
        await ready()
        check(c.atOrigin && !c.checkingB && third.position.z==0,"virtual return from B preserves Z and restores A")
        check(c.profile.rotated180==false && !c.paperRotated,"the recommendation never silently rotates a confirmed original profile")
        var draft=DeviceDraft(preset)
        check(draft.selectedOrientation==nil && draft.orientation == .normal,"unselected legacy orientation remains distinct from explicit original")
        for option in PaperOrientation.allCases {
            draft.orientation=option
            let profile=try! draft.result(c.limits)
            check(profile.orientation==option && DeviceDraft(profile).orientation==option &&
                  profile.jinqian==true && !profile.swap && !profile.invertX && profile.invertY,
                  "single absolute paper orientation survives draft round trip "+option.rawValue)
        }
        draft.orientation = .normal
        check((try? draft.result(c.limits))?.rotated180==false,"explicit original setting survives profile round trip")
        await click(300,33)
        let directions:[(PaperOrientation,Double,Double,Double,Double)]=[
            (.flipX,786,180,-2,-2),(.flipY,855,180,2,2),(.normal,645,180,2,-2),
            (.turn,718,180,-2,2),(.flipY,845,153,2,2) // Last click uses the explicit preset suggestion.
        ]
        for (index,test) in directions.enumerated() {
            let (orientation,x,y,xStep,yStep)=test
            await click(424,484);await click(424,507)
            let beforeTurn=third.motion
            await click(x,y)
            await click(765,543);await click(537,543)
            check(!c.armed && !c.xyOnly && c.origin==nil && third.motion==beforeTurn,
                  "paper choice clears presence and old A without moving "+orientation.rawValue)
            shot("14-\(index)-draft")
            await click(424,484);await click(765,543)
            check(!c.armed && !c.xyOnly && third.motion==beforeTurn,"choice clears independent height authorization")
            await click(537,543)
            check(c.xyOnly && c.jinqianActive && c.paperOrientation==orientation && c.profile.orientation == .normal && third.motion==beforeTurn,
                  "temporary XY retains the preset and does not commit the draft "+orientation.rawValue)
            await tapRight(xStep,5000,using:third)
            await tapDown(yStep,using:third)
            await click(650,545)
        }
        await click(844,101);await click(844,101)
        await click(520,400);await click(844,101)
        await click(424,484);await click(424,507);await click(765,543)
        check(c.armed && c.jinqianActive && c.profile.orientation == .flipY && c.paperOrientation == .flipY && !c.paperRotated &&
              !c.profile.swap && !c.profile.invertX && c.profile.invertY,
              "preset round trip and manual edit preserve the paper turn without changing motor signs")
        await tapRight(2,5000,using:third)
        await tapDown(2,using:third)
        await click(705,545)
        guard let anchor=c.origin else {fatalError("No A after turning")}
        var plan=PagePlan()
        plan.append([Pt(40,47),Pt(52,50)])
        func reopen() async {
            w.contentView=nil
            await wait(0.1)
            let panel=DeviceView(controller:c,page:page,plan:plan,background:nil,pageName:"模拟 · 末笔停留",isSample:true,onClose:{closeCount+=1})
            host=NSHostingView(rootView:panel)
            host.safeAreaRegions=[];host.sizingOptions=[]
            host.frame=NSRect(x:0,y:0,width:940,height:650)
            w.contentView=host
            await wait(0.34)
        }
        await reopen()
        let proofStart=third.motion.count
        await click(842,439)
        shot("14a-proof-check")
        await click(642,451)
        check(third.motion.count==proofStart,"proof cannot begin without personal clearance")
        await click(262,410);await click(642,451);await ready()
        let sample=try! Motion.build(.handProof,plan:PagePlan(),p:c.profile,origin:anchor,reg:c.registration,parkAtLastStroke:true)
        check(c.lastOK == .handProof && c.parkedProof && c.waitingAtEnd && !c.atOrigin &&
              third.position.z==anchor.z && Array(third.motion.dropFirst(proofStart))==sample.lines,
              "handwritten proof parks on the fixed sample independently of the open page")
        let afterProof=third.motion
        await reopen()
        check(c.waitingAtEnd && c.parkedProof && c.origin==anchor && third.motion==afterProof,
              "reopening a parked proof preserves proof context and original A")
        shot("14b-proof-parked")
        await click(700,545);await click(641,393)
        check(c.parkedProof && third.motion==afterProof,"unconfirmed proof return never moves")
        await click(262,353);await click(555,393)
        await click(700,545);await click(641,393)
        check(c.parkedProof && third.motion==afterProof,"cancelled proof clearance cannot be reused")
        await click(262,353);await click(641,393);await ready()
        check(!c.waitingAtEnd && !c.parkedProof && c.atOrigin && c.lastOK == .returnA &&
              !c.checkedLift && c.framed==nil && c.reason(.write,plan:plan) != nil &&
              third.motion.count==afterProof.count+3 && third.motion.suffix(3).allSatisfy{!$0.contains(" Z")},
              "proof return restores alignment only and cannot count as a formal pen or frame test")
        shot("14c-proof-returned")
        await click(705,545);await click(884,255);await ready()
        await click(884,321);await ready()
        check(c.tempo == .verified && c.checkedLift && c.framed==plan.bounds,"fresh preset uses verified tempo after both formal checks")
        shot("15-turn-write")
        func writePage(_ selection:WritingTempo) async {
            let writeStart=third.motion.count,queryStart=third.queries.count
            check(c.tempo==selection && c.framed==plan.bounds,"confirmed tempo and freshly checked boundary "+selection.rawValue)
            await click(820,545);await ready()
            let expected=try! Motion.build(.write,plan:plan,p:c.profile,origin:anchor,reg:c.registration,parkAtLastStroke:true,tempo:selection)
            let lines=Array(third.motion.dropFirst(writeStart))
            let asked=Set(third.queries.dropFirst(queryStart).map{$0-writeStart})
            check(c.lastOK == .write && c.waitingAtEnd && !c.parkedProof && !c.atOrigin && third.position.z==anchor.z &&
                  lines==expected.lines && Set(expected.penStops.keys).isSubset(of:asked),
                  "checked exact page, all required coordinate queries and stationary final stroke "+selection.rawValue)
            let feeds=selection == .original ? [5000,3000,8000]:(selection == .fast ? [3000,4200,4200,6000]:[2400,3600,3000,4800])
            check(feeds.allSatisfy { feed in lines.contains(where:{$0.hasSuffix(" F"+String(feed))}) },
                  "observed each actual feed "+selection.rawValue)
        }
        await writePage(.verified)
        let parked=third.motion
        await click(300,33);await click(423,33)
        await reopen()
        check(c.waitingAtEnd && c.origin==anchor && parked==third.motion,"reopening the sheet preserves pending decision and original A")
        shot("16-parked")
        await click(700,545)
        shot("17-return")
        await click(641,392)
        check(c.waitingAtEnd && third.motion==parked,"no move before the second visual confirmation")
        await click(262,353);await click(641,392);await ready()
        check(!c.waitingAtEnd && c.atOrigin && c.lastOK == .returnA && third.motion.count==parked.count+3 &&
              third.motion.suffix(3).allSatisfy{!$0.contains(" Z")},"confirmed return moves XY only and restores A")
        shot("18-returned")
        for (selection,x) in [(WritingTempo.original,686.0),(.fluid,816.0),(.fast,881.0)] {
            await click(454,545);await click(884,321);await ready()
            let before=third.motion,drop=c.effectiveDrop
            check(c.framed==plan.bounds && c.tempo != selection,"before selecting a different tempo "+selection.rawValue)
            await click(x,100)
            check(c.tempo==selection && c.origin==anchor && c.checkedLift && c.effectiveDrop==drop &&
                  c.paperOrientation == .flipY && c.framed==nil && third.motion==before,
                  "tempo switch invalidates only boundary without movement "+selection.rawValue)
            await click(820,545)
            check(c.idle && c.reason(.write,plan:plan) != nil && third.motion==before,
                  "cannot reuse previous frame or write just by changing tempo")
            await click(884,321);await ready()
            shot(selection == .original ? "18a-original":selection == .fluid ? "18b-fluid":"18c-fast")
            await writePage(selection)
            if selection != .fast {
                await click(700,545);await click(262,353);await click(641,393);await ready()
                check(c.atOrigin && c.lastOK == .returnA,"tempo parks and returns only on request "+selection.rawValue)
            }
        }
        check(c.waitingAtEnd && !c.parkedProof,"new virtual page parks independently")
        let beforeReport=third.motion, heldPosition=third.position
        await wait(1.08)
        check(c.parkedSeconds>=1 && third.motion==beforeReport,"elapsed time does not cause movement")
        shot("19-held")
        await click(825,468)
        check(c.isOpen && c.idle && !c.armed && !c.waitingAtEnd && c.origin==nil && !c.checkedLift &&
              c.framed==nil && c.position==heldPosition && third.motion==beforeReport &&
              c.log.contains(where:{$0.contains("人工报告笔尖回落")}),
              "reported pen fall retains communication and log, revokes authorization, sends no move")
        shot("20-locked")
        await click(765,543);await click(537,543)
        check(!c.armed && !c.xyOnly,"no action without renewed permission after a reported fall")
        await click(424,484);await click(537,543)
        check(!c.armed && !c.xyOnly,"limit confirmation cleared by fall")
        await click(424,461);await click(765,543)
        check(!c.armed && !c.xyOnly,"pen clearance cleared by fall")
        await click(424,507);await click(765,543)
        check(c.armed && c.jinqianActive && c.paperOrientation == .flipY && third.motion==beforeReport,
              "fresh confirmations after fall preserve direction but never move automatically")
        await click(705,545);await click(842,439);await click(262,410);await click(642,451);await ready()
        check(c.parkedProof && c.waitingAtEnd,"proof ready for virtual position drift")
        let beforeDrift=third.motion, end=third.position
        await click(700,545);await click(262,353)
        third.onLine?("<Idle|MPos:\(fixed(end.x+0.3)),\(fixed(end.y)),\(fixed(end.z))|Pn:XY|FS:0,0|WCO:0,0,0|Ov:100,100,100>")
        await wait(0.22)
        await click(641,393);await click(765,543)
        check(c.isOpen && !c.armed && !c.xyOnly && !c.waitingAtEnd && !c.parkedProof &&
              c.origin==nil && third.motion==beforeDrift && c.log.contains(where:{$0.contains("末笔位置发生变化")}),
              "drift cancels open return confirmation and restores setup without movement")
        shot("21-drift")
        print("Writer panel jog checks passed",count)
    }
}
