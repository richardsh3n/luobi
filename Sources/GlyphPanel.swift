import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum GlyphArchive {
    static func sample(_ line:Stroke)->Stroke {
        var points=Stroke()
        for point in line where point.x.isFinite && point.y.isFinite {
            let p=Pt(point.x.clamped(0,1),point.y.clamped(0,1))
            if (points.last?.dist(p) ?? 1)>0.002 {points.append(p)}
        }
        guard let first=points.first else{return []}
        if points.count==1 {return [first,Pt(first.x+(first.x>0.5 ? -0.018:0.018),first.y)]}
        let smooth=curve(reduceStroke(points,tolerance:0.0018))
        return reduceStroke(smooth,tolerance:0.0018)
    }
    static func validate(_ dict:Personal)throws {
        guard dict.keys.allSatisfy({$0.count==1 && $0.first?.isWhitespace==false && $0.first?.isNewline==false}) else {
            throw LuobiError("每个字形只能对应一个非空白字符。")
        }
        var page=Manuscript();page.personal=dict
        _=try page.checked()
        for list in dict.values {
            for shape in list {
                guard shape.allSatisfy({line in
                    guard let p=line.first else{return false}
                    return line.contains(where:{p.dist($0)>0.0001})
                }) else {throw LuobiError("字库包含没有长度的笔画，请检查后重试。")}
            }
        }
    }
    static func merge(_ data:Data,into original:Personal)throws->Personal {
        guard data.count<60*1024*1024 else{throw LuobiError("请将个人字库拆为小于 60 MB 的文件。")}
        let incoming=try JSONDecoder().decode(Personal.self,from:data)
        guard !incoming.isEmpty else{throw LuobiError("这个字库为空。")}
        try validate(incoming)
        var result=original
        for (key,variants) in incoming {
            var existing=result[key] ?? []
            for variant in variants where !existing.contains(variant) {
                guard existing.count<20 else{throw LuobiError("合并后「\(key)」会超过 20 种写法，未更改原字库。")}
                existing.append(variant)
            }
            result[key]=existing
        }
        try validate(result)
        return result
    }
}

private struct GlyphTrace:View {
    var lines:Glyph
    var color:Color=InkUI.ink
    var width:Double=0.014
    var body:some View {
        Canvas {ctx,size in
            var p=Path()
            for line in lines {
                for (i,pt) in line.enumerated() {
                    let q=CGPoint(x:pt.x*size.width,y:pt.y*size.height)
                    if i==0 {p.move(to:q)} else {p.addLine(to:q)}
                }
            }
            ctx.stroke(p,with:.color(color),style:.init(lineWidth:max(1.15,size.width*width),lineCap:.round,lineJoin:.round))
        }.allowsHitTesting(false)
    }
}

private struct GlyphRecorder:View {
    let char:String
    let model:Bool
    @Binding var lines:Glyph
    let didDraw:()->Void
    @GestureState private var active=false
    @State private var pending=Stroke()
    var body:some View {
        GeometryReader {box in
            let n=min(box.size.width,box.size.height)
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(.white)
                if model && char.count==1 {
                    Text(char).font(.system(size:n*0.8,weight:.light)).foregroundStyle(InkUI.blue.opacity(0.085))
                        .lineLimit(1).minimumScaleFactor(0.6).allowsHitTesting(false)
                }
                Canvas {ctx,size in
                    var a=Path()
                    for i in [0.125,0.875] {
                        a.move(to:.init(x:n*i,y:0));a.addLine(to:.init(x:n*i,y:n))
                        a.move(to:.init(x:0,y:n*i));a.addLine(to:.init(x:n,y:n*i))
                    }
                    ctx.stroke(a,with:.color(InkUI.blue.opacity(0.11)),lineWidth:0.7)
                    var b=Path()
                    b.move(to:.init(x:0,y:n/2));b.addLine(to:.init(x:n,y:n/2))
                    b.move(to:.init(x:n/2,y:0));b.addLine(to:.init(x:n/2,y:n))
                    b.move(to:.zero);b.addLine(to:.init(x:n,y:n))
                    b.move(to:.init(x:n,y:0));b.addLine(to:.init(x:0,y:n))
                    ctx.stroke(b,with:.color(InkUI.blue.opacity(0.22)),style:.init(lineWidth:0.85,dash:[5,4]))
                }.allowsHitTesting(false)
                GlyphTrace(lines:lines)
                if active {GlyphTrace(lines:[pending],color:InkUI.blue)}
            }
            .frame(width:n,height:n)
            .clipShape(RoundedRectangle(cornerRadius:12))
            .overlay{RoundedRectangle(cornerRadius:12).stroke(active ? InkUI.blue:InkUI.stroke,lineWidth:active ? 1.5:1)}
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .updating($active){_,v,_ in v=true}
                .onChanged {v in
                    let p=Pt((v.location.x/n).clamped(0,1),(v.location.y/n).clamped(0,1))
                    if pending.isEmpty {pending=[Pt((v.startLocation.x/n).clamped(0,1),(v.startLocation.y/n).clamped(0,1))]}
                    if let last=pending.last,last.dist(p)>0.002 && pending.count<12000 {pending.append(p)}
                }
                .onEnded {v in
                    let p=Pt(v.location.x/n,v.location.y/n)
                    let line=GlyphArchive.sample(pending+[p])
                    pending=[]
                    if line.count>=2 {lines.append(line);didDraw()}
                })
            .onChange(of:active){_,isActive in if !isActive {pending=[]}}
            .accessibilityLabel("手写方格，按住并拖动来录入一笔")
        }
    }
}

