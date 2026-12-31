import SwiftUI
import AppKit

/// Timestamp after DemoPort.send returns. The measured time includes synthetic
/// event construction, AppKit dispatch, controller checks and simulated I/O.
/// There is no physical serial descriptor and no motion-duration claim.
private final class TimedJogPort:PlotPort {
    private let demo=DemoPort()
    var virtual:Bool {true}
    var position:XYZ {demo.position}
    var onLine:((String)->Void)? {
        get{demo.onLine}
        set{demo.onLine=newValue}
    }
    var onFailure:((String)->Void)? {
        get{demo.onFailure}
        set{demo.onFailure=newValue}
    }
    private(set) var sent=[UInt64]()
    func start()throws {try demo.start()}
    func close(){demo.close()}
    func send(_ bytes:String)throws {
        try demo.send(bytes)
        if bytes.hasPrefix("$J=") {sent.append(DispatchTime.now().uptimeNanoseconds)}
    }
}

/// Reference uses the original SwiftUI button semantics with the same virtual
/// controller and same step. Only the input control differs between trials.
private struct ReleaseJogReference:View {
    @ObservedObject var c:Controller
    let target:NSPoint
    var body:some View {
        Button {c.nudgePaper(Pt(1,0))} label:{
            Image(systemName:"arrow.right").font(.system(size:14,weight:.semibold)).frame(width:22)
        }.buttonStyle(DeviceButtonStyle(tone:.tinted,height:31))
            .disabled(!c.armed || !c.idle).position(x:target.x,y:650-target.y)
    }
}

