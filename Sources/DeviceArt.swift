import SwiftUI
import AppKit

enum DeviceColor {
    static let ink = Color(red:0.10,green:0.13,blue:0.20)
    static let blue = Color(red:0.192,green:0.349,blue:0.859)
    static let muted = Color(red:0.34,green:0.39,blue:0.47)
    static let line = Color(red:0.87,green:0.89,blue:0.92)
    static let fog = Color(red:0.963,green:0.968,blue:0.977)
    static let paper = Color(red:0.937,green:0.948,blue:0.965)
    static let green = Color(red:0.022,green:0.48,blue:0.35)
    static let amber = Color(red:0.67,green:0.37,blue:0.04)
    static let red = Color(red:0.81,green:0.14,blue:0.18)
}

enum DeviceTone {case main,quiet,tinted,warn}
struct DeviceButtonStyle:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var tone:DeviceTone = .quiet
    var height:CGFloat=34
    var full=false
    func makeBody(configuration:Configuration)->some View {
        let solid = tone == .main || tone == .warn
        let bg:Color = switch tone {
        case .main: DeviceColor.blue
        case .quiet: .white
        case .tinted: DeviceColor.blue.opacity(0.09)
        case .warn: DeviceColor.red
        }
        return configuration.label
            .font(.system(size:13,weight:.semibold))
            .lineLimit(1).minimumScaleFactor(0.85)
            .padding(.horizontal,12)
            .frame(maxWidth:full ? .infinity:nil).frame(height:height)
            .foregroundStyle(solid ? .white : tone == .tinted ? DeviceColor.blue : DeviceColor.ink)
            .background(bg,in:RoundedRectangle(cornerRadius:9,style:.continuous))
            .overlay { RoundedRectangle(cornerRadius:9,style:.continuous).stroke(tone == .quiet ? DeviceColor.line:.clear,lineWidth:1) }
            .overlay { if configuration.isPressed {RoundedRectangle(cornerRadius:9).fill(Color.black.opacity(0.08))} }
            .contentShape(Rectangle())
            .opacity(enabled ? 1:0.38)
    }
}

struct DeviceNote:View {
    var icon:String="info.circle"
    let text:String
    var color:Color=DeviceColor.muted
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:7) {
            Image(systemName:icon).font(.system(size:12,weight:.medium))
            Text(text).font(.system(size:12)).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
        }.foregroundStyle(color).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct DeviceNumberField:View {
    var label:String
    @Binding var value:String
    var units:String=""
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).foregroundStyle(DeviceColor.muted).font(.system(size:11,weight:.medium))
            HStack(spacing:4) {
                TextField(label,text:$value).textFieldStyle(.plain).font(.system(size:13,weight:.medium,design:.monospaced)).foregroundStyle(DeviceColor.ink)
                if !units.isEmpty {Text(units).lineLimit(1).fixedSize().font(.system(size:11)).foregroundStyle(DeviceColor.muted)}
            }
            .padding(.horizontal,10).frame(height:31).background(DeviceColor.fog,in:RoundedRectangle(cornerRadius:7))
            .overlay{RoundedRectangle(cornerRadius:7).stroke(DeviceColor.line,lineWidth:0.8)}
        }.frame(maxWidth:.infinity)
    }
}

// Build the page preview only once. A serial acknowledgement must not retrace
// thousands of pen segments, including while the machine is moving.
final class DeviceArtwork:ObservableObject {
    let path:CGPath
    let bounds:Area?
    let hull:[Pt]
    let strokes:Glyph
    let first:Pt?
    init(_ plan:PagePlan) {
        let trace=CGMutablePath()
        for s in plan.strokes {
            if let a=s.first {trace.move(to:a.cg);for p in s.dropFirst(){trace.addLine(to:p.cg)}}
        }
        path=trace.copy() ?? trace
        bounds=plan.bounds; hull=plan.inkHull; strokes=plan.strokes; first=plan.strokes.first?.first
    }
    func strokeTip(at index:Int)->Pt? {
        guard !strokes.isEmpty else {return nil}
        let clamped=min(max(0, index), strokes.count-1)
        return strokes[clamped].last ?? strokes.last?.last
    }
    func subpath(lo:Int,hi:Int)->CGPath {
        let p=CGMutablePath()
        let start=max(0, lo), end=min(hi, strokes.count)
        guard start<end else {return p}
        for i in start..<end {
            let s=strokes[i]
            if let a=s.first { p.move(to:a.cg); for v in s.dropFirst() { p.addLine(to:v.cg) } }
        }
        return p
    }
}

