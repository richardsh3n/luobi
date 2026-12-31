import SwiftUI

/// A snapshot of the eligible characters. Entries in the writer's own
/// dictionary (including an older, page-local dictionary) always win.
private struct AIReviewIndex {
    let all:[String]
    let inBook:[String]
    let original:Set<String>
    let counts:[String:Int]
    let passages:[String]
    let available:Set<String>

    init(_ book:Notebook,forms:Personal) {
        var own=Set(book.custom.keys)
        var lines=[String]()
        for page in book.pages {
            own.formUnion(page.personal.keys)
            if page.zones.isEmpty {lines.append(page.text)}
            else {lines += page.zones.filter{$0.enabled && $0.kind == .text}.map(\.text)}
        }
        original=own
        passages=lines
        let eligible=Set(forms.compactMap { key,values -> String? in
            guard !own.contains(key),key.count==1,let c=key.first,WritingCoverage.chinese(c),
                  values.prefix(2).contains(where:{!$0.isEmpty}) else{return nil}
            return key
        })
        available=eligible
        let summary=WritingCoverage(book)
        let used=summary.frequency.filter{eligible.contains(String($0.key))}
        let frequency=Dictionary(uniqueKeysWithValues:used.map{(String($0.key),$0.value)})
        counts=frequency
        let ordered=frequency.keys.sorted{
            let a=frequency[$0] ?? 0,b=frequency[$1] ?? 0
            return a==b ? $0<$1 : a>b
        }
        inBook=ordered
        all=ordered+eligible.subtracting(ordered).sorted()
    }

    func snippet(_ key:String)->String {
        guard let letter=key.first else{return ""}
        if counts[key] != nil {
            for passage in passages {
                guard let i=passage.firstIndex(of:letter) else{continue}
                let left=passage[..<i].suffix(6)
                let right=passage[i...].prefix(13-left.count)
                return String((left+right).map{$0.isNewline ? " ":$0})
            }
        }
        return String(repeating:key,count:3)
    }
}

/// Changes remain local until the user accepts the selection. The outer
/// writer panel decides when to apply its pending model to the notebook.
struct AIReview:View {
    private let index:AIReviewIndex
    private let choices:PenAlternatives
    private let initial:Format
    private let personal:Personal
    private let onCancel:()->Void
    private let onApply:(PenAlternatives)->Void
    @State private var picks:[String:Int]
    @State private var query=""
    @State private var scope:Int
    @State private var focus:String?
    @FocusState private var editing:Bool