/// Native events are targeted only at this hidden window. The controller
/// uses a DemoPort for the entire test, including the two-point procedure.
@main struct JogPadChecks {
    @MainActor static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory);app.appearance=NSAppearance(named:.aqua)
        Task { @MainActor in await run();exit(0) }
        app.run()
    }
    @MainActor static func run() async {
        let c=Controller()
        let simulator=TimedJogPort()
        c.attach(simulator,name:"JogPad fixture "+UUID().uuidString)
        var count=0
        func check(_ condition:Bool,_ label:String) {
            guard condition else {
                print("FAIL",label,c.phase.rawValue,c.position?.description ?? "no position",c.message)
                print(c.log.suffix(12));exit(2)
            }
            count+=1;print("PASS",label)
        }
        func wait(_ seconds:Double) async {
            try? await Task.sleep(nanoseconds:UInt64(seconds*1e9))
        }
        func ready() async {
            for _ in 0..<200 where !c.idle && c.phase != .failed {await wait(0.02)}
            check(c.idle && c.simulated,"virtual controller ready")
            await wait(0.08)
        }
        await ready()
        c.allowManual(true)
        check(c.armed && c.profile.mode == .z,"virtual XYZ authorized")
        var page=Manuscript()
        page.reference = .engineHeader
        page.style.choose(.a4)
        let view=DeviceView(controller:c,page:page,plan:PagePlan(),background:nil,pageName:"点动检查",isSample:true,onClose:{})
        let w=NSWindow(contentRect:.init(x:-7400,y:-6700,width:940,height:650),styleMask:.borderless,backing:.buffered,defer:false)
        w.alphaValue=0;w.isReleasedWhenClosed=false;w.backgroundColor = .white
        let host=NSHostingView(rootView:view)
        host.safeAreaRegions=[];host.sizingOptions=[]
        host.frame=NSRect(x:0,y:0,width:940,height:650)
        w.contentView=host;w.orderBack(nil)
        await wait(0.45)
        func shot(_ name:String) {
            guard let dir=ProcessInfo.processInfo.environment["LUOBI_JOG_SHOTS"] else{return}
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            if let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                host.cacheDisplay(in:host.bounds,to:rep)
                if let data=rep.representation(using:.png,properties:[:]) {
                    try? data.write(to:URL(fileURLWithPath:dir).appendingPathComponent(name+".png"))
                }
            }
        }
        func buttons(_ view:NSView)->[NSButton] {
            var list=[NSButton]()
            if let button=view as? NSButton,button.identifier?.rawValue.hasPrefix("Luobi.jog.")==true {list.append(button)}
            for v in view.subviews {list+=buttons(v)}
            return list
        }
        func key(_ direction:String)->NSButton {
            guard let b=buttons(host).first(where:{$0.identifier?.rawValue=="Luobi.jog."+direction}) else {
                print("FAIL no key",direction);exit(3)
            }
            return b
        }
        func center(_ b:NSButton)->NSPoint {b.convert(.init(x:b.bounds.midX,y:b.bounds.midY),to:nil)}
        func event(_ type:NSEvent.EventType,_ p:NSPoint,_ mods:NSEvent.ModifierFlags=[]) {
            let ev=NSEvent.mouseEvent(with:type,location:p,modifierFlags:mods,timestamp:ProcessInfo.processInfo.systemUptime,
                                      windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
            w.sendEvent(ev)
        }
        func keyboard(_ type:NSEvent.EventType,_ code:UInt16,repeating:Bool=false) {
            let ch=code==49 ? " ":"\r"
            let ev=NSEvent.keyEvent(with:type,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                    windowNumber:w.windowNumber,context:nil,characters:ch,charactersIgnoringModifiers:ch,
                                    isARepeat:repeating,keyCode:code)!
            w.sendEvent(ev)
        }
        func at(_ x:Double,_ y:Double,_ z:Double=0)->Bool {
            simulator.position.near(.init(x:x,y:y,z:z),tol:0.001)
        }
        shot("initial")
        check(buttons(host).count==4 && w.alphaValue==0,"four native controls in a hidden window")
        let right=key("right"),left=key("left")
        let a=center(right),b=center(left)
        check(right.isAccessibilityElement() && right.accessibilityRole() == .button &&
              right.accessibilityLabel()=="向纸张右侧移动","native button role and Chinese AX label")
        check(right.bounds.width==46 && right.bounds.height==31,"existing visual dimensions")
        event(.leftMouseDown,a)
        check(c.runKind == .jog && at(1,0),"move synchronously on mouse down before release")
        check(!left.accessibilityPerformPress(),"busy admission checked before next SwiftUI update")
        await ready()
        await wait(0.3)
        check(at(1,0) && c.idle && !right.accessibilityPerformPress(),"no repeat while held across ready")
        for p in [b,a,b,a] {event(.leftMouseDragged,p)}
        event(.leftMouseUp,b)
        await wait(0.08)
        check(at(1,0) && c.idle,"drag between arrows and release do not trigger")
        event(.leftMouseDown,a);event(.leftMouseUp,a)
        check(at(2,0),"second deliberate press is accepted")
        event(.leftMouseDown,b);event(.leftMouseUp,b)
        await ready()
        check(at(2,0) && c.idle,"busy opposite press is dropped without queueing")
        check(left.accessibilityPerformPress() && at(1,0),"accessibility press moves exactly one step")
        await ready()
        check(at(1,0),"accessibility action has no delayed duplicate")
        let up=key("up")
        check(w.makeFirstResponder(up) && w.firstResponder===up,"keyboard focus")
        keyboard(.keyDown,49)
        check(at(1,1),"space key down executes once")
        await ready()
        for _ in 0..<4 {keyboard(.keyDown,49,repeating:true)}
        keyboard(.keyUp,49)
        await wait(0.12)
        check(at(1,1) && c.idle,"autorepeat and key up never move")
        let down=key("down")
        check(w.makeFirstResponder(down),"focus down")
        keyboard(.keyDown,36);keyboard(.keyUp,36)
        check(at(1,0),"focused Return executes once")
        await ready()
        c.allowManual(false)
        check(!right.accessibilityPerformPress(),"disarmed even with stale view")
        await wait(0.2)
        check(!right.isEnabled && !right.accessibilityPerformPress(),"disabled accessibility")
        event(.leftMouseDown,a);event(.leftMouseUp,a)
        right.performClick(nil)
        await wait(0.12)
        check(at(1,0) && c.idle,"disabled mouse and programmatic click")
        c.allowManual(true);await wait(0.15)
        let plus=NSPoint(x:817,y:a.y+30),minus=NSPoint(x:817,y:a.y-30)
        for (point,from,to) in [(plus,0.0,1.0),(minus,1.0,0.0)] {
            event(.leftMouseDown,point)
            await wait(0.09)
            check(at(1,0,from) && c.idle,"Z movement waits for mouse release")
            event(.leftMouseUp,point)
            await ready()
            check(at(1,0,to),"Z release moves once")
        }
        let old=key("right")
        c.capture(.engineHeader,size:page.paperSize)
        check(!old.accessibilityPerformPress(),"matched registration blocks stale action")
        await wait(0.15)
        check(buttons(host).isEmpty && c.atOrigin && !old.accessibilityPerformPress(),"matched A hides and deactivates all arrows")
        c.goToB()
        await ready()
        check(c.checkingB && buttons(host).count==4,"B adjustment exposes only XY arrows")
        let base=simulator.position
        let target=center(key("down"))
        event(.leftMouseDown,target);event(.leftMouseUp,target)
        await ready()
        check(at(base.x,base.y-1) && c.checkingB,"B correction preserves original registration")
        c.acceptB(scaleContent:false,skip:true)
        await ready()
        check(!c.checkingB && c.atOrigin && at(1,0),"return A after controlled B adjustment")
        c.realign();await wait(0.18)
        let targetKey=key("right"),samePoint=center(targetKey)
        func burst(_ name:String,control:NSButton?) async {
            let trials=20,cadence:UInt64=50_000_000
            let before=simulator.sent.count,position=simulator.position
            var downs=[UInt64](),times=[Double](),priorToUp=0,synchronous=0
            func now()->UInt64 {DispatchTime.now().uptimeNanoseconds}
            func ms(_ x:Double)->String {String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),x)}
            for i in 0..<trials {
                if let control,control !== key("right") {check(false,"same native control for entire burst")}
                let state="phase=\(c.phase.rawValue) idle=\(c.idle) enabled=\(control?.isEnabled ?? false)"
                let n=simulator.sent.count
                let start=now()
                event(.leftMouseDown,samePoint)
                let alreadySent=simulator.sent.count==n+1
                if alreadySent {synchronous+=1}
                try? await Task.sleep(nanoseconds:18_000_000)
                let release=now()
                event(.leftMouseUp,samePoint)
                let elapsed=now()-start
                if elapsed<cadence {try? await Task.sleep(nanoseconds:cadence-elapsed)}
                downs.append(start)
                guard simulator.sent.count<=n+1 else {check(false,"one command per press");return}
                guard simulator.sent.count>n else {print("JOG",name,i+1,"dropped",state);continue}
                let sent=simulator.sent[n],duration=Double(sent-start)/1e6
                if sent<release {priorToUp+=1}
                times.append(duration)
                print("JOG",name,i+1,"down_to_demo_upper_ms="+ms(duration),
                      "held_ms="+ms(Double(release-start)/1e6),"before_up=\(sent<release)","sync=\(alreadySent)")
            }
            await ready()
            guard !times.isEmpty else{check(false,"no accepted steps in "+name);return}
            let sorted=times.sorted()
            let cadenceMS=Double(downs.last!-downs.first!)/Double(trials-1)/1e6
            print("BURST",name,"sent=\(times.count)/\(trials)","before_up=\(priorToUp)",
                  "sync=\(synchronous)","mean_interval_ms="+ms(cadenceMS),
                  "median_upper_ms="+ms((sorted[(sorted.count-1)/2]+sorted[sorted.count/2])/2),
                  "max_upper_ms="+ms(sorted.last!))
            check(simulator.sent.count==before+times.count &&
                  at(position.x+Double(times.count),position.y,position.z),"no delayed or duplicate steps in "+name)
            if control != nil {
                check(times.count==trials && priorToUp==trials && synchronous==trials,
                      "all 20 native jogs sent before release at 50 ms cadence")
            }else{
                check(priorToUp==0 && !times.isEmpty,"standard SwiftUI button waits for release")
            }
        }
        await burst("XY-native",control:targetKey)
        let baseline=NSHostingView(rootView:ReleaseJogReference(c:c,target:samePoint))
        baseline.safeAreaRegions=[];baseline.sizingOptions=[]
        baseline.frame=NSRect(x:0,y:0,width:940,height:650)
        w.contentView=baseline;await wait(0.2)
        await burst("release-reference",control:nil)
        w.orderOut(nil);c.disconnect()
        print("Jog pad checks passed",count)
    }
}
