import SwiftUI
import AppKit

// Per-sheet acknowledgements retained for compatibility with existing AlignChecks tests.
struct SheetReview {
    var pen=false
    var frame=false
    mutating func begin(_ c:Controller) {
        guard !c.phase.busy else{return}
        c.forgetBounds()
        pen=c.simulated && c.checkedLift
        frame=false
    }
    func mayFrame(_ c:Controller)->Bool {c.checkedLift && (c.simulated || pen)}
    func mayWrite(_ c:Controller)->Bool {mayFrame(c) && c.framed != nil && (c.simulated || frame)}
}

/// XY moves once on the physical down event. An NSButton tracking loop or
/// SwiftUI drag recognizer can otherwise wait for release or reenter when the
/// controller becomes ready while the pointer is still down.
private struct DeviceJogArrow:NSViewRepresentable {
    var direction:String
    var hint:String
    var enabled:Bool=true
    var step:()->Bool

    final class Key:NSButton {
        var sendStep:(()->Bool)?
        var arrowDirection=""
        override var alignmentRectInsets:NSEdgeInsets {NSEdgeInsets(top:0,left:0,bottom:0,right:0)}
        private var pointerDown=false
        private var heldKey:UInt16?
        private var pressed=false {didSet{needsDisplay=true}}
        private var available:Bool {
            isEnabled && window != nil && !isHiddenOrHasHiddenAncestor && sendStep != nil
        }
        private var resting:Bool {!pointerDown && heldKey==nil}
        private func press()->Bool {
            guard available else{return false}
            return sendStep?() ?? false
        }
        override func mouseDown(with event:NSEvent) {
            guard event.type == .leftMouseDown,event.window === window,
                  !event.modifierFlags.contains(.control),resting,
                  bounds.contains(convert(event.locationInWindow,from:nil)) else{return}
            pointerDown=true
            pressed=press()
        }
        override func mouseDragged(with event:NSEvent) {}
        override func mouseUp(with event:NSEvent) {
            pointerDown=false;pressed=false
        }
        override var acceptsFirstResponder:Bool {isEnabled}
        override func keyDown(with event:NSEvent) {
            guard [36,49,76].contains(event.keyCode) else{super.keyDown(with:event);return}
            guard event.modifierFlags.intersection([.control,.option,.command,.shift]).isEmpty,
                  !event.isARepeat,resting,window?.firstResponder === self else{return}
            heldKey=event.keyCode
            pressed=press()
        }
        override func keyUp(with event:NSEvent) {
            guard event.keyCode==heldKey else{super.keyUp(with:event);return}
            heldKey=nil;pressed=false
        }
        override func resignFirstResponder()->Bool {
            if heldKey != nil {heldKey=nil;pressed=false}
            return super.resignFirstResponder()
        }
        override func accessibilityPerformPress()->Bool {resting && press()}
        override func performClick(_ sender:Any?) {if resting {_=press()}}
        override func draw(_ dirtyRect:NSRect) {
            let box=bounds.insetBy(dx:0.5,dy:0.5)
            let path=NSBezierPath(roundedRect:box,xRadius:8.5,yRadius:8.5)
            (pressed ? NSColor.black.withAlphaComponent(0.08):NSColor.white).setFill()
            path.fill()
            NSColor(red:0.87,green:0.89,blue:0.92,alpha:1).setStroke()
            path.lineWidth=1
            path.stroke()
            let symbol="arrow."+arrowDirection
            let config=NSImage.SymbolConfiguration(pointSize:12,weight:.semibold)
            if let image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?.withSymbolConfiguration(config) {
                let tinted=NSImage(size:image.size,flipped:false){rect in
                    image.draw(in:rect)
                    let ink=self.isEnabled
                        ? NSColor(red:0.10,green:0.13,blue:0.20,alpha:1)
                        : NSColor(red:0.10,green:0.13,blue:0.20,alpha:0.35)
                    ink.set()
                    rect.fill(using:.sourceAtop)
                    return true
                }
                let x=(bounds.width-tinted.size.width)/2
                let y=(bounds.height-tinted.size.height)/2
                tinted.draw(at:NSPoint(x:x,y:y),from:.zero,operation:.sourceOver,fraction:1)
            }
        }
    }

    func makeNSView(context:Context)->Key {
        let key=Key()
        key.isBordered=false
        key.setButtonType(.momentaryChange)
        key.focusRingType = .exterior
        key.toolTip=hint
        key.setAccessibilityLabel(hint)
        key.isEnabled=enabled
        key.sendStep=step
        key.arrowDirection=direction
        return key
    }
    func updateNSView(_ key:Key,context:Context) {
        key.toolTip=hint
        key.setAccessibilityLabel(hint)
        key.isEnabled=enabled
        key.sendStep=step
        key.arrowDirection=direction
        key.needsDisplay=true
    }
    static func dismantleNSView(_ key:Key,coordinator:()) {
        key.sendStep=nil;key.isEnabled=false
    }
}

struct DeviceView:View {
    @ObservedObject var controller:Controller
    let page:Manuscript
    let plan:PagePlan
    let background:CGImage?
    let pageName:String
    let isSample:Bool
    let overlapNote:String?
    @Binding private var alignedRevision:Int?
    let onSetReference:(ReferencePair)->Void
    let onClose:()->Void