private struct DevicePaperOriginKey:PreferenceKey {
    static var defaultValue:CGPoint = .zero
    static func reduce(value:inout CGPoint,nextValue:()->CGPoint) { value = nextValue() }
}

struct DevicePaper:View {
    var page:Manuscript
    var image:CGImage?
    let artwork:DeviceArtwork
    var refs:ReferencePair
    var second:Bool
    var captured:Bool
    var framed:Bool
    var writing:Bool
    var reuse:Bool
    var progress:Double
    var pickingReference:Bool=false
    var onPickPoint:((Pt)->Void)?=nil
    var onBeginPicking:(()->Void)?=nil
    var onFinishPicking:(()->Void)?=nil
    var completedStrokes:Int=0
    var totalStrokes:Int=0
    var liveTip:Pt?=nil
    var currentZoneName:String?=nil
    var remainingSeconds:Double?=nil
    var elapsedSeconds:Double=0
    var isPaused:Bool=false
    @State private var zoom:Double=1.0
    @State private var loupeEnabled:Bool=true
    @State private var hoverPaperPt:Pt?=nil
    @State private var paperOrigin:CGPoint = .zero
    private var isSingleCustom:Bool { refs.name == "自选参照点" && !second }
    private var code:String {
        if reuse {return "沿用固定格位"}
        if second {return refs.a == .zero ? "对准纸张右上角":"对准参考线右端"}
        return refs.name
    }
    @GestureState private var draggedPin:Pt?
    private var pin:Pt {second ? refs.b:(draggedPin ?? refs.a)}
    private func offsetA(_ delta:CGSize,scale:CGFloat)->Pt {
        Pt((refs.a.x+delta.width/scale).clamped(0,page.style.width),
           (refs.a.y+delta.height/scale).clamped(0,page.style.height))
    }
    private func dragPoint(_ v:DragGesture.Value,scale:CGFloat)->Pt? {
        guard !writing,!second,onPickPoint != nil else{return nil}
        let from=Pt(v.startLocation.x/scale,v.startLocation.y/scale)
        let destination:Pt
        if pickingReference {
            destination=Pt(v.location.x/scale,v.location.y/scale)
        } else {
            // The marker remains a drag handle after Done. A simple click never remaps A.
            guard from.dist(refs.a)*scale<=16,hypot(v.translation.width,v.translation.height)>=2 else{return nil}
            return offsetA(v.translation,scale:scale)
        }
        return Pt(destination.x.clamped(0,page.style.width),destination.y.clamped(0,page.style.height))
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                Image(systemName:"rectangle.portrait")
                Text("\(page.style.kind.rawValue)  ·  \(decimal(page.style.width)) × \(decimal(page.style.height)) mm").monospacedDigit()
                Spacer()
                if !writing {
                    HStack(spacing:4) {
                        Button {
                            loupeEnabled.toggle()
                        } label:{
                            HStack(spacing:3) {
                                Image(systemName:"magnifyingglass").font(.system(size:10,weight:.semibold))
                                Text("放大镜").font(.system(size:10.5,weight:loupeEnabled ? .bold:.medium))
                            }
                            .foregroundStyle(loupeEnabled ? DeviceColor.blue:DeviceColor.muted)
                            .padding(.horizontal,6).frame(height:20)
                            .background(loupeEnabled ? DeviceColor.blue.opacity(0.11):Color.clear,in:RoundedRectangle(cornerRadius:5))
                        }
                        .buttonStyle(.plain)
                        .help(loupeEnabled ? "关闭悬停放大镜":"开启悬停放大镜")
                        .padding(2)
                        .background(Color.white.opacity(0.8),in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(DeviceColor.line,lineWidth:0.7))

                        HStack(spacing:2) {
                            ForEach([1.0,2.0,3.0],id:\.self) { level in
                                let active=abs(zoom-level)<0.05
                                Button("\(Int(level))×") { zoom=level }
                                    .buttonStyle(.plain)
                                    .font(.system(size:10.5,weight:active ? .bold:.medium))
                                    .foregroundStyle(active ? DeviceColor.blue:DeviceColor.muted)
                                    .padding(.horizontal,5).frame(height:20)
                                    .background(active ? DeviceColor.blue.opacity(0.11):Color.clear,in:RoundedRectangle(cornerRadius:5))
                            }
                        }
                        .padding(2)
                        .background(Color.white.opacity(0.8),in:RoundedRectangle(cornerRadius:7))
                        .overlay(RoundedRectangle(cornerRadius:7).stroke(DeviceColor.line,lineWidth:0.7))
                    }
                } else {
                    Text("仅写新增笔迹").foregroundStyle(DeviceColor.muted)
                }
            }.font(.system(size:12,weight:.medium)).foregroundStyle(DeviceColor.ink).padding(.horizontal,16).frame(height:44)
            GeometryReader { geo in
                let baseK = max(0.2,min((geo.size.width-56)/page.style.width,(geo.size.height-48)/page.style.height))
                let k = baseK * zoom
                let w=page.style.width*k, h=page.style.height*k
                let canvasW=max(geo.size.width,w+48), canvasH=max(geo.size.height,h+44)
                let ox=(canvasW-w)/2, oy=(canvasH-h)/2
                let pos:CGPoint=CGPoint(x:ox+pin.x*k,y:oy+pin.y*k)
                let altPt:Pt=(second ? refs.a:refs.b)
                let alt:CGPoint=CGPoint(x:ox+altPt.x*k,y:oy+altPt.y*k)
                ZStack(alignment:.top) {
                    ScrollView([.horizontal,.vertical]) {
                        ZStack(alignment:.topLeading) {
                            Canvas { ctx,size in
                                let grid=max(10,k*10)
                                var lines=Path()
                                for n in -40...80 {
                                    let x=ox+CGFloat(n)*grid, y=oy+CGFloat(n)*grid
                                    if x>0 && x<size.width {lines.move(to:.init(x:x,y:0));lines.addLine(to:.init(x:x,y:size.height))}
                                    if y>0 && y<size.height {lines.move(to:.init(x:0,y:y));lines.addLine(to:.init(x:size.width,y:y))}
                                }
                                ctx.stroke(lines,with:.color(Color(red:0.825,green:0.85,blue:0.89)),lineWidth:0.48)
                            }.mask(LinearGradient(colors:[.clear,.black,.black,.clear],startPoint:.top,endPoint:.bottom))
                            ZStack(alignment:.topLeading) {
                                Rectangle().fill(Color.white)
                                    .shadow(color:DeviceColor.ink.opacity(0.12),radius:8,y:3)
                                    .overlay {if let image {Image(decorative:image,scale:1).resizable().interpolation(.high)}}
                                    .overlay {
                                        if pickingReference {
                                            Rectangle().stroke(DeviceColor.blue,lineWidth:1.8)
                                        }
                                    }
                            }
                            .frame(width:w,height:h)
                            .background(GeometryReader { g in
                                Color.clear.preference(key:DevicePaperOriginKey.self,value:g.frame(in:.named("devicePaperViewport")).origin)
                            })
                            .contentShape(Rectangle())
                            .onContinuousHover(coordinateSpace:.local) { phase in
                                guard !writing else { hoverPaperPt=nil; return }
                                switch phase {
                                case .active(let loc):
                                    let pt=Pt((loc.x/k).clamped(0,page.style.width),(loc.y/k).clamped(0,page.style.height))
                                    hoverPaperPt=pt
                                    if pickingReference || pt.dist(refs.a)*k<=16 {NSCursor.crosshair.set()} else {NSCursor.arrow.set()}
                                case .ended:
                                    hoverPaperPt=nil
                                    NSCursor.arrow.set()
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance:0,coordinateSpace:.local)
                                    .updating($draggedPin) { v,point,_ in
                                        point=dragPoint(v,scale:k)
                                    }
                                    .onEnded { v in
                                        guard let pt=dragPoint(v,scale:k) else{return}
                                        hoverPaperPt=pt
                                        onPickPoint?(pt)
                                    }
                            )
                            .acceptPaperActivationClicks()
                            .position(x:ox+w/2,y:oy+h/2)
                            Canvas { ctx,_ in
                                var line=Path()
                                line.move(to:.init(x:ox-5,y:oy+22));line.addLine(to:.init(x:ox-5,y:oy-5));line.addLine(to:.init(x:ox+22,y:oy-5))
                                ctx.stroke(line,with:.color(DeviceColor.ink.opacity(0.8)),style:.init(lineWidth:2,lineCap:.round,lineJoin:.round))
                                var pen=ctx
                                pen.translateBy(x:ox,y:oy);pen.scaleBy(x:k,y:k)
                                if writing && !artwork.strokes.isEmpty {
                                    let done=min(max(0,completedStrokes),artwork.strokes.count)
                                    pen.stroke(Path(artwork.path),with:.color(DeviceColor.ink.opacity(0.14)),style:.init(lineWidth:max(0.42,page.style.nib),lineCap:.round,lineJoin:.round))
                                    if done>0 {
                                        let finished=artwork.subpath(lo:0,hi:done)
                                        pen.stroke(Path(finished),with:.color(DeviceColor.ink),style:.init(lineWidth:max(0.5,page.style.nib),lineCap:.round,lineJoin:.round))
                                    }
                                    if done<artwork.strokes.count {
                                        let active=artwork.subpath(lo:done,hi:done+1)
                                        pen.stroke(Path(active),with:.color(DeviceColor.blue),style:.init(lineWidth:max(0.75,page.style.nib*1.45),lineCap:.round,lineJoin:.round))
                                    }
                                } else {
                                    pen.stroke(Path(artwork.path),with:.color(DeviceColor.blue.opacity(writing ? 1:0.76)),style:.init(lineWidth:max(0.42,page.style.nib),lineCap:.round,lineJoin:.round))
                                }
                                if artwork.hull.count>=3 && ((writing && framed) || pickingReference) {
                                    var hullPath=Path()
                                    hullPath.move(to:CGPoint(x:ox+artwork.hull[0].x*k,y:oy+artwork.hull[0].y*k))
                                    for p in artwork.hull.dropFirst() {
                                        hullPath.addLine(to:CGPoint(x:ox+p.x*k,y:oy+p.y*k))
                                    }
                                    hullPath.closeSubpath()
                                    let hullColor=framed ? DeviceColor.green:DeviceColor.blue.opacity(0.55)
                                    ctx.stroke(hullPath,with:.color(hullColor),style:.init(lineWidth:1,dash:[4,3]))
                                }
                                if !writing {
                                    if !isSingleCustom {
                                        var guide=Path()
                                        guide.move(to:pos);guide.addLine(to:alt)
                                        ctx.stroke(guide,with:.color(DeviceColor.blue.opacity(0.62)),style:.init(lineWidth:1.3,dash:[4,3]))
                                        ctx.fill(Path(ellipseIn:CGRect(x:alt.x-4,y:alt.y-4,width:8,height:8)),with:.color(.white))
                                        ctx.stroke(Path(ellipseIn:CGRect(x:alt.x-4,y:alt.y-4,width:8,height:8)),with:.color(DeviceColor.blue),lineWidth:1.4)
                                    }
                                    let color = captured && !second && draggedPin==nil ? DeviceColor.green:DeviceColor.blue
                                    ctx.fill(Path(ellipseIn:CGRect(x:pos.x-14,y:pos.y-14,width:28,height:28)),with:.color(color.opacity(0.14)))
                                    ctx.stroke(Path(ellipseIn:CGRect(x:pos.x-8,y:pos.y-8,width:16,height:16)),with:.color(color),lineWidth:1.7)
                                    var plus=Path()
                                    plus.move(to:.init(x:pos.x-12,y:pos.y));plus.addLine(to:.init(x:pos.x+12,y:pos.y))
                                    plus.move(to:.init(x:pos.x,y:pos.y-12));plus.addLine(to:.init(x:pos.x,y:pos.y+12))
                                    ctx.stroke(plus,with:.color(color),lineWidth:1.1)
                                    if (loupeEnabled || pickingReference), let hp=draggedPin ?? hoverPaperPt {
                                        let hx=ox+hp.x*k, hy=oy+hp.y*k
                                        let lensHalf:CGFloat=12
                                        let lensRect=CGRect(x:hx-lensHalf,y:hy-lensHalf,width:lensHalf*2,height:lensHalf*2)
                                        ctx.fill(Path(lensRect),with:.color(DeviceColor.blue.opacity(0.11)))
                                        ctx.stroke(Path(lensRect),with:.color(DeviceColor.blue.opacity(0.88)),lineWidth:1.0)
                                        var ret=Path()
                                        ret.move(to:.init(x:hx-7,y:hy));ret.addLine(to:.init(x:hx+7,y:hy))
                                        ret.move(to:.init(x:hx,y:hy-7));ret.addLine(to:.init(x:hx,y:hy+7))
                                        ctx.stroke(ret,with:.color(DeviceColor.red.opacity(0.85)),lineWidth:0.85)
                                    }
                                }
                            }
                            .allowsHitTesting(false)
                            if writing {
                                let tipPt=liveTip ?? artwork.strokeTip(at:min(completedStrokes,max(0,artwork.strokes.count-1)))
                                if let tipPt {
                                    let tx=ox+tipPt.x*k, ty=oy+tipPt.y*k
                                    let accent=isPaused ? DeviceColor.amber:DeviceColor.blue
                                    TimelineView(.animation(minimumInterval:1.0/24.0,paused:isPaused)) { tl in
                                        let t=(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:1.4))/1.4
                                        ZStack {
                                            Circle()
                                                .fill(accent.opacity((1-t)*0.36))
                                                .frame(width:10+18*t,height:10+18*t)
                                            Circle()
                                                .stroke(accent.opacity((1-t)*0.65),lineWidth:1.3)
                                                .frame(width:10+18*t,height:10+18*t)
                                            Circle()
                                                .fill(accent)
                                                .frame(width:8,height:8)
                                                .overlay(Circle().stroke(Color.white,lineWidth:1.5))
                                                .shadow(color:accent.opacity(0.45),radius:3,y:1)
                                        }
                                        .position(x:tx,y:ty)
                                    }
                                    .allowsHitTesting(false)
                                }
                            } else {
                                Text(second ? "B":"A").font(.system(size:11,weight:.bold,design:.rounded)).foregroundStyle(.white)
                                    .frame(width:22,height:22)
                                    .background(captured && !second && draggedPin==nil ? DeviceColor.green:DeviceColor.blue,in:Circle())
                                    .contentShape(Circle())
                                    .gesture(DragGesture(minimumDistance:2,coordinateSpace:.named("devicePaperViewport"))
                                        .updating($draggedPin) { v,point,_ in point=offsetA(v.translation,scale:k) }
                                        .onEnded { v in onPickPoint?(offsetA(v.translation,scale:k)) })
                                    .acceptPaperActivationClicks()
                                    .allowsHitTesting(!second && onPickPoint != nil && !pickingReference)
                                    .position(x:(pos.x+(second ? 19:-19)).clamped(13,canvasW-13),y:max(13,pos.y-19))
                            }
                        }
                        .frame(width:canvasW,height:canvasH)
                    }
                    if writing {
                        let accent=isPaused ? DeviceColor.amber:DeviceColor.blue
                        HStack(spacing:7) {
                            Circle().fill(accent).frame(width:7,height:7)
                            Text("\(isPaused ? "已暂停":"正在书写")\(currentZoneName.map { " · \($0)" } ?? "")")
                                .font(.system(size:11.5,weight:.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal,11).frame(height:27)
                        .background(accent.opacity(0.94),in:Capsule())
                        .shadow(color:accent.opacity(0.28),radius:4,y:2)
                        .padding(.top,8)
                    }
                    if !writing && (loupeEnabled || pickingReference), let hp=draggedPin ?? hoverPaperPt {
                        let loupeSize:CGFloat=138
                        let magK=max(4.2,k*3.0)
                        let vx=paperOrigin.x+hp.x*k, vy=paperOrigin.y+hp.y*k
                        let placeRight=vx<geo.size.width*0.52
                        let lx=(placeRight ? vx+22 : vx-loupeSize-22).clamped(10,max(10,geo.size.width-loupeSize-10))
                        let topMin:CGFloat=pickingReference ? 44 : 10
                        let ly=(vy-loupeSize/2).clamped(topMin,max(topMin,geo.size.height-loupeSize-10))
                        ZStack(alignment:.bottom) {
                            Canvas { ctx,size in
                                let cx=size.width/2, cy=size.height/2
                                ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(Color(red:0.90,green:0.92,blue:0.95)))
                                let paperRect=CGRect(x:cx-hp.x*magK,y:cy-hp.y*magK,width:page.style.width*magK,height:page.style.height*magK)
                                ctx.fill(Path(paperRect),with:.color(.white))
                                if let image {
                                    let resolved=ctx.resolve(Image(decorative:image,scale:1))
                                    ctx.draw(resolved,in:paperRect)
                                }
                                var pen=ctx
                                pen.translateBy(x:paperRect.origin.x,y:paperRect.origin.y)
                                pen.scaleBy(x:magK,y:magK)
                                pen.stroke(Path(artwork.path),with:.color(DeviceColor.blue.opacity(0.76)),style:.init(lineWidth:max(0.42,page.style.nib),lineCap:.round,lineJoin:.round))
                                let ax=paperRect.origin.x+pin.x*magK, ay=paperRect.origin.y+pin.y*magK
                                if ax > -14 && ax < size.width+14 && ay > -14 && ay < size.height+14 {
                                    let pinColor=captured && !second && draggedPin==nil ? DeviceColor.green:DeviceColor.blue
                                    ctx.stroke(Path(ellipseIn:CGRect(x:ax-6,y:ay-6,width:12,height:12)),with:.color(pinColor),lineWidth:1.5)
                                }
                                var hair=Path()
                                hair.move(to:.init(x:0,y:cy));hair.addLine(to:.init(x:cx-4,y:cy))
                                hair.move(to:.init(x:cx+4,y:cy));hair.addLine(to:.init(x:size.width,y:cy))
                                hair.move(to:.init(x:cx,y:0));hair.addLine(to:.init(x:cx,y:cy-4))
                                hair.move(to:.init(x:cx,y:cy+4));hair.addLine(to:.init(x:cx,y:size.height))
                                ctx.stroke(hair,with:.color(Color.black.opacity(0.18)),lineWidth:0.6)
                                var inner=Path()
                                inner.move(to:.init(x:cx-13,y:cy));inner.addLine(to:.init(x:cx-3.5,y:cy))
                                inner.move(to:.init(x:cx+3.5,y:cy));inner.addLine(to:.init(x:cx+13,y:cy))
                                inner.move(to:.init(x:cx,y:cy-13));inner.addLine(to:.init(x:cx,y:cy-3.5))
                                inner.move(to:.init(x:cx,y:cy+3.5));inner.addLine(to:.init(x:cx,y:cy+13))
                                ctx.stroke(inner,with:.color(pickingReference ? DeviceColor.red:DeviceColor.blue),lineWidth:1.25)
                                ctx.stroke(Path(ellipseIn:CGRect(x:cx-2.5,y:cy-2.5,width:5,height:5)),with:.color(pickingReference ? DeviceColor.red:DeviceColor.blue),lineWidth:1.2)
                            }
                            Text("\(pickingReference ? "点选 A · ":"")X \(decimal(hp.x,1)) · Y \(decimal(hp.y,1)) mm")
                                .font(.system(size:9.5,weight:.semibold,design:.monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal,6).frame(height:18)
                                .background(Color.black.opacity(0.68),in:Capsule())
                                .padding(.bottom,5)
                        }
                        .frame(width:loupeSize,height:loupeSize)
                        .clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
                        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).stroke(Color.white,lineWidth:2.2))
                        .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).stroke(pickingReference ? DeviceColor.blue:DeviceColor.ink.opacity(0.26),lineWidth:0.9))
                        .shadow(color:DeviceColor.ink.opacity(0.22),radius:10,y:4)
                        .position(x:lx+loupeSize/2,y:ly+loupeSize/2)
                        .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name:"devicePaperViewport")
                .onPreferenceChange(DevicePaperOriginKey.self) { paperOrigin=$0 }
                .onChange(of:pickingReference) { _,active in if !active { NSCursor.arrow.set() } }
                .onChange(of:writing) { _,isWriting in if isWriting { hoverPaperPt=nil; NSCursor.arrow.set() } }
                .onDisappear { NSCursor.arrow.set() }
            }
            HStack(spacing:10) {
                Image(systemName:writing ? "viewfinder" : "scope")
                    .font(.system(size:17,weight:.medium)).foregroundStyle(DeviceColor.blue)
                VStack(alignment:.leading,spacing:3) {
                    if writing {
                        Text(isPaused ? "书写已暂停":(currentZoneName.map { "正在书写 · \($0)" } ?? "正在书写本页"))
                            .font(.system(size:13,weight:.semibold)).lineLimit(1)
                        Text("第 \(completedStrokes) / \(max(totalStrokes,artwork.strokes.count)) 笔  ·  剩余约 \(clockTime(remainingSeconds ?? 0))")
                            .monospacedDigit()
                            .font(.system(size:11.5)).foregroundStyle(DeviceColor.muted).lineLimit(1)
                    } else {
                        Text(pickingReference ? "点击或拖动纸面定位 A 点":code).font(.system(size:13,weight:.semibold))
                        Text("左 \(decimal(pin.x,2)) · 上 \(decimal(pin.y,2)) mm")
                            .monospacedDigit().font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(DeviceColor.muted)
                    }
                }
                Spacer()
                if !writing && pickingReference,let onFinishPicking {
                    Button("完成点选",action:onFinishPicking).buttonStyle(.borderedProminent).controlSize(.small)
                } else if !writing && !second,let onBeginPicking {
                    Button("重选 A 点",action:onBeginPicking).controlSize(.small)
                        .help("点击纸面重新定位，或直接拖动 A 点微调")
                }
            }.foregroundStyle(DeviceColor.ink).padding(.horizontal,14).frame(height:60)
                .background(.white.opacity(0.93),in:RoundedRectangle(cornerRadius:11)).padding(.horizontal,18).padding(.bottom,16)
        }.background(DeviceColor.paper)
    }
}
