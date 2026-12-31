import SwiftUI
import AppKit

// One immutable vector proof per face. Build these away from the main thread,
// using a fresh text-only manuscript and the normal single-line glyph engine.
struct FaceProof: @unchecked Sendable {
    let path:CGPath
    let size:Double
    let nib:Double
    let width:Double
    let origin:Pt
    let boxes:[CGRect]
    let missing:String
    let available:Bool
    let fallback:Int

    static let example="实验结果表明，转速升高时功率逐渐增大。"
    static func line(_ input:String)->String {
        String(input.prefix(24)).components(separatedBy:.newlines).joined(separator:" ")
            .replacingOccurrences(of:"\t",with:" ")
    }
    static func make(_ text:String,style:Format)->[PenFace:FaceProof] {
        let content=line(text).trimmingCharacters(in:.whitespaces)
        let sentence=content.isEmpty ? example:content
        let width=sentence.reduce(0.0){$0+relativeWidth($1)*style.size+style.gap}-style.gap
        var proofs=[PenFace:FaceProof]()
        for face in PenFace.allCases {
            guard !Task.isCancelled else{return [:]}
            var f=style
            f.face=face
            f.left=2;f.top=2;f.right=2;f.bottom=2;f.indent=0
            f.width=max(40,width+8);f.height=max(40,f.pitch+8)
            let result=Typesetter.make(Manuscript(text:sentence,style:f),cancelled:{Task.isCancelled})
            guard let page=result.pages.first,let slot=page.slots.first else{continue}
            let boxes=page.missing.map{CGRect(x:$0.at.x,y:$0.at.y,width:$0.width,height:$0.size)}
            let library=PenLibrary.face(face)
            let available=library.chineseCount>0
            let fallback=face == .kai || !available ? 0:page.slots.filter {item in
                guard let n=item.char.unicodeScalars.first?.value,(0x3400...0x9fff).contains(n) else{return false}
                return library.glyph(item.char)?.isEmpty != false && PenLibrary.shared.glyph(item.char) != nil
            }.count
            proofs[face]=FaceProof(path:PlotDrawing.inkPath(page.strokes),size:f.size,nib:f.nib,
                                   width:width,origin:slot.at,boxes:boxes,missing:result.missingList,
                                   available:available,fallback:fallback)
        }
        return proofs
    }
}

private struct FaceStrip:View {
    let proof:FaceProof
    let selected:Bool
    var body:some View {
        Canvas {context,area in
            let scale=min(34/proof.size,(area.width-12)/max(proof.width,1))
            let height=proof.size*scale
            let top=(area.height-height)/2-2
            var rule=Path()
            rule.move(to:CGPoint(x:0,y:top+height+5))
            rule.addLine(to:CGPoint(x:area.width,y:top+height+5))
            context.stroke(rule,with:.color(selected ? InkUI.blue.opacity(0.16):InkUI.stroke),lineWidth:0.8)
            context.translateBy(x:4-proof.origin.x*scale,y:top-proof.origin.y*scale)
            context.scaleBy(x:scale,y:scale)
            context.stroke(Path(proof.path),with:.color(InkUI.ink),
                           style:StrokeStyle(lineWidth:proof.nib,lineCap:.round,lineJoin:.round))
            for frame in proof.boxes {
                context.stroke(Path(frame.insetBy(dx:proof.size*0.09,dy:proof.size*0.09)),
                               with:.color(InkUI.orange),lineWidth:1.2/scale)
            }
        }.allowsHitTesting(false)
    }
}

struct FacePanel:View {
    @ObservedObject var s:Studio
    @State private var sentence=FaceProof.example
    @State private var selected:PenFace
    @State private var all=false
    @State private var hover:PenFace?
    @State private var samples=[PenFace:FaceProof]()
    @State private var working=true
    @FocusState private var editing:Bool
    private struct PreviewKey:Equatable {
        let text:String
        let format:Format
    }
    init(s:Studio) {
        self.s=s
        _selected=State(initialValue:s.doc.style.face ?? .kai)
    }