    init(s:Studio,choices:PenAlternatives,model:HandTraits?=nil,
         onCancel:@escaping ()->Void,onApply:@escaping (PenAlternatives)->Void) {
        let catalog=AIReviewIndex(s.book,forms:choices.forms)
        self.index=catalog
        self.choices=choices
        self.onCancel=onCancel
        self.onApply=onApply
        var f=s.doc.style
        var hand=model ?? f.hand ?? HandTraits(count:0,width:1,height:1,lean:0,slope:0,variation:f.variation,base:f.face ?? .kai)
        hand.alternatives=nil
        f.hand=hand;f.face=hand.base;f.useTraits=true;f.usePersonal=true
        self.initial=f
        self.personal=s.book.custom.merging(s.doc.personal){a,_ in a}
        _picks=State(initialValue:choices.picks.filter{key,value in
            guard catalog.available.contains(key),(0...1).contains(value),let list=choices.forms[key],
                  list.indices.contains(value) else{return false}
            return !list[value].isEmpty
        })
        _scope=State(initialValue:catalog.inBook.isEmpty ? 1:0)
    }
    private var results:[String] {
        if !query.isEmpty {
            var seen=Set<String>()
            return query.prefix(160).compactMap{
                let key=String($0)
                return index.available.contains(key) && seen.insert(key).inserted ? key:nil
            }
        }
        switch scope {
        case 0:return index.inBook
        case 2:return index.all.filter{picks[$0] != nil}
        default:return index.all
        }
    }
    private var emptyNote:String {
        if !query.isEmpty {
            if query.contains(where:{index.original.contains(String($0))}) {return "已收录本人原字，会优先使用原字。"}
            return "没有找到这个字的候选写法。"
        }
        if scope==2 {return "还没有选择其他写法。"}
        if scope==0 {return "本册正文里没有可替换的字。"}
        return "这份档案暂无可选写法。"
    }
    private func row(_ key:String,active:Bool)->some View {
        Button {editing=false;focus=key} label:{
            HStack(spacing:9){
                Text(key).font(.system(size:19,weight:.medium)).frame(width:23)
                Text(index.counts[key].map{"\($0) 次"} ?? "册外")
                    .font(.system(size:11.5).monospacedDigit()).foregroundStyle(active ? InkUI.blue:InkUI.muted)
                Spacer(minLength:2)
                if let value=picks[key] {
                    Text(value==0 ? "写法一":"写法二").font(.system(size:10.5,weight:.medium))
                        .foregroundStyle(InkUI.blue).padding(.horizontal,6).padding(.vertical,3)
                        .background(active ? .white:InkUI.sky,in:RoundedRectangle(cornerRadius:4))
                }
            }.padding(.horizontal,10).frame(height:36)
                .foregroundStyle(active ? InkUI.blue:InkUI.ink)
                .background(active ? InkUI.sky:Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
    }
    private func sidebar(_ list:[String],key:String?)->some View {
        VStack(spacing:10) {
            HStack(spacing:6) {
                Image(systemName:"magnifyingglass").foregroundStyle(InkUI.muted)
                TextField("搜索全部汉字",text:$query).focused($editing).textFieldStyle(.plain)
                    .font(.system(size:12.5)).onChange(of:query){_,_ in focus=nil}
                if !query.isEmpty {
                    Button {query=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(InkUI.dim)}
                        .buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }.padding(.horizontal,10).frame(height:32).background(InkUI.wash,in:RoundedRectangle(cornerRadius:8))
            OptionStrip(names:["本册","全部","已选"],selected:query.isEmpty ? scope:1){n in
                editing=false;query="";scope=n;focus=nil
            }
            Subhead(query.isEmpty ? ["正文缺字","可选汉字","已选写法"][scope]:"搜索结果","\(list.count) 字")
                .padding(.horizontal,3).padding(.top,3)
            ScrollViewReader {proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(list,id:\.self){item in row(item,active:item==key).id(item)}
                    }.padding(.trailing,4)
                }.onChange(of:key){_,current in if let current {proxy.scrollTo(current)}}
            }
        }.frame(width:187)
    }
    private func style(for key:String,pick:Int?)->Format {
        var f=initial
        if let pick,let variants=choices.forms[key] {
            // Only the selected character is drawn in this proof.
            f.hand?.alternatives=PenAlternatives(forms:[key:variants],picks:[key:pick])
        }
        return f
    }
    private func shape(_ key:String,pick:Int?)->Glyph? {
        guard let char=key.first else{return nil}
        if let pick {
            guard let variants=choices.forms[key],variants.indices.contains(pick),!variants[pick].isEmpty else{return nil}
        }
        let f=style(for:key,pick:pick),size=f.size
        let slot=GlyphSlot(char:char,at:.zero,width:size,size:size,index:0,box:Area(x:0,y:0,w:size,h:size))
        return renderSlot(slot,style:f,personal:personal,variantIndex:0)
    }
    private func card(_ key:String,pick:Int?,title:String)->some View {
        let selected=picks[key]==pick
        let glyph=shape(key,pick:pick)
        let enabled=(pick==nil || glyph != nil)
        return Button {
            editing=false
            picks[key]=pick
        } label:{
            VStack(spacing:10) {
                HStack {
                    Text(title).font(.system(size:13,weight:.semibold))
                    Spacer(minLength:3)
                    Image(systemName:selected ? "checkmark.circle.fill":"circle").font(.system(size:16))
                        .foregroundStyle(selected ? InkUI.blue:InkUI.dim)
                }.foregroundStyle(selected ? InkUI.blue:InkUI.ink)
                if let glyph {
                    Canvas {ctx,size in
                        let mid=CGPoint(x:size.width/2,y:size.height/2)
                        var grid=Path()
                        grid.move(to:CGPoint(x:mid.x,y:0));grid.addLine(to:CGPoint(x:mid.x,y:size.height))
                        grid.move(to:CGPoint(x:0,y:mid.y));grid.addLine(to:CGPoint(x:size.width,y:mid.y))
                        ctx.stroke(grid,with:.color(InkUI.dim.opacity(0.4)),style:StrokeStyle(lineWidth:0.7,dash:[3,4]))
                        let k=(min(size.width,size.height)-6)/initial.size
                        ctx.translateBy(x:mid.x-initial.size*k/2,y:mid.y-initial.size*k/2)
                        ctx.scaleBy(x:k,y:k)
                        ctx.stroke(Path(PlotDrawing.inkPath(glyph)),with:.color(InkUI.ink),
                                   style:StrokeStyle(lineWidth:initial.nib,lineCap:.round,lineJoin:.round))
                    }.frame(height:133)
                }else{
                    Text("暂无字形").font(.system(size:12)).foregroundStyle(InkUI.muted)
                        .frame(maxWidth:.infinity).frame(height:133)
                }
            }.padding(12).frame(maxWidth:.infinity)
                .background(selected ? InkUI.sky.opacity(0.45):Color.white,in:RoundedRectangle(cornerRadius:11))
                .overlay(RoundedRectangle(cornerRadius:11).stroke(selected ? InkUI.blue:InkUI.stroke,lineWidth:selected ? 1.6:1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(key+"，"+title)
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
    private func compare(_ list:[String],at pos:Int)->some View {
        let key=list[pos]
        var f=initial
        f.hand?.alternatives=PenAlternatives(forms:choices.forms,picks:picks)
        return VStack(alignment:.leading,spacing:13) {
            HStack(spacing:9) {
                Text(key).font(.system(size:30,weight:.medium)).frame(width:41)
                VStack(alignment:.leading,spacing:3) {
                    Text(index.counts[key].map{"正文中出现 \($0) 次"} ?? "本册正文未使用")
                        .font(.system(size:13,weight:.semibold))
                    Text("第 \(pos+1) / \(list.count) 字").font(.system(size:11.5).monospacedDigit()).foregroundStyle(InkUI.muted)
                }
                Spacer(minLength:6)
                LButton("chevron.left","上一字",boxed:true,compact:true){
                    editing=false;if pos>0 {focus=list[pos-1]}
                }.disabled(pos==0)
                LButton("chevron.right","下一字",boxed:true,compact:true){
                    editing=false;if pos+1<list.count {focus=list[pos+1]}
                }.disabled(pos+1>=list.count)
            }.frame(height:42)
            HStack(spacing:10) {
                card(key,pick:nil,title:"拟合补字")
                card(key,pick:0,title:"AI 写法一")
                card(key,pick:1,title:"AI 写法二")
            }
            VStack(alignment:.leading,spacing:8) {
                Subhead(index.counts[key]==nil ? "同字试写":"放进正文看一看","蓝色标出当前字")
                AIReviewLine(text:index.snippet(key),focus:key,style:f,personal:personal)
                    .frame(height:53)
            }.padding(13).background(InkUI.side,in:RoundedRectangle(cornerRadius:10))
            HStack(spacing:8) {
                Image(systemName:"exclamationmark.triangle").foregroundStyle(InkUI.orange)
                Text("AI 写法可能多笔、漏笔或连错。请与左上角的字核对，拿不准就保留拟合。")
                    .font(.system(size:12)).foregroundStyle(InkUI.muted).lineSpacing(3)
            }.padding(.horizontal,3)
            Spacer(minLength:0)
        }
    }
    private var bottomBar:some View {
        let total=picks.keys.reduce(0){$0+(index.counts[$1] ?? 0)}
        return HStack(spacing:10) {
            LButton("arrow.counterclockwise","全部恢复",boxed:true,compact:true){
                picks.removeAll()
                if scope==2 {scope=index.inBook.isEmpty ? 1:0}
            }.disabled(picks.isEmpty).help("恢复全部拟合写法，采用选择后生效")
            Text(picks.isEmpty ? "全部沿用拟合写法":"已选 \(picks.count) 字 · 本册正文 \(total) 处")
                .font(.system(size:12).monospacedDigit()).foregroundStyle(InkUI.muted)
            Spacer(minLength:4)
            LButton("","取消",boxed:true,action:onCancel)
            LButton("checkmark","采用并返回预览",strong:true){
                var result=choices;result.picks=picks;onApply(result)
            }
        }
    }
    var body:some View {
        let list=results
        let pos=focus.flatMap{list.firstIndex(of:$0)} ?? 0
        let current=list.isEmpty ? nil:list[pos]
        return VStack(alignment:.leading,spacing:16) {
            DialogTitle(symbol:"character.book.closed",text:"逐字选择补字写法",
                        detail:"每个字有两种预生成写法，个人原字始终优先。仅统计正文汉字。",onClose:onCancel)
            Hairline()
            HStack(alignment:.top,spacing:17) {
                sidebar(list,key:current)
                Hairline(vertical:true)
                if current != nil {
                    compare(list,at:pos)
                }else{
                    VStack(spacing:14) {
                        Image(systemName:"character.magnify").font(.system(size:30)).foregroundStyle(InkUI.dim)
                        Text(emptyNote).font(.system(size:14,weight:.medium))
                        if !index.all.isEmpty {
                            LButton("","查看全部可选字",boxed:true){
                                editing=false;query="";scope=1;focus=nil
                            }
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }.frame(maxHeight:.infinity)
            Hairline()
            bottomBar
        }.padding(23).frame(width:806,height:595)
            .foregroundStyle(InkUI.ink).background(.white)
    }
}

/// A short sample includes adjacent characters and any other choices from
/// this review. Blue is a preview highlight only.
private struct AIReviewLine:View {
    let text:String
    let focus:String
    let style:Format
    let personal:Personal
    var body:some View {
        Canvas {ctx,size in
            let chars=Array(text)
            let width=chars.reduce(0.0){$0+relativeWidth($1)*style.size+style.gap}-style.gap
            let k=min((size.width-8)/max(width,1),(size.height-6)/style.size)
            ctx.translateBy(x:(size.width-k*width)/2,y:(size.height-k*style.size)/2)
            ctx.scaleBy(x:k,y:k)
            let box=Area(x:0,y:0,w:max(width,1),h:style.size)
            var start=0.0,seen=[Character:Int]()
            for (i,c) in chars.enumerated() {
                let w=relativeWidth(c)*style.size
                let slot=GlyphSlot(char:c,at:Pt(start,0),width:w,size:style.size,index:i,box:box)
                if !c.isWhitespace {
                    if let ink=renderSlot(slot,style:style,personal:personal,variantIndex:seen[c,default:0]) {
                        seen[c,default:0]+=1
                        ctx.stroke(Path(PlotDrawing.inkPath(ink)),with:.color(String(c)==focus ? InkUI.blue:InkUI.ink),
                                   style:StrokeStyle(lineWidth:style.nib,lineCap:.round,lineJoin:.round))
                    }else{
                        ctx.stroke(Path(CGRect(x:start+w*0.1,y:style.size*0.08,width:w*0.8,height:style.size*0.84)),
                                   with:.color(InkUI.orange),lineWidth:0.18)
                    }
                }
                start+=w+style.gap
            }
        }
    }
}
