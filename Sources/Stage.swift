import SwiftUI

struct PaperStage:View {
    @ObservedObject var s:Studio
    @State private var pinch=1.0
    var body:some View {
        VStack(spacing:0) {
            StageTools(s:s)
            Hairline()
            GeometryReader{ geo in
                let f=s.doc.style
                let scale=max(0.1,min((geo.size.width-62)/f.width,(geo.size.height-54)/f.height))*s.zoom*pinch
                let w=f.width*scale,h=f.height*scale
                ZStack {
                    InkUI.surface
                    Canvas{context,size in
                        var path=Path()
                        for i in stride(from:CGFloat(12),to:size.width,by:20) {
                            for j in stride(from:CGFloat(12),to:size.height,by:20){path.addEllipse(in:.init(x:i,y:j,width:1.25,height:1.25))}
                        }
                        context.fill(path,with:.color(Color(rgb:0xB9C1D0).opacity(0.66)))
                    }
                    ScrollView([.vertical,.horizontal]){
                        VStack(spacing:0) {
                            PaperFace(s:s,playback:s.progress,scale:scale).frame(width:w,height:h)
                                .shadow(color:.black.opacity(0.06),radius:2,x:0,y:1)
                                .shadow(color:Color(rgb:0x344052).opacity(0.14),radius:12,x:1,y:6)
                        }.frame(width:max(geo.size.width,w+56),height:max(geo.size.height,h+48))
                    }
                    .simultaneousGesture(MagnifyGesture().onChanged{v in pinch=v.magnification.clamped(0.6,3)}.onEnded{v in
                        s.zoom=(s.zoom*v.magnification).clamped(0.65,5);pinch=1
                    })
                    .overlay(alignment:.bottomLeading){
                        HStack(spacing:4){
                            LButton("minus",compact:true){s.zoom=max(0.65,s.zoom/1.25)}.help("缩小")
                            Button(abs(s.zoom-1)<0.01 ? "适合窗口":"\(Int((s.zoom*100).rounded()))%"){s.zoom=1}
                                .font(.system(size:11.5,weight:.medium).monospacedDigit()).buttonStyle(.plain).frame(minWidth:43)
                            LButton("plus",compact:true){s.zoom=min(5,s.zoom*1.25)}.help("放大")
                        }.padding(.horizontal,3).padding(.vertical,2).background(.white.opacity(0.97),in:RoundedRectangle(cornerRadius:9))
                            .overlay(RoundedRectangle(cornerRadius:9).stroke(InkUI.stroke))
                            .shadow(color:.black.opacity(0.045),radius:4,y:2).padding(12)
                    }
                    .overlay(alignment:.bottomTrailing){
                        HStack(spacing:3) {
                            LButton("chevron.left",compact:true){s.turn(-1)}.disabled(s.current==0 && s.sub==0)
                            Text(s.result.pages.count>1 ? "分张 \(s.sub+1)/\(s.result.pages.count)":"\(s.current+1) / \(s.book.pages.count)")
                                .font(.system(size:11.5,weight:.medium).monospacedDigit())
                            LButton("chevron.right",compact:true){s.turn(1)}.disabled(s.current==s.book.pages.count-1 && s.sub==s.result.pages.count-1)
                        }.padding(2).background(.white.opacity(0.97),in:RoundedRectangle(cornerRadius:9)).shadow(color:.black.opacity(0.05),radius:3,y:2).padding(12)
                    }
                    if !s.showBackdrop && s.showInk && s.background != nil && s.tool == .pointer {
                        HStack(spacing:5){
                            Image(systemName:"pencil.tip")
                            Text("仅笔迹")
                            Divider().frame(height:11)
                            Button("对照原纸"){s.toggleBackdrop()}.buttonStyle(.plain).foregroundStyle(InkUI.blue)
                        }.font(.system(size:11.5,weight:.medium)).padding(.horizontal,11).padding(.vertical,7)
                            .background(.white,in:Capsule()).shadow(color:.black.opacity(0.07),radius:5,y:2)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(10)
                    }
                    if !s.showInk {
                        VStack {
                            Button("只看原纸  ·  显示笔迹"){s.showInk=true}
                                .font(.system(size:12,weight:.medium)).buttonStyle(.borderedProminent)
                            Spacer()
                        }.padding(.top,10)
                    }
                    if s.tool != .pointer {
                        VStack{
                            HStack(spacing:6){
                                Image(systemName:s.tool.image)
                                Text(s.tool == .reference ? (s.referenceA==nil ? "点选纸上任意参照点 A（如横线左端、字首笔画）":"拖动 A 点微调，点「完成」或另选 B 点校偏"):s.tool == .pencil ? "在纸上画一笔":"拖动框选"+s.tool.rawValue+"区域")
                                if s.tool == .reference && s.referenceA != nil {
                                    Button("完成"){s.finishSingleReference()}
                                        .buttonStyle(.plain)
                                        .fontWeight(.bold)
                                        .padding(.horizontal,8).padding(.vertical,2)
                                        .background(.white.opacity(0.24),in:Capsule())
                                }
                                Button("取消"){s.setTool(.pointer)}.buttonStyle(.plain).opacity(0.8)
                            }.font(.system(size:12,weight:.medium)).foregroundStyle(.white).padding(.horizontal,12).padding(.vertical,8).background(InkUI.blue,in:Capsule())
                            Spacer()
                        }.padding(.top,10)
                    }
                }.clipped()
            }
            Hairline()
            TransportStrip(s:s,playback:s.progress)
        }
    }
}
struct StageTools:View {
    @ObservedObject var s:Studio
    var body:some View {
        ViewThatFits(in:.horizontal) {
            menu(labels:true)
            menu(labels:false)
        }.padding(.horizontal,12).frame(height:46).background(Color.white)
    }
    func menu(labels:Bool)->some View {
        HStack(spacing:2){
            ForEach(PaperTool.allCases,id:\.self){ tool in
                if tool == .reference {Hairline(vertical:true).frame(height:17).padding(.horizontal,4)}
                LButton(tool.image,labels && [.text,.table,.plot,.formula,.reference].contains(tool) ? tool.rawValue:"",selected:s.tool==tool,compact:true){s.setTool(tool)}.help(tool.rawValue)
            }
            Spacer(minLength:8)
            LButton(s.showBackdrop ? "square.on.square":"pencil.tip",labels ? (s.showBackdrop ? "对照":"仅笔迹"):"",selected:s.background != nil || !s.showBackdrop,compact:true){s.toggleBackdrop()}.help(s.showBackdrop ? "只看实际要写的笔迹 ⌘B":"叠加原纸核对位置 ⌘B").disabled(s.background==nil && s.doc.style.paper == .blank && s.showBackdrop)
            LButton("rectangle.dashed",selected:s.displayZones,compact:true){s.displayZones.toggle()}.help("显示填写区域")
            LButton("point.topleft.down.to.point.bottomright.curvepath",selected:s.showTravel,compact:true){s.showTravel.toggle()}.help("显示抬笔空移")
            LButton("arrow.up.left.and.arrow.down.right",compact:true){s.zoom=1}.help("适合窗口")
        }
    }
}
struct TransportStrip:View {
    @ObservedObject var s:Studio
    @ObservedObject var playback:Playback
    var body:some View {
        VStack(spacing:9) {
            HStack(spacing:9){
                Button{s.showInk=true;playback.toggle(s.timeline.total)}label:{
                    Image(systemName:playback.playing ? "pause.fill":"play.fill").font(.system(size:11,weight:.bold)).foregroundStyle(Color.white)
                        .frame(width:28,height:28).background(InkUI.ink,in:Circle())
                }.buttonStyle(.plain).help("预演本页轨迹").disabled(!s.ready || s.page.strokes.isEmpty)
                Button{playback.reset()}label:{Image(systemName:"backward.end.fill").font(.system(size:12))}.buttonStyle(.plain).help("结束预演并显示全页")
                Text("预演").font(.system(size:12,weight:.medium))
                Slider(value:Binding(get:{playback.fraction},set:{playback.stop();playback.fraction=$0}),in:0...1).controlSize(.small).disabled(!s.ready || s.page.strokes.isEmpty)
                Text(clockTime(playback.fraction*s.timeline.total)).font(.system(size:12,design:.monospaced))
                Menu("\(Int(playback.rate))×") {
                    ForEach([1,5,10,20,40,80,160],id:\.self){r in Button("\(r)×"){playback.rate=Double(r)}}
                }.menuStyle(.borderlessButton).fixedSize()
            }
            HStack(spacing:11) {
                Text("\(s.page.count) 字")
                Text("\(s.page.strokes.count) 笔")
                Text("落笔 \(decimal(s.page.ink/1000,2)) m")
                Spacer(minLength:3)
                Label("估时 "+clockTime(s.timeline.total),systemImage:"clock").help("按当前速度、轨迹长度和抬落笔时间估算，实机加减速和串口延迟会延长用时。")
            }.font(.system(size:11.5).monospacedDigit()).foregroundStyle(InkUI.muted)
        }.padding(.horizontal,17).padding(.vertical,12).background(.white)
    }
}