private enum GlyphDecision:Identifiable {
    case remove(Int),close,change(String),load(Int)
    var id:String {switch self {case .remove:return "remove";case .close:return "close";case .change:return "change";case .load:return "load"}}
}

struct GlyphPanel:View {
    @ObservedObject var s:Studio
    @State private var key=""
    @State private var shape=Glyph()
    @State private var redo=Glyph()
    @State private var selected:Int?
    @State private var showModel=true
    @State private var message=""
    @State private var failure=false
    @State private var ask:GlyphDecision?
    @State private var typed=""
    @State private var initialized=false
    @FocusState private var entering:Bool
    private var source:Personal {s.book.custom}
    private var variants:[Glyph] {source[key] ?? []}
    private var existing:[String] {source.keys.sorted()}
    private var pointCount:Int {shape.reduce(0){$0+$1.count}}
    private var missing:[String] {s.result.missingList.map(String.init).filter{source[$0]==nil}}
    private var dirty:Bool {
        if let selected,variants.indices.contains(selected){return shape != variants[selected]}
        return !shape.isEmpty
    }
    private var canSave:Bool {s.canEdit && key.count==1 && !shape.isEmpty && shape.count<=100 && pointCount<=4000 && (selected != nil || variants.count<20)}
    private func say(_ text:String,_ bad:Bool=false) {message=text;failure=bad}
    private func reset(_ glyph:String) {
        key=glyph;typed=glyph;shape=[];redo=[];selected=nil;entering=false;say("")
    }
    private func choose(_ glyph:String) {
        guard glyph.count==1,let ch=glyph.first,!ch.isWhitespace && !ch.isNewline else {
            say("请只输入一个汉字、字母或符号。",true);return
        }
        if glyph==key {entering=false;return}
        if dirty {ask = .change(glyph)} else {reset(glyph)}
    }
    private func readVariant(_ i:Int) {
        guard variants.indices.contains(i) else{return}
        selected=i;shape=variants[i];redo=[];say("正在编辑第 \(i+1) 种写法。")
    }
    private func close() {
        if dirty {ask = .close} else {s.panel=nil}
    }
    private func remove(_ index:Int) {
        guard variants.indices.contains(index),s.canEdit else{return}
        var list=variants;list.remove(at:index)
        s.mutate {book in if list.isEmpty {book.custom.removeValue(forKey:key)} else {book.custom[key]=list}}
        if selected==index {reset(key)}
        else if let i=selected,i>index {selected=i-1}
        say("已移除第 \(index+1) 种写法。")
    }
    private func save() {
        guard canSave else{return}
        var list=variants
        if list.enumerated().contains(where:{$0.offset != selected && $0.element==shape}) {say("这份写法已收录。",true);return}
        if let i=selected,list.indices.contains(i) {list[i]=shape} else {list.append(shape)}
        do {
            try GlyphArchive.validate([key:list])
            var next=s.book;next.custom[key]=list;_=try next.checked()
            let name=key
            s.mutate(refreshNow:true){$0.custom[name]=list}
            reset(name)
            say("已保存「\(name)」的 \(list.count) 种写法，可继续录入。")
        } catch {say(error.localizedDescription,true)}
    }
    private func loadJSON() {
        let picker=NSOpenPanel()
        picker.title="导入个人字库";picker.allowedContentTypes=[.json];picker.allowsMultipleSelection=false
        guard picker.runModal() == .OK,let u=picker.url else{return}
        do {
            let bytes=try u.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
            guard bytes<60*1024*1024 else{throw LuobiError("请将个人字库拆为小于 60 MB 的文件。")}
            let merged=try GlyphArchive.merge(Data(contentsOf:u),into:source)
            let old=source.values.reduce(0){$0+$1.count},new=merged.values.reduce(0){$0+$1.count}
            guard s.canEdit else{return}
            var next=s.book;next.custom=merged;_=try next.checked()
            s.mutate(refreshNow:true){$0.custom=merged}
            say("合并完成，新增 \(new-old) 种写法。")
        } catch {say("导入失败。"+error.localizedDescription,true)}
    }
    private func exportJSON() {
        let panel=NSSavePanel()
        panel.title="导出个人字库";panel.nameFieldStringValue="落笔个人字库.json";panel.allowedContentTypes=[.json]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do {
            let enc=JSONEncoder();enc.outputFormatting=[.sortedKeys]
            try enc.encode(source).write(to:url,options:.atomic)
            say("已导出 \(source.count) 个字。")
        } catch {say(error.localizedDescription,true)}
    }
    private func decision(_ which:GlyphDecision)->Alert {
        if case let .remove(i)=which {
            return Alert(title:Text("移除「\(key)」第 \(i+1) 种写法？"),message:Text("本报告将重新排版。最后一种写法移除后，若无内置字形，会显示缺字提示。"),primaryButton:.destructive(Text("移除")){remove(i)},secondaryButton:.cancel(Text("取消")))
        }
        return Alert(title:Text("放弃未保存的笔画？"),message:Text("这次手写的改动还没有加入字库。"),primaryButton:.destructive(Text("放弃")){
            switch which {
            case .close:s.panel=nil
            case .change(let key):reset(key)
            case .load(let i):readVariant(i)
            case .remove:break
            }
        },secondaryButton:.cancel(Text("保留")){typed=key})
    }
    var body:some View {
        VStack(spacing:0) {
            DialogTitle(symbol:"pencil.and.scribble",text:"个人字库",detail:"保存笔画顺序。重复出现的字会使用你录入的不同写法。",onClose:close)
                .padding(.horizontal,22).padding(.vertical,16)
            Hairline()
            HStack(alignment:.top,spacing:0) {
                VStack(alignment:.leading,spacing:13) {
                    HStack {
                        Text("手写「\(key)」").font(.system(size:15,weight:.semibold))
                        Spacer()
                        Toggle("淡字参考",isOn:$showModel).toggleStyle(.checkbox).font(.system(size:12)).foregroundStyle(InkUI.muted)
                    }
                    GlyphRecorder(char:key,model:showModel,lines:$shape){redo=[];say("")}.frame(width:326,height:326)
                    HStack(spacing:6) {
                        Text("\(shape.count) 笔").monospacedDigit().font(.system(size:12)).foregroundStyle(InkUI.muted)
                        Spacer()
                        LButton("arrow.uturn.backward","撤一笔",boxed:true,compact:true){
                            if let item=shape.popLast(){redo.append(item);say("")}
                        }.disabled(shape.isEmpty)
                        LButton("arrow.uturn.forward",boxed:true,compact:true){if let item=redo.popLast(){shape.append(item)}}.disabled(redo.isEmpty).help("恢复一笔")
                        LButton("arrow.counterclockwise","重写",boxed:true,compact:true){redo=shape.reversed();shape=[];say("")}.disabled(shape.isEmpty)
                    }
                }.padding(22).frame(width:370).background(InkUI.side)
                Hairline(vertical:true)
                VStack(alignment:.leading,spacing:14) {
                    Subhead("选择字符","本页缺字 \(missing.count)")
                    HStack(spacing:8) {
                        TextField("一个汉字、字母或符号",text:$typed).textFieldStyle(.plain).focused($entering)
                            .font(.system(size:16,weight:.medium)).onSubmit{choose(typed)}
                            .padding(.horizontal,10).frame(height:33).background(InkUI.wash,in:RoundedRectangle(cornerRadius:8))
                        LButton("arrow.right","切换",boxed:true){choose(typed)}.disabled(typed==key)
                    }
                    if !missing.isEmpty {glyphStrip(missing,warning:true)}
                    if !existing.isEmpty {
                        Subhead("已收录","\(existing.count) 字")
                        glyphStrip(existing)
                    }
                    Hairline()
                    Subhead("「\(key)」的写法","\(variants.count) / 20")
                    if variants.isEmpty {
                        NoteLine("在左边方格内按住鼠标或触控板拖动，松开结束一笔。点击可以写一个点。")
                    } else {
                        ScrollView(.horizontal,showsIndicators:true) {
                            HStack(spacing:9) {
                                ForEach(variants.indices,id:\.self) {i in
                                    Button {if dirty {ask = .load(i)} else {readVariant(i)}} label:{
                                        GlyphTrace(lines:variants[i]).frame(width:51,height:51).padding(6)
                                        .background(selected==i ? InkUI.sky:InkUI.side,in:RoundedRectangle(cornerRadius:9))
                                        .overlay{RoundedRectangle(cornerRadius:9).stroke(selected==i ? InkUI.blue:InkUI.stroke)}
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityLabel("编辑第 \(i+1) 种写法")
                                }
                            }.padding(1)
                        }.frame(height:72)
                        HStack(spacing:6) {
                            LButton("plus","新增写法",boxed:true,compact:true){
                                if dirty {ask = .change(key)} else{reset(key)}
                            }
                            if let i=selected {
                                LButton("trash","移除此写法",compact:true,destructive:true){ask = .remove(i)}
                            }
                            Spacer()
                        }
                    }
                    Spacer(minLength:0)
                    if pointCount>4000 || shape.count>100 {NoteLine("每种写法最多 100 笔、4,000 个采样点。请精简笔画。",warn:true)}
                    else if typed != key {NoteLine("点「切换」开始录入其他字符。",warn:true)}
                    else if !message.isEmpty {NoteLine(message,warn:failure)}
                    else {NoteLine("字库存入当前报告，导出后可合并到其他报告。")}
                }.padding(22).frame(width:366,alignment:.topLeading)
            }.frame(height:443)
            Hairline()
            HStack(spacing:8) {
                LButton("square.and.arrow.down","导入字库",boxed:true,action:loadJSON)
                LButton("square.and.arrow.up","导出",boxed:true,action:exportJSON).disabled(source.isEmpty)
                Spacer()
                LButton("","完成",boxed:true,action:close)
                LButton("checkmark",selected==nil ? "保存新写法":"更新写法",strong:true,action:save)
                    .disabled(!canSave || typed != key || !dirty)
                    .keyboardShortcut(.return,modifiers:[.command])
            }.padding(.horizontal,22).frame(height:62)
        }.frame(width:737)
            .foregroundStyle(InkUI.ink).background(.white).tint(InkUI.blue).environment(\.colorScheme,.light)
            .interactiveDismissDisabled(dirty)
            .onAppear {
                guard !initialized else{return}
                initialized=true
                let seed=String(s.seedGlyph.prefix(1))
                reset(seed.isEmpty ? (missing.first ?? existing.first ?? "的"):seed)
            }
            .alert(item:$ask,content:decision)
    }
    private func glyphStrip(_ list:[String],warning:Bool=false)->some View {
        ScrollView(.horizontal,showsIndicators:false) {
            LazyHStack(spacing:7) {
                ForEach(list,id:\.self) {k in
                    Button {choose(k)} label:{
                        Text(k).font(.system(size:15,weight:.medium)).lineLimit(1).minimumScaleFactor(0.5)
                            .frame(width:32,height:32)
                            .foregroundStyle(k==key ? Color.white:warning ? InkUI.orange:InkUI.ink)
                            .background(k==key ? InkUI.blue:warning ? InkUI.orange.opacity(0.08):InkUI.wash,in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain)
                }
            }
        }.frame(height:33)
    }
}