    @StateObject private var artwork:DeviceArtwork
    @State private var ports=[String]()
    @State private var path=""
    @State private var baud=115200
    @State private var demo=false
    @State private var selection:ReferencePair
    @State private var savedAnchor:ReferencePair?
    @State private var pickingReference=false
    @State private var startAtFirstInk:Bool
    @State private var step=2.0
    @State private var zStep=1.0
    @State private var tuning=HardwareTuning.load()
    @State private var advancedOpen=false
    @State private var logOpen=false
    @State private var eta=0.0
    @State private var zeroNotice:(text:String,ok:Bool)?
    @State private var zeroPulse=false

    init(controller:Controller,page:Manuscript,plan:PagePlan,background:CGImage?,pageName:String,isSample:Bool,overlapNote:String?=nil,alignedRevision:Binding<Int?> = .constant(nil),onSetReference:@escaping (ReferencePair)->Void={_ in},onClose:@escaping ()->Void) {
        self.controller=controller;self.page=page;self.plan=plan;self.background=background
        self.pageName=pageName;self.isSample=isSample;self.overlapNote=overlapNote;self.onSetReference=onSetReference;self.onClose=onClose
        _alignedRevision=alignedRevision
        let sameSheet=alignedRevision.wrappedValue==controller.zeroRevision && controller.origin != nil && controller.registration.size==page.paperSize
        let selected=sameSheet ? controller.registration.refs:page.defaultRef
        _selection=State(initialValue:selected)
        _savedAnchor=State(initialValue:page.reference)
        _startAtFirstInk=State(initialValue:sameSheet ? selected.name=="当前笔尖（笔迹左上）" : (background == nil && page.reference == nil))
        _artwork=StateObject(wrappedValue:DeviceArtwork(plan))
    }

    private func makeSingleReference(at pt:Pt)->ReferencePair {
        let dx=max(12.0,min(60.0,page.style.width*0.25))
        let bx=pt.x+dx <= page.style.width ? pt.x+dx : max(0,pt.x-dx)
        return ReferencePair(name:"自选参照点",a:pt,b:Pt(bx,pt.y))
    }
    private var headerPreset:ReferencePair? {
        if page.template == .engine, page.templatePage != 0 { return .engineHeader }
        if page.reference?.name == "页眉线左端" { return page.reference }
        return nil
    }
    private func applyReferenceChoice(_ chosen:ReferencePair) {
        pickingReference=false
        let wasMatched=matched
        selection=chosen
        startAtFirstInk=false
        if wasMatched && chosen != c.registration.refs {
            alignedRevision=nil
            c.pageReferenceChanged()
        }
        refreshETA()
    }