extension View {
    // Returning from a report editor should let the first click position the pen.
    @ViewBuilder func acceptPaperActivationClicks() -> some View {
        if #available(macOS 15.0, *) { self.allowsWindowActivationEvents() } else { self }
    }
}

struct PaperFace:View {
    @ObservedObject var s:Studio
    @ObservedObject var playback:Playback
    let scale:Double
    @State private var previewRect:Area?
    @State private var moving:Zone?
    @State private var resize=false
    @State private var raw=Stroke()
    @State private var dragStarted=false
    @GestureState private var referencePreview:Pt?
    private func adjustsA(_ v:DragGesture.Value)->Bool {
        guard let a=s.referenceA else{return false}
        return point(v.startLocation).dist(a)*scale<=14 && hypot(v.translation.width,v.translation.height)>=2
    }
    private func point(_ p:CGPoint)->Pt {Pt((p.x/scale).clamped(0,s.doc.style.width),(p.y/scale).clamped(0,s.doc.style.height))}
    private func zone(at pt:Pt)->Zone? {
        s.doc.zones.reversed().first(where:{$0.area.contains(pt,slop:0.3)})
    }
    private func begin(_ value:DragGesture.Value) {
        let a=point(value.startLocation),b=point(value.location)
        if s.tool == .reference{return}
        if s.tool == .pencil {
            if (raw.last?.dist(b) ?? 10)>0.09{raw.append(b)}
            return
        }
        if !dragStarted {
            dragStarted=true
            if s.tool == .pointer {
                if let current=s.zone, a.dist(Pt(current.area.right,current.area.bottom))*scale<11 {
                    moving=current;resize=true
                } else {moving=zone(at:a);resize=false}
                s.selectZone(moving?.id)
            }
        }
        if s.tool == .pointer {
            guard let z=moving,a.dist(b)*scale>2 else{return}
            var r=z.area
            if resize { r.w=(r.w+b.x-a.x).clamped(3,s.doc.style.width-r.x);r.h=(r.h+b.y-a.y).clamped(3,s.doc.style.height-r.y) }
            else { r.x=(r.x+b.x-a.x).clamped(0,s.doc.style.width-r.w);r.y=(r.y+b.y-a.y).clamped(0,s.doc.style.height-r.h) }
            previewRect=r
        } else {previewRect=Area(x:min(a.x,b.x),y:min(a.y,b.y),w:abs(a.x-b.x),h:abs(a.y-b.y))}
    }
    private func end(_ v:DragGesture.Value) {
        defer{dragStarted=false;previewRect=nil;moving=nil;resize=false;raw=[]}
        if s.tool == .reference {
            if adjustsA(v) {s.moveReferenceA(point(v.location))}
            else {s.setReference(point(v.location))}
            return
        }
        if s.tool == .pencil {
            guard raw.count>1 else{return}
            let box=Area(x:0,y:0,w:s.doc.style.width,h:s.doc.style.height)
            let l=reduceStroke(raw,tolerance:0.04)
            let xs=l.map(\.x),ys=l.map(\.y)
            let w=max(3,(xs.max() ?? 1)-(xs.min() ?? 0)),h=max(3,(ys.max() ?? 1)-(ys.min() ?? 0))
            let r=Area(x:min(box.w-w,xs.min() ?? 0),y:min(box.h-h,ys.min() ?? 0),w:w,h:h)
            s.addZone(r,kind:.drawing,manual:[l.map{Pt((($0.x-r.x)/r.w).clamped(0,1),(($0.y-r.y)/r.h).clamped(0,1))}]);return
        }
        if let r=previewRect {
            if let moving {s.moveZone(moving.id,r)}
            else if r.w>=3 && r.h>=3 {s.addZone(r,kind:s.tool.kind)}
            else{s.toast("请拖出一个至少 3 × 3 mm 的区域。")}
        }
    }
    var body:some View {
        ZStack(alignment:.topLeading){
            Color.white
            if s.showBackdrop,let img=s.background {
                Image(decorative:img,scale:1).resizable().interpolation(.high).frame(width:s.doc.style.width*scale,height:s.doc.style.height*scale)
            }
            Canvas{ctx,size in
                draw(&ctx,size)
            }
            if s.markingStart && s.showInk && s.showBackdrop && playback.fraction>=1,let p=s.page.strokes.first?.first {
                let a=s.doc.defaultRef.a
                marker(a,"A · 对纸",InkUI.blue,above:a.y>17 && a.y<=p.y)
                marker(p,"第一笔",InkUI.green,above:p.y>17 && (p.y<a.y || p.y-a.y>28 || p.y>s.doc.style.height-17))
            }
            if s.showInk,let zone=s.zone,s.tool == .pointer,previewRect==nil {
                let a=zone.area
                Text(zone.name).lineLimit(1).font(.system(size:10,weight:.semibold)).foregroundStyle(.white)
                    .padding(.horizontal,6).padding(.vertical,3).background(InkUI.blue,in:RoundedRectangle(cornerRadius:4))
                    .offset(x:min(a.x*scale,max(0,s.doc.style.width*scale-112)),y:max(0,a.y*scale-20))
            }
        }.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .updating($referencePreview) {v,preview,_ in
                    if s.tool == .reference && (s.referenceA==nil || adjustsA(v)) {preview=point(v.location)}
                }.onChanged(begin).onEnded(end))
            .acceptPaperActivationClicks()
            .accessibilityLabel("第 \(s.current+1) 页笔迹预览")
    }
    // These are transient view annotations. They never enter the page plan.
    @ViewBuilder private func marker(_ p:Pt,_ title:String,_ color:Color,above:Bool)->some View {
        let x=p.x*scale,y=p.y*scale
        let width=s.doc.style.width*scale,height=s.doc.style.height*scale
        let marginMark=title=="第一笔" && x>=61 && x<=width*0.32
        let left=marginMark ? x-36:(x>width-80 ? x-42:x+39)
        let top=marginMark ? y:y+(above ? (title=="第一笔" ? -34:-19):19)
        Group {
            Circle().fill(color).frame(width:7,height:7).overlay(Circle().stroke(.white,lineWidth:1.3))
                .background(Circle().fill(color.opacity(0.19)).frame(width:20,height:20))
                .position(x:x,y:y)
            Text(title).fixedSize().font(.system(size:11.5,weight:.semibold)).foregroundStyle(.white)
                .padding(.vertical,4).padding(.horizontal,marginMark ? 6:9).background(color,in:Capsule())
                .shadow(color:.black.opacity(0.12),radius:2,y:1)
                .position(x:left.clamped(marginMark ? 27:39,max(39,width-39)),y:top.clamped(13,max(13,height-13)))
        }.allowsHitTesting(false)
    }
    private func draw(_ context:inout GraphicsContext,_ bounds:CGSize) {
        let doc=s.doc,f=doc.style,plan=s.page
        var c=context
        c.scaleBy(x:scale,y:scale)
        if s.showBackdrop && f.paper != .blank {
            let box=f.body
            var paper=Path()
            let n=Typesetter.capacity(box.h,f.size,f.pitch)
            let yPad=min(max(0,(f.pitch-f.size)*0.56),max(0,box.h-Double(n-1)*f.pitch-f.size))
            for i in 0..<n {
                let y=box.y+yPad+f.size+Double(i)*f.pitch
                paper.move(to:Pt(box.x,y).cg);paper.addLine(to:Pt(box.right,y).cg)
            }
            if f.paper == .grid {
                for x in stride(from:box.x,through:box.right,by:f.size+f.gap) {
                    paper.move(to:Pt(x,box.y).cg);paper.addLine(to:Pt(x,box.bottom).cg)
                }
            }
            c.stroke(paper,with:.color(Color(rgb:0xA5C1DE).opacity(0.78)),lineWidth:0.55/scale)
        }
        guard s.showInk else{return}
        if s.showTravel {c.stroke(Path(s.trail),with:.color(InkUI.orange.opacity(0.5)),style:.init(lineWidth:0.55/scale,dash:[2/scale,2/scale]))}
        let pen=StrokeStyle(lineWidth:max(0.52/scale,f.nib),lineCap:.round,lineJoin:.round)
        let ink=Color(rgb:0x101725)
        if playback.fraction>=1 {c.stroke(Path(s.ink),with:.color(ink),style:pen)}
        else {
            let t=s.timeline.total*playback.fraction
            let n=s.timeline.completed(at:t)
            c.stroke(Path(s.ink),with:.color(ink.opacity(0.095)),style:pen)
            c.stroke(Path(PlotDrawing.inkPath(plan.strokes,hi:n)),with:.color(ink),style:pen)
            let last=n>0 && n<=plan.strokes.count ? plan.strokes[n-1].last ?? s.timeline.anchor:s.timeline.anchor
            var tip=last
            if n<plan.strokes.count && n<s.timeline.start.count {
                let line=plan.strokes[n]
                if t<s.timeline.start[n],let dest=line.first {
                    let start=n>0 ? s.timeline.end[n-1]:0
                    tip=last+(dest-last)*((t-start)/max(1e-9,s.timeline.start[n]-start)).clamped(0,1)
                } else {
                    var d=(t-s.timeline.start[n])*s.controller.profile.writeFeed/60
                    var path=Path()
                    tip=line.first ?? last;path.move(to:tip.cg)
                    for next in line.dropFirst(){
                        let distance=tip.dist(next)
                        if distance>d {tip=tip+(next-tip)*(d/max(1e-9,distance));path.addLine(to:tip.cg);break}
                        d-=distance;tip=next;path.addLine(to:tip.cg)
                    }
                    c.stroke(path,with:.color(InkUI.blue),style:pen)
                }
            } else if let end=s.timeline.end.last {tip=last+(s.timeline.anchor-last)*((t-end)/max(1e-9,s.timeline.total-end)).clamped(0,1)}
            let r=3.6/scale
            c.fill(Path(ellipseIn:CGRect(x:tip.x-r,y:tip.y-r,width:r*2,height:r*2)),with:.color(InkUI.blue))
        }
        if s.showBackdrop && !s.overlaps.isEmpty {
            let r=max(1.85,5/scale)
            for pt in s.overlaps {
                let ring=Path(ellipseIn:CGRect(x:pt.x-r,y:pt.y-r,width:2*r,height:2*r))
                c.stroke(ring,with:.color(InkUI.orange.opacity(0.85)),lineWidth:1.5/scale)
            }
        }
        for item in plan.missing {
            c.stroke(Path(CGRect(x:item.at.x,y:item.at.y,width:item.width,height:item.size)),with:.color(InkUI.red),lineWidth:1.2/scale)
        }
        for z in doc.zones {
            let active=s.focus==z.id
            let empty=plan.ranges[z.id]?.isEmpty ?? true
            guard active || s.displayZones || (!s.markingStart && s.showBackdrop && empty && !s.book.sample && z.enabled) else{continue}
            let a=z.area.rect
            let color=z.enabled ? InkUI.blue:InkUI.dim
            c.fill(Path(a),with:.color(color.opacity(active ? 0.052:0.028)))
            c.stroke(Path(a),with:.color(color.opacity(active ? 1:0.55)),style:.init(lineWidth:(active ? 1.3:0.8)/scale,dash:active ? []:[3/scale,2/scale]))
            if active {
                let r=3.6/scale
                for pt in [CGPoint(x:a.minX,y:a.minY),CGPoint(x:a.maxX,y:a.minY),CGPoint(x:a.minX,y:a.maxY),CGPoint(x:a.maxX,y:a.maxY)] {
                    let p=Path(roundedRect:CGRect(x:pt.x-r,y:pt.y-r,width:r*2,height:r*2),cornerRadius:1/scale)
                    c.fill(p,with:.color(.white));c.stroke(p,with:.color(color),lineWidth:1/scale)
                }
            }
        }
        if let r=previewRect {c.stroke(Path(r.rect),with:.color(InkUI.blue),style:.init(lineWidth:1.3/scale,dash:[3/scale,2/scale]))}
        if !raw.isEmpty {c.stroke(Path(PlotDrawing.inkPath([raw])),with:.color(ink),style:pen)}
        if s.tool == .reference || s.displayZones {
            let singleCustom = doc.defaultRef.name == "自选参照点" && s.referenceA == nil
            let a=referencePreview ?? s.referenceA ?? doc.defaultRef.a
            let points = singleCustom || s.referenceA != nil || referencePreview != nil ? [a] : [a,doc.defaultRef.b]
            for p in points {
                let r=4/scale
                c.fill(Path(ellipseIn:.init(x:p.x-r,y:p.y-r,width:r*2,height:r*2)),with:.color(InkUI.blue))
            }
        }
    }
}