    @MainActor static func apply(_ choice:PenFace,to s:Studio,whole:Bool) {
        guard s.canEdit else{return}
        let indices=whole ? Array(s.book.pages.indices):[s.current]
        let changed=indices.filter{(s.book.pages[$0].style.face ?? .kai) != choice}
        if !changed.isEmpty {
            if whole {s.thumbnails.removeAll()}
            s.mutate(refreshNow:true){book in
                for i in changed {book.pages[i].style.face=choice}
            }
        }
        s.panel=nil
    }
    private func update(_ key:PreviewKey) async {
        working=true
        if !samples.isEmpty {try? await Task.sleep(nanoseconds:110_000_000)}
        guard !Task.isCancelled else{return}
        let work=Task.detached(priority:.userInitiated){FaceProof.make(key.text,style:key.format)}
        let result=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
        guard !Task.isCancelled else{return}
        samples=result
        working=false
    }
    private var sampleField:some View {
        HStack(spacing:10) {
            HStack(spacing:10) {
                Image(systemName:"pencil.line").foregroundStyle(InkUI.muted)
                TextField("输入一句话试写",text:$sentence)
                    .textFieldStyle(.plain).lineLimit(1).focused($editing)
                    .font(.system(size:14)).accessibilityLabel("试写内容")
                    .onChange(of:sentence){_,value in
                        let formatted=FaceProof.line(value)
                        if value != formatted {sentence=formatted}
                    }
                    .onSubmit{editing=false}
                if !sentence.isEmpty {
                    Button{sentence="";editing=true}label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).foregroundStyle(InkUI.dim).accessibilityLabel("清空试写内容")
                }
                Text("\(sentence.count) / 24").font(.system(size:11.5).monospacedDigit()).foregroundStyle(InkUI.muted)
            }
            .padding(.horizontal,13).frame(height:38)
            .background(InkUI.wash,in:RoundedRectangle(cornerRadius:9))
            .overlay{RoundedRectangle(cornerRadius:9).stroke(editing ? InkUI.blue:InkUI.stroke,lineWidth:1)}
            LButton("arrow.counterclockwise","还原例句",compact:true){sentence=FaceProof.example;editing=false}
                .disabled(sentence==FaceProof.example)
        }
    }
    private func row(_ face:PenFace)->some View {
        let active=selected==face
        let shape=RoundedRectangle(cornerRadius:11,style:.continuous)
        return Button {
            selected=face;editing=false
        } label:{
            HStack(spacing:0) {
                ZStack {
                    if active {
                        Image(systemName:"checkmark.circle.fill").font(.system(size:18)).foregroundStyle(InkUI.blue)
                    } else {
                        Circle().stroke(hover==face ? InkUI.blue:InkUI.dim.opacity(0.6),lineWidth:1.2).frame(width:16,height:16)
                    }
                }.frame(width:22).padding(.trailing,10)
                VStack(alignment:.leading,spacing:5) {
                    Text(face.title).font(.system(size:14.5,weight:.semibold))
                        .foregroundStyle(active ? InkUI.blue:InkUI.ink)
                    Text(face.detail).font(.system(size:11.5)).lineLimit(1).minimumScaleFactor(0.9)
                        .foregroundStyle(InkUI.muted).multilineTextAlignment(.leading)
                }.frame(width:153,alignment:.leading)
                Hairline(vertical:true).frame(height:39).padding(.horizontal,15)
                if let sample=samples[face],sample.available {
                    FaceStrip(proof:sample,selected:active).frame(maxWidth:.infinity)
                } else if samples[face]?.available == false {
                    Label("未能载入这套字库",systemImage:"exclamationmark.triangle")
                        .font(.system(size:12)).foregroundStyle(InkUI.orange)
                        .frame(maxWidth:.infinity,alignment:.leading)
                } else {
                    Text(working ? "正在生成笔迹…":"暂无可预览的笔迹")
                        .font(.system(size:12)).foregroundStyle(InkUI.muted).frame(maxWidth:.infinity)
                }
            }
            .padding(.leading,15).padding(.trailing,19).frame(height:77)
            .background(active ? Color(rgb:0xF4F7FF):hover==face ? InkUI.side:.white,in:shape)
            .overlay{shape.strokeBorder(active ? InkUI.blue:hover==face ? InkUI.blue.opacity(0.4):InkUI.stroke,lineWidth:active ? 1.5:1)}
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{inside in hover=inside ? face:nil}
        .disabled(samples[face]?.available == false)
        .accessibilityLabel(face.title+"，"+face.detail)
        .accessibilityValue(active ? "已选择":"未选择")
        .accessibilityAddTraits(active ? .isSelected:[])
    }
    private var status:some View {
        HStack(spacing:6) {
            if working {
                ProgressView().controlSize(.mini)
                Text("正在生成笔迹…")
            } else if let proof=samples[selected],!proof.missing.isEmpty {
                Image(systemName:"exclamationmark.triangle").foregroundStyle(InkUI.orange)
                Text("橙框表示缺字  "+String(proof.missing.prefix(12))).foregroundStyle(InkUI.orange)
            } else if let proof=samples[selected],proof.fallback>0 {
                Text("例句中有 \(proof.fallback) 个字使用落笔楷体。表格数据和公式保留清晰字形。")
            } else {
                Text("表格数据和公式保留清晰字形。")
            }
            Spacer()
            Text("字高 \(decimal(s.doc.style.size,2)) mm   ·   笔宽 \(decimal(s.doc.style.nib,2)) mm")
                .monospacedDigit()
        }.font(.system(size:11.5)).foregroundStyle(InkUI.muted)
    }
    private var actions:some View {
        HStack(spacing:12) {
            if s.book.pages.count>1 {
                Text("应用范围").font(.system(size:12.5,weight:.medium)).foregroundStyle(InkUI.muted)
                OptionStrip(names:["当前页","整本 · \(s.book.pages.count) 页"],selected:all ? 1:0){all=($0==1)}
                    .frame(width:190)
            } else {
                Text("应用于当前页").font(.system(size:12.5)).foregroundStyle(InkUI.muted)
            }
            Spacer()
            LButton("","取消",boxed:true){s.panel=nil}
            LButton("checkmark","应用字体",strong:true){Self.apply(selected,to:s,whole:all)}
                .keyboardShortcut(.defaultAction).disabled(!s.canEdit || samples[selected]?.available != true)
        }
    }
    var body:some View {
        let key=PreviewKey(text:sentence,format:s.doc.style)
        VStack(spacing:0) {
            DialogTitle(symbol:"pencil.and.scribble",text:"选择手写字体",detail:"输入一句正文，对比写字机的实际笔迹路径。"){s.panel=nil}
                .frame(height:70).padding(.horizontal,23)
            sampleField.padding(.horizontal,23).padding(.bottom,14)
            VStack(spacing:9){ForEach(PenFace.allCases,id:\.self){face in row(face)}}
                .padding(.horizontal,23)
            status.padding(.horizontal,25).frame(height:38)
            Hairline()
            actions.padding(.horizontal,23).frame(height:64)
        }
        .frame(width:864,height:560).background(.white).foregroundStyle(InkUI.ink)
        .task(id:key){await update(key)}
    }
}