    private var c:Controller {controller}
    private func referenceFor(firstInk:Bool)->ReferencePair {
        if firstInk,let b=plan.bounds {
            let rightEdge=min(page.style.width,max(b.right,b.x+12))
            let bx=rightEdge-b.x>=12 ? rightEdge : max(0,b.x-12)
            return ReferencePair(
                name:"当前笔尖（笔迹左上）",
                a:Pt(b.x,b.y),
                b:Pt(bx,b.y)
            )
        }
        return selection
    }
    private func triggerSetZero() {
        pickingReference=false
        let ok=c.setZeroHere(activeReference,size:page.paperSize,orientation:tuning.orientation)
        zeroNotice=(c.message,ok)
        if ok {
            alignedRevision=c.zeroRevision
            zeroPulse=true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
                zeroPulse=false
            }
        }
        refreshETA()
    }
    private var activeReference:ReferencePair {referenceFor(firstInk:startAtFirstInk)}
    private var matched:Bool { alignedRevision==c.zeroRevision && c.origin != nil && c.registration.size == page.paperSize && c.registration.refs==activeReference }
    private var ref:ReferencePair { activeReference }
    private var canMove:Bool { c.armed && c.idle && !c.checkingB }
    private var canClose:Bool { !c.phase.busy && !c.checkingB && c.phase != .handshake }
    private var stepChoices:[Double] { [0.5,2,5,10] }
    private var effectiveXYRate:Int {
        if c.jinqianActive && step>=2 {return 5000}
        return step>=1 ? 1200:400
    }
    private var canWriteNow:Bool {
        guard !pickingReference, c.armed, c.idle, !c.checkingB, matched, !plan.strokes.isEmpty else {return false}
        return true
    }
    private var isWritingOrPaused:Bool {
        (c.phase.busy || c.phase == .hold) && c.runKind == .write
    }
    private var currentWritingZone:Zone? {
        guard !plan.strokes.isEmpty else {return nil}
        let idx=min(c.completedStrokes, max(0, plan.strokes.count-1))
        if let hit=page.zones.first(where:{ plan.ranges[$0.id]?.contains(idx) == true }) {
            return hit
        }
        return page.zones.last(where:{
            guard let r=plan.ranges[$0.id], !r.isEmpty else {return false}
            return r.lowerBound<=idx
        })
    }
    private func currentWritingSnippet(for zone:Zone?)->String? {
        guard let zone else {return nil}
        switch zone.kind {
        case .table: return "正在填写表格数据"
        case .plot: return "正在绘制曲线轨迹"
        case .formula: return "正在书写公式"
        case .drawing: return "正在绘制图形"
        case .text:
            let zoneSlots=plan.slots.filter { zone.area.contains($0.at, slop:1.0) }
            guard !zoneSlots.isEmpty else {return nil}
            let targetIdx:Int
            if let tip=c.livePaperPoint {
                var best=0, bestD=Double.infinity
                for (i,s) in zoneSlots.enumerated() {
                    let d=s.at.dist(tip)
                    if d<bestD { bestD=d; best=i }
                }
                targetIdx=best
            } else if let r=plan.ranges[zone.id], !r.isEmpty {
                let prog=Double(c.completedStrokes-r.lowerBound)/Double(max(1,r.count))
                targetIdx=Int((prog*Double(zoneSlots.count-1)).rounded()).clamped(0,zoneSlots.count-1)
            } else {
                targetIdx=0
            }
            let lo=max(0,targetIdx-4), hi=min(zoneSlots.count,targetIdx+8)
            let raw=String(zoneSlots[lo..<hi].map(\.char))
            return (lo>0 ? "…":"")+raw+(hi<zoneSlots.count ? "…":"")
        }
    }
    private var stateColor:Color {
        if c.phase == .failed {return DeviceColor.red}
        if c.simulated && c.isOpen {return DeviceColor.blue}
        if c.connected {return DeviceColor.green}
        return DeviceColor.muted
    }
    private var stateText:String {
        if c.phase == .handshake {return "识别中…"}
        if c.phase == .offline {return "未连接"}
        if c.phase == .failed {return c.alarmBlocked ? "Alarm 锁定":"连接中止"}
        if c.simulated {return "模拟 · "+c.phase.rawValue}
        if c.isBtWriter {return "BtWriter · "+c.phase.rawValue}
        return c.phase.rawValue
    }

    var body:some View {
        VStack(spacing:0) {
            topBar.frame(height:60)
            Divider()
            HStack(spacing:0) {
                leftPreview.frame(width:368)
                Divider()
                rightConsole.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .frame(width:940,height:650)
        .foregroundStyle(DeviceColor.ink).background(.white)
        .environment(\.colorScheme,.light).tint(DeviceColor.blue)
        .interactiveDismissDisabled(!canClose)
        .onAppear(perform:initialize)
        .onChange(of:c.phase){_,newPhase in
            if newPhase == .offline || newPhase == .failed {
                zeroNotice=nil
            }
            if c.connected && c.idle && !c.armed && !c.waitingAtEnd {
                c.autoArmStreamlined(orientation:tuning.orientation)
            }
        }
        .onChange(of:c.position){_,_ in
            if c.connected && c.idle && !c.armed && !c.waitingAtEnd {
                c.autoArmStreamlined(orientation:tuning.orientation)
            }
        }
        .onChange(of:c.origin){_,newVal in
            if newVal == nil, let n=zeroNotice, n.ok { zeroNotice=nil }
        }
        .onChange(of:tuning){_,newVal in
            newVal.save()
            refreshETA()
        }
    }

    // MARK: - Top Bar

    private var topBar:some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:2) {
                Text("零点与书写").font(.system(size:17,weight:.bold))
                Text((isSample ? "示例数据 · ":"")+pageName).lineLimit(1).font(.system(size:12)).foregroundStyle(DeviceColor.muted)
            }
            Spacer()
            HStack(spacing:6) {
                Circle().fill(stateColor).frame(width:7,height:7)
                Text(stateText).font(.system(size:12,weight:.semibold)).foregroundStyle(stateColor)
            }
            .padding(.horizontal,10).frame(height:26)
            .background(stateColor.opacity(0.09),in:Capsule())
            Button {
                if canClose {onClose()}
            } label:{
                Image(systemName:"xmark").font(.system(size:10,weight:.bold))
                    .frame(width:24,height:24).background(DeviceColor.fog,in:Circle())
            }
            .buttonStyle(.plain).disabled(!canClose)
            .help("关闭控制台").accessibilityLabel("关闭控制台")
        }
        .padding(.horizontal,22)
    }

    // MARK: - Left Preview Pane

    private var leftPreview:some View {
        Group {
            if isWritingOrPaused {
                TimelineView(.periodic(from:.now,by:0.5)) { _ in
                    previewContent(live:true)
                }
            } else {
                previewContent(live:false)
            }
        }
    }

    private func previewContent(live:Bool)->some View {
        let zone=live ? currentWritingZone:nil
        let rem=live ? c.remainingEstimate(totalEstimate:eta):nil
        return VStack(spacing:0) {
            DevicePaper(
                page:page,
                image:background,
                artwork:artwork,
                refs:ref,
                second:c.checkingB,
                captured:matched,
                framed:c.framed != nil,
                writing:live,
                reuse:false,
                progress:c.fraction,
                pickingReference:pickingReference,
                onPickPoint:{pt in
                    let custom=makeSingleReference(at:pt)
                    guard !c.phase.busy,!c.checkingB,custom.checked(page.paperSize) else{return}
                    if matched && custom==ref {return}
                    let wasMatched=matched
                    alignedRevision=nil
                    zeroNotice=nil
                    selection=custom
                    savedAnchor=custom
                    startAtFirstInk=false
                    onSetReference(custom)
                    if wasMatched { c.pageReferenceChanged() }
                    refreshETA()
                },
                onBeginPicking:{pickingReference=true},
                onFinishPicking:{
                    pickingReference=false
                },
                completedStrokes:live ? c.completedStrokes:0,
                totalStrokes:live ? max(c.totalStrokes,plan.strokes.count):0,
                liveTip:live ? c.livePaperPoint:nil,
                currentZoneName:zone?.name,
                remainingSeconds:rem,
                elapsedSeconds:live ? c.writingElapsed:0,
                isPaused:c.phase == .hold
            )
            .allowsHitTesting(!c.phase.busy)
            Divider()
            HStack(spacing:8) {
                Image(systemName:"hand.draw").foregroundStyle(DeviceColor.blue)
                Text("底图仅用于对齐 · 仅发送手写单线笔迹")
                    .font(.system(size:11.5)).foregroundStyle(DeviceColor.muted)
                    .lineLimit(1)
                Spacer(minLength:4)
                Text("\(plan.strokes.count) 笔 · \(clockTime(eta))")
                    .font(.system(size:11.5,weight:.medium)).monospacedDigit()
                    .foregroundStyle(DeviceColor.ink)
            }
            .padding(.horizontal,16).frame(height:42)
            .background(DeviceColor.fog)
        }
    }

    // MARK: - Right Single-Page Console

    private var rightConsole:some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(spacing:12) {
                    if isWritingOrPaused {
                        TimelineView(.periodic(from:.now,by:0.5)) { _ in
                            liveWritingCard
                        }
                    }
                    connectionCard
                    zeroCard
                    tuningCard
                }
                .padding(.horizontal,20).padding(.vertical,16)
            }
            Divider()
            Group {
                if isWritingOrPaused {
                    TimelineView(.periodic(from:.now,by:0.5)) { _ in
                        actionFooter
                    }
                } else {
                    actionFooter
                }
            }
            .padding(.horizontal,20).padding(.vertical,13)
            .background(.white)
        }
        .background(DeviceColor.paper.opacity(0.45))
    }

    private var liveWritingCard:some View {
        let paused=c.phase == .hold
        let accent=paused ? DeviceColor.amber:DeviceColor.blue
        let rem=c.remainingEstimate(totalEstimate:eta)
        let elapsed=c.writingElapsed
        let zone=currentWritingZone
        let snippet=currentWritingSnippet(for:zone)
        let total=max(c.totalStrokes,plan.strokes.count)
        return VStack(alignment:.leading,spacing:11) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Circle().fill(accent).frame(width:8,height:8)
                Text(paused ? "书写已暂停":"正在书写本页")
                    .font(.system(size:14,weight:.bold)).foregroundStyle(DeviceColor.ink)
                Spacer()
                Text("\(Int((c.fraction*100).rounded()))%")
                    .font(.system(size:22,weight:.bold,design:.rounded))
                    .monospacedDigit().foregroundStyle(accent)
            }
            GeometryReader { g in
                ZStack(alignment:.leading) {
                    Capsule().fill(DeviceColor.fog)
                    Capsule().fill(accent)
                        .frame(width:max(6,g.size.width*c.fraction.clamped(0,1)))
                        .animation(.easeOut(duration:0.25),value:c.fraction)
                }
            }
            .frame(height:8)
            HStack(spacing:8) {
                liveMetric("预计剩余",clockTime(rem),highlight:accent)
                liveMetric("已用时间",clockTime(elapsed),highlight:DeviceColor.ink)
                liveMetric("当前笔画","\(c.completedStrokes) / \(total)",highlight:DeviceColor.ink)
            }
            HStack(spacing:7) {
                Image(systemName:"pencil.and.outline").font(.system(size:12,weight:.semibold)).foregroundStyle(accent)
                Text("当前区域：\(zone?.name ?? "准备起笔")")
                    .font(.system(size:12,weight:.semibold)).foregroundStyle(DeviceColor.ink).lineLimit(1)
                if let snippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(.system(size:11.5)).foregroundStyle(DeviceColor.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:0)
            }
            .padding(.horizontal,10).frame(height:30)
            .background(DeviceColor.fog,in:RoundedRectangle(cornerRadius:8))
        }
        .padding(14)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(.white,in:RoundedRectangle(cornerRadius:12,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).stroke(accent.opacity(0.42),lineWidth:1.1))
    }

    private func liveMetric(_ label:String,_ value:String,highlight:Color)->some View {
        VStack(alignment:.leading,spacing:2) {
            Text(label).font(.system(size:10.5,weight:.medium)).foregroundStyle(DeviceColor.muted)
            Text(value).font(.system(size:13.5,weight:.bold,design:.monospaced)).monospacedDigit().foregroundStyle(highlight).lineLimit(1)
        }
        .padding(.horizontal,10).padding(.vertical,7)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(DeviceColor.fog,in:RoundedRectangle(cornerRadius:8))
    }

    private func card<Content:View>(_ title:String,icon:String,badge:String?=nil,badgeColor:Color=DeviceColor.muted,@ViewBuilder content:()->Content)->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:7) {
                Image(systemName:icon).font(.system(size:12.5,weight:.semibold)).foregroundStyle(DeviceColor.blue)
                Text(title).font(.system(size:13.5,weight:.bold))
                Spacer()
                if let badge {
                    Text(badge).font(.system(size:11,weight:.semibold)).monospacedDigit()
                        .foregroundStyle(badgeColor)
                }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(.white,in:RoundedRectangle(cornerRadius:12,style:.continuous))
        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).stroke(DeviceColor.line,lineWidth:0.8))
    }

    // Card 1: Connection
    private var connectionCard:some View {
        card("设备连接",icon:"cable.connector",badge:c.connected ? (c.simulated ? "模拟器":c.version):nil,badgeColor:stateColor) {
            if c.connected {
                HStack(spacing:10) {
                    VStack(alignment:.leading,spacing:3) {
                        Text(c.label).font(.system(size:12.5,weight:.semibold)).lineLimit(1)
                        if let pos=c.position {
                            Text(pos.description+"  mm")
                                .font(.system(size:11.5,design:.monospaced)).foregroundStyle(DeviceColor.muted)
                        }
                    }
                    Spacer()
                    Button("断开") {
                        c.disconnect()
                        refreshPorts()
                    }
                    .buttonStyle(DeviceButtonStyle(height:29))
                    .disabled(c.phase.busy)
                }
            } else {
                HStack(spacing:8) {
                    Picker("连接方式",selection:$demo) {
                        Text("USB 串口").tag(false)
                        Text("模拟器").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width:140)
                    .disabled(c.isOpen)
                    if !demo {
                        Picker("设备端口",selection:$path) {
                            if ports.isEmpty {Text("未发现串口").tag("")}
                            ForEach(ports,id:\.self){p in Text(URL(fileURLWithPath:p).lastPathComponent).tag(p)}
                        }
                        .labelsHidden().frame(maxWidth:.infinity)
                        .disabled(c.isOpen || ports.isEmpty)
                        Button {refreshPorts()} label:{Image(systemName:"arrow.clockwise")}
                            .buttonStyle(DeviceButtonStyle(height:28))
                            .help("刷新串口").disabled(c.isOpen)
                    } else {
                        Spacer()
                    }
                    Button {connect()} label:{
                        if c.phase == .handshake {ProgressView().controlSize(.mini)}
                        else {Text(demo ? "进入模拟":"连接")}
                    }
                    .buttonStyle(DeviceButtonStyle(tone:.main,height:29))
                    .disabled(c.isOpen || (!demo && !ports.contains(path)))
                }
                if c.alarmBlocked && !demo && ports.contains(path) {
                    HStack(spacing:8) {
                        Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(DeviceColor.amber)
                        Text("主板处于 Alarm 锁定状态").font(.system(size:12)).foregroundStyle(DeviceColor.amber)
                        Spacer()
                        Button("解除报警 ($X) 并重连") {
                            c.unlockAlarmAndConnect(path:path,baud:baud)
                        }
                        .buttonStyle(DeviceButtonStyle(tone:.tinted,height:28))
                    }
                    .padding(.horizontal,10).padding(.vertical,7)
                    .background(DeviceColor.amber.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
                } else if c.phase == .failed {
                    DeviceNote(icon:"exclamationmark.triangle",text:c.message,color:DeviceColor.red)
                }
            }
        }
    }

    // Card 2: Jog & Zero Offset
    private var zeroCard:some View {
        let zeroBadge=matched ? "已定零点":(c.connected ? "请移动至起笔位":"未连接")
        let zeroColor=matched ? DeviceColor.green:DeviceColor.muted
        return card("定位与设为零点",icon:"scope",badge:zeroBadge,badgeColor:zeroColor) {
            Picker("起笔定位方式",selection:Binding(
                get:{startAtFirstInk},
                set:{val in
                    guard val != startAtFirstInk else {return}
                    let wasMatched=matched
                    startAtFirstInk=val
                    if val { pickingReference=false }
                    if wasMatched && canMove {
                        let ok=c.setZeroHere(referenceFor(firstInk:val),size:page.paperSize,orientation:tuning.orientation)
                        zeroNotice=(c.message,ok)
                        if ok {alignedRevision=c.zeroRevision}
                    }
                    refreshETA()
                }
            )) {
                Text("就在当前笔尖写").tag(true)
                Text("按原纸对齐").tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.small)
            .disabled(!canMove && c.phase.busy)

            if !startAtFirstInk {
                VStack(alignment:.leading,spacing:7) {
                    HStack(spacing:8) {
                        VStack(alignment:.leading,spacing:2) {
                            Text(selection.name).font(.system(size:12,weight:.semibold))
                            Text("左 \(decimal(selection.a.x,2)) · 上 \(decimal(selection.a.y,2)) mm")
                                .font(.system(size:10.5,design:.monospaced)).foregroundStyle(DeviceColor.muted)
                        }
                        Spacer(minLength:4)
                        Button {
                            pickingReference.toggle()
                        } label:{
                            Label(pickingReference ? "完成点选":"点选参照点",systemImage:pickingReference ? "checkmark":"scope")
                        }
                        .buttonStyle(DeviceButtonStyle(tone:pickingReference ? .main:.tinted,height:27))
                        .disabled(c.phase.busy)
                    }
                    HStack(spacing:6) {
                        if let saved=savedAnchor {
                            Button(saved.name == "自选参照点" ? "自选参照点":"原页标记") {
                                applyReferenceChoice(saved)
                                if saved.name=="自选参照点" {pickingReference=true}
                            }
                            .buttonStyle(DeviceButtonStyle(tone:selection == saved ? .tinted:.quiet,height:24))
                            .disabled(c.phase.busy)
                        } else {
                            Button("自选参照点") {
                                pickingReference=true
                            }
                            .buttonStyle(DeviceButtonStyle(tone:pickingReference ? .tinted:.quiet,height:24))
                            .disabled(c.phase.busy)
                        }
                        if let hdr=headerPreset, hdr != savedAnchor {
                            Button(hdr.name) {
                                applyReferenceChoice(hdr)
                            }
                            .buttonStyle(DeviceButtonStyle(tone:selection == hdr ? .tinted:.quiet,height:24))
                            .disabled(c.phase.busy)
                        }
                        let corner=ReferencePair.corner(page.style.width)
                        Button("纸张左上角") {
                            applyReferenceChoice(corner)
                        }
                        .buttonStyle(DeviceButtonStyle(tone:selection.a == .zero ? .tinted:.quiet,height:24))
                        .disabled(c.phase.busy)
                        Spacer(minLength:0)
                    }
                }
                .padding(9)
                .background(DeviceColor.fog,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(pickingReference ? DeviceColor.blue.opacity(0.6):DeviceColor.line,lineWidth:0.8))
            }
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:8) {
                    HStack(spacing:6) {
                        Text("步长").font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.muted)
                        Picker("步长",selection:$step) {
                            ForEach(stepChoices,id:\.self){d in Text(decimal(d)).tag(d)}
                        }
                        .labelsHidden().pickerStyle(.segmented).controlSize(.small)
                        Text("mm").font(.system(size:11)).foregroundStyle(DeviceColor.muted)
                    }
                    HStack(spacing:18) {
                        Spacer(minLength:0)
                        VStack(spacing:4) {
                            jogArrow("up","向纸张上方移动",Pt(0,-step))
                            HStack(spacing:4) {
                                jogArrow("left","向纸张左侧移动",Pt(-step,0))
                                Image(systemName:"plus").font(.system(size:11,weight:.semibold))
                                    .foregroundStyle(DeviceColor.muted).frame(width:40,height:28)
                                jogArrow("right","向纸张右侧移动",Pt(step,0))
                            }
                            jogArrow("down","向纸张下方移动",Pt(0,step))
                        }
                        Spacer(minLength:0)
                    }
                }
                if c.profile.mode == .z {
                    Divider().frame(height:92)
                    VStack(spacing:6) {
                        Text("Z 轴").font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.muted)
                        Button("Z− 上") {if canMove {c.streamlinedJog("Z",-zStep)}}
                            .buttonStyle(DeviceButtonStyle(height:29)).frame(width:96)
                        Picker("Z 步长",selection:$zStep) {
                            Text("0.5").tag(0.5)
                            Text("1").tag(1.0)
                            Text("2").tag(2.0)
                        }
                        .labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width:96)
                        Button("Z+ 下") {if canMove {c.streamlinedJog("Z",zStep)}}
                            .buttonStyle(DeviceButtonStyle(height:29)).frame(width:96)
                    }
                }
            }
            .disabled(!canMove)

            if c.profile.mode == .z {
                Text("自然悬空位即为 Z 零点；调压纸轻重改下方落笔深度后点「试落一次笔」")
                    .font(.system(size:11)).foregroundStyle(DeviceColor.muted)
            }

            if let origin=c.origin, matched {
                HStack(spacing:8) {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(DeviceColor.green)
                    Text("零点 · \(origin.description)")
                        .font(.system(size:11.5,design:.monospaced)).foregroundStyle(DeviceColor.green)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer()
                    Button("重设零点") {
                        triggerSetZero()
                    }
                    .buttonStyle(DeviceButtonStyle(tone:.tinted,height:27))
                    .disabled(!c.connected || c.phase.busy || c.checkingB)
                }
                .padding(.horizontal,10).frame(height:34)
                .background(DeviceColor.green.opacity(zeroPulse ? 0.18:0.08),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(zeroPulse ? DeviceColor.green:Color.clear,lineWidth:1.2))
                .animation(.easeOut(duration:0.22),value:zeroPulse)
            } else {
                Button {
                    triggerSetZero()
                } label:{
                    Label("将当前位置设为零点（A 点 + Z 零点）",systemImage:"scope")
                }
                .buttonStyle(DeviceButtonStyle(tone:.tinted,height:34,full:true))
                .disabled(!c.connected || c.phase.busy || c.checkingB)
            }
            if let notice=zeroNotice, !(notice.ok && matched) {
                DeviceNote(
                    icon:notice.ok ? "checkmark.circle":"exclamationmark.triangle",
                    text:notice.text,
                    color:notice.ok ? DeviceColor.green:DeviceColor.amber
                )
            }
        }
    }

    // Card 3: Speed & Pen Drop Tuning
    private var tuningCard:some View {
        card("书写速度与笔高参数",icon:"speedometer",badge:"下行 \(decimal(tuning.penDrop,1)) mm",badgeColor:DeviceColor.blue) {
            Picker("速度档",selection:Binding(
                get:{tuning.preset},
                set:{p in tuning.applyPreset(p)}
            )) {
                ForEach(TuningPreset.allCases,id:\.self){p in Text(p.rawValue).tag(p)}
            }
            .labelsHidden().pickerStyle(.segmented)

            HStack(spacing:6) {
                Text("常用深度").font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.muted)
                ForEach([3.0,4.0,5.0,6.0],id:\.self) {val in
                    let active=abs(tuning.penDrop-val)<0.05
                    Button("\(decimal(val,1)) mm") {
                        tuning.penDrop=val
                    }
                    .buttonStyle(DeviceButtonStyle(tone:active ? .tinted:.quiet,height:25))
                }
                Spacer(minLength:0)
            }

            HStack(spacing:8) {
                Text("落笔深度").font(.system(size:12,weight:.medium)).frame(width:52,alignment:.leading)
                Button("−0.2") {
                    tuning.penDrop=((tuning.penDrop-0.2).clamped(0.5,8.0)*10).rounded()/10
                }
                .buttonStyle(DeviceButtonStyle(height:26))
                Slider(value:$tuning.penDrop,in:0.5...8.0,step:0.1)
                Button("+0.2") {
                    tuning.penDrop=((tuning.penDrop+0.2).clamped(0.5,8.0)*10).rounded()/10
                }
                .buttonStyle(DeviceButtonStyle(height:26))
                Text("\(decimal(tuning.penDrop,1)) mm")
                    .font(.system(size:12,weight:.semibold,design:.monospaced))
                    .frame(width:52,alignment:.trailing)
            }

            HStack(spacing:8) {
                Text("书写 \(Int(tuning.writeFeed))  ·  空移 \(Int(tuning.travelFeed))  ·  落笔 \(Int(tuning.downFeed))  ·  抬笔 \(Int(tuning.upFeed)) mm/min")
                    .font(.system(size:11)).monospacedDigit().foregroundStyle(DeviceColor.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:2)
                Button(advancedOpen ? "收起":"微调进给与方向") {
                    withAnimation(.easeOut(duration:0.16)){advancedOpen.toggle()}
                }
                .buttonStyle(.plain).font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.blue)
            }

            if advancedOpen {
                Divider()
                Grid(alignment:.leading,horizontalSpacing:10,verticalSpacing:8) {
                    GridRow {
                        feedStepper("书写",value:$tuning.writeFeed,range:600...6000)
                        feedStepper("空移",value:$tuning.travelFeed,range:600...6000)
                    }
                    GridRow {
                        feedStepper("落笔",value:$tuning.downFeed,range:300...6000)
                        feedStepper("抬笔",value:$tuning.upFeed,range:300...8000)
                    }
                }
                HStack(spacing:8) {
                    Text("纸面朝向").font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.muted)
                    Picker("纸面朝向",selection:Binding(
                        get:{tuning.orientation},
                        set:{o in
                            tuning.orientation=o
                            c.updateOrientationStreamlined(o)
                        }
                    )) {
                        ForEach(PaperOrientation.allCases,id:\.self){o in Text(o.rawValue).tag(o)}
                    }
                    .labelsHidden().pickerStyle(.segmented).controlSize(.small)
                }
                HStack {
                    Toggle("末笔抬起原地停留",isOn:$tuning.parkAtLastStroke)
                        .toggleStyle(.checkbox).font(.system(size:12))
                    Spacer()
                    Button("恢复实测推荐值") {
                        tuning = .defaultConfig
                        c.updateOrientationStreamlined(tuning.orientation)
                    }
                    .buttonStyle(.plain).font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.blue)
                }
            }
        }
    }

    private func feedStepper(_ label:String,value:Binding<Double>,range:ClosedRange<Double>)->some View {
        HStack(spacing:5) {
            Text(label).font(.system(size:11.5,weight:.medium)).foregroundStyle(DeviceColor.muted).frame(width:30,alignment:.leading)
            Button("−200") {
                value.wrappedValue=(value.wrappedValue-200).clamped(range.lowerBound,range.upperBound)
                if tuning.preset != .custom {tuning.preset = .custom}
            }
            .buttonStyle(DeviceButtonStyle(height:25))
            Text("\(Int(value.wrappedValue))")
                .font(.system(size:12,weight:.semibold,design:.monospaced))
                .frame(minWidth:42,alignment:.center)
                .padding(.horizontal,4).frame(height:25)
                .background(DeviceColor.fog,in:RoundedRectangle(cornerRadius:6))
                .overlay(RoundedRectangle(cornerRadius:6).stroke(DeviceColor.line,lineWidth:0.8))
            Button("+200") {
                value.wrappedValue=(value.wrappedValue+200).clamped(range.lowerBound,range.upperBound)
                if tuning.preset != .custom {tuning.preset = .custom}
            }
            .buttonStyle(DeviceButtonStyle(height:25))
        }
    }

    // MARK: - Pinned Action Footer

    private var actionFooter:some View {
        VStack(spacing:9) {
            if c.phase.busy {
                HStack(spacing:10) {
                    ProgressView(value:c.fraction).progressViewStyle(.linear).tint(c.phase == .hold ? DeviceColor.amber:DeviceColor.blue)
                    Text("\(Int((c.fraction*100).rounded()))%  (\(c.acknowledged)/\(c.count))")
                        .font(.system(size:12,weight:.semibold)).monospacedDigit()
                        .frame(width:104,alignment:.trailing)
                }
                HStack(spacing:10) {
                    if c.runKind == .write {
                        let rem=c.remainingEstimate(totalEstimate:eta)
                        let zName=currentWritingZone?.name ?? "本页"
                        Text("剩余约 \(clockTime(rem)) · 已用 \(clockTime(c.writingElapsed)) · \(zName)")
                            .font(.system(size:12,weight:.medium)).monospacedDigit()
                            .foregroundStyle(DeviceColor.muted).lineLimit(1)
                    } else {
                        Text(c.message).font(.system(size:12)).foregroundStyle(DeviceColor.muted).lineLimit(1)
                    }
                    Spacer()
                    if c.runKind == .write || c.runKind == .frame || c.phase == .hold {
                        Button {c.togglePause()} label:{
                            Label(c.phase == .hold ? "继续":"暂停",systemImage:c.phase == .hold ? "play.fill":"pause.fill")
                        }
                        .buttonStyle(DeviceButtonStyle(height:34))
                    }
                    Button {c.stop()} label:{
                        Label("紧急停止",systemImage:"stop.fill")
                    }
                    .buttonStyle(DeviceButtonStyle(tone:.warn,height:34))
                    .keyboardShortcut(".",modifiers:.command)
                }
            } else {
                if pickingReference {
                    DeviceNote(icon:"scope",text:"在左侧纸面选好 A 点后，点击「完成点选」。",color:DeviceColor.blue)
                } else if c.origin != nil && !matched {
                    DeviceNote(icon:"scope",text:"请按本页 A 点重新设零，上一页的定位不会套用。",color:DeviceColor.blue)
                } else if c.lastOK == .write {
                    HStack(spacing:6) {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(DeviceColor.green)
                        Text("本页书写完成 · 笔尖已抬起（可回 A 点或直接再写）")
                            .font(.system(size:12,weight:.medium)).foregroundStyle(DeviceColor.green)
                        Spacer()
                    }
                } else if let overlapNote {
                    DeviceNote(icon:"exclamationmark.triangle",text:overlapNote,color:DeviceColor.amber)
                }
                HStack(spacing:8) {
                    Button {c.quickTestDrop(tuning.penDrop)} label:{
                        Label("试落一次笔",systemImage:"arrow.down.to.line")
                    }
                    .buttonStyle(DeviceButtonStyle(height:30))
                    .disabled(!canMove)

                    Button {c.quickHoverFirstStroke(plan:plan)} label:{
                        Label("移到第一笔",systemImage:"dot.scope")
                    }
                    .buttonStyle(DeviceButtonStyle(height:30))
                    .help("抬笔悬空移到第一笔起笔处核对位置，不走空白边框")
                    .disabled(!canMove || !matched || plan.strokes.isEmpty)

                    Button {c.quickFrame(plan:plan)} label:{
                        Label("空走轮廓",systemImage:"viewfinder")
                    }
                    .buttonStyle(DeviceButtonStyle(height:30))
                    .help("沿实际笔迹凸包轮廓空走，避开空白四角抓夹（可选，可直接书写）")
                    .disabled(!canMove || !matched || c.waitingAtEnd || plan.bounds==nil)

                    Button {c.quickReturnA()} label:{
                        Label("回 A 点",systemImage:"arrow.uturn.backward")
                    }
                    .buttonStyle(DeviceButtonStyle(height:30))
                    .disabled(!canMove || !matched)

                    Spacer()

                    Button {logOpen.toggle()} label:{
                        Label("日志",systemImage:"terminal")
                    }
                    .buttonStyle(DeviceButtonStyle(height:30))
                    .popover(isPresented:$logOpen) {
                        VStack(alignment:.leading,spacing:8) {
                            Text("控制器记录").font(.headline)
                            ScrollView {
                                Text(c.log.isEmpty ? "等待连接…":c.log.joined(separator:"\n"))
                                    .font(.system(size:11,design:.monospaced)).textSelection(.enabled)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }
                            .defaultScrollAnchor(.bottom)
                        }
                        .padding(14).frame(width:420,height:280)
                    }
                }

                Button {
                    c.quickWrite(
                        plan:plan,
                        drop:tuning.penDrop,
                        feeds:tuning.customFeeds,
                        tempo:tuning.writingTempo,
                        parkAtLastStroke:tuning.parkAtLastStroke
                    )
                } label:{
                    Label("开始书写本页 · 预计 \(clockTime(eta))",systemImage:"pencil.tip")
                }
                .buttonStyle(DeviceButtonStyle(tone:.main,height:40,full:true))
                .disabled(!canWriteNow)
            }
        }
    }

    // MARK: - Helpers

    private func jogArrow(_ direction:String,_ hint:String,_ p:Pt)->some View {
        DeviceJogArrow(direction:direction,hint:hint,enabled:canMove) {
            guard canMove else {return false}
            c.streamlinedNudgePaper(p,xyRate:effectiveXYRate)
            return c.runKind == .jog
        }
        .frame(width:40,height:28)
    }

    private func refreshPorts() {
        ports=SerialPort.devices()
        if !ports.contains(path) {path=ports.first ?? ""}
    }

    private func connect() {
        c.connect(path:demo ? nil:path,baud:baud)
    }

    private func initialize() {
        refreshPorts()
        demo=c.isOpen ? c.simulated:ports.isEmpty
        if c.isOpen && !c.simulated {path=c.label}
        if c.connected && c.idle {
            if !c.armed {
                c.autoArmStreamlined(orientation:tuning.orientation)
            } else if c.paperOrientation != tuning.orientation {
                c.updateOrientationStreamlined(tuning.orientation)
            }
        }
        refreshETA()
    }

    private func refreshETA() {
        var p=c.profile
        if p.mode == .z {p.zDrop=tuning.penDrop}
        eta=Timeline(
            plan,
            p,
            anchor:ref.a,
            tempo:c.jinqianActive ? tuning.writingTempo:.original,
            parkAtLastStroke:tuning.parkAtLastStroke,
            customFeeds:c.jinqianActive ? tuning.customFeeds:nil
        ).total
    }
}
