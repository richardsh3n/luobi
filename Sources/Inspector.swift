import SwiftUI

extension Studio {
    func link<T>(_ key:WritableKeyPath<Format,T>)->Binding<T> {
        Binding(get:{self.doc.style[keyPath:key]},set:{v in self.editStyle(String(describing:key)){$0[keyPath:key]=v}})
    }
    func field<T>(_ key:WritableKeyPath<Zone,T>,_ fallback:T)->Binding<T>{
        Binding(get:{self.zone?[keyPath:key] ?? fallback},set:{v in self.editZone(String(describing:key)){$0[keyPath:key]=v}})
    }
    func graph<T>(_ key:WritableKeyPath<GraphSpec,T>,_ fallback:T)->Binding<T>{
        Binding(get:{self.zone?.graph?[keyPath:key] ?? fallback},set:{v in self.editZone(String(describing:key)){$0.graph?[keyPath:key]=v}})
    }
}
struct Inspector:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(spacing:0){
            OptionStrip(names:["本页内容","纸张与笔迹"],selected:s.tab){s.tab=$0}
                .padding(.horizontal,15).padding(.vertical,12)
            Hairline()
            ScrollView {
                VStack(alignment:.leading,spacing:16){
                    if s.tab==1 {FormatInspector(s:s)}
                    else if let z=s.zone {FieldInspector(s:s,zone:z).id(z.id)}
                    else if s.doc.zones.isEmpty {TextInspector(s:s).id(s.current)}
                    else {LayerInspector(s:s)}
                }.padding(.horizontal,17).padding(.vertical,16)
            }.background(Color.white)
            Hairline()
            Button{s.show(.health)}label:{
                HStack(spacing:7){
                    Image(systemName:s.computing ? "clock":s.blocked != nil || !s.overlaps.isEmpty ? "exclamationmark.triangle.fill":s.page.strokes.isEmpty ? "circle.dashed":"checkmark.circle.fill")
                        .foregroundStyle(s.computing || s.page.strokes.isEmpty ? InkUI.muted:s.blocked==nil && s.overlaps.isEmpty ? InkUI.green:InkUI.orange)
                    Text(s.computing ? "检查中…":s.blocked ?? (!s.overlaps.isEmpty ? "请核对印刷重叠":s.page.strokes.isEmpty ? "等待填写":"本页检查通过")).lineLimit(1)
                    Spacer()
                    Image(systemName:"chevron.right").font(.system(size:10)).foregroundStyle(InkUI.dim)
                }.padding(.horizontal,17).frame(height:43).font(.system(size:12,weight:.medium)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.background(.white)
    }
}
struct LayerInspector:View {
    @ObservedObject var s:Studio
    var body:some View {
        HStack{
            Text("填写区域").font(.system(size:15,weight:.semibold))
            Spacer()
            LButton("rectangle.dashed",s.displayZones ? "隐藏":"显示",selected:s.displayZones,compact:true){s.displayZones.toggle()}
        }
        VStack(spacing:5){
            ForEach(s.doc.zones){z in LayerButton(s:s,z:z)}
        }
        Hairline()
        VStack(alignment:.leading,spacing:11){
            HStack {
                Subhead("对纸位置")
                Spacer()
                LButton("scope","点选参照点",selected:s.tool == .reference,compact:true){s.setTool(.reference)}
            }
            Button{s.show(.device)}label:{
                HStack(spacing:10){
                    Image(systemName:"scope").font(.system(size:20)).foregroundStyle(InkUI.blue)
                    VStack(alignment:.leading,spacing:5){
                        Text(s.doc.defaultRef.name).font(.system(size:13,weight:.medium))
                        let a=s.doc.defaultRef.a
                        Text("左 \(decimal(a.x,2))  ·  上 \(decimal(a.y,2)) mm").font(.system(size:11).monospacedDigit()).foregroundStyle(InkUI.muted)
                    }
                    Spacer();Image(systemName:"chevron.right").foregroundStyle(InkUI.dim).font(.system(size:11))
                }.padding(12).background(InkUI.wash,in:RoundedRectangle(cornerRadius:10))
            }.buttonStyle(.plain)
        }
        if s.background != nil {
            PrimaryAction("分析底图与表格","viewfinder"){s.show(.paperTools)}
        }
        if s.doc.zones.contains(where:{$0.kind == .table}) {
            PrimaryAction("编辑本页数据","tablecells",blue:true){
                s.selectZone(s.doc.zones.first(where:{$0.kind == .table})?.id);s.show(.spreadsheet)
            }
        }
        NoteLine("点选纸面或区域名称即可编辑。灰黑色底图不会发送给写字机。")
    }
}
struct LayerButton:View {
    @ObservedObject var s:Studio
    let z:Zone
    @State private var highlight=false
    var body:some View {
        let data=s.page.ranges[z.id]
        let populated=data?.isEmpty==false
        HStack(spacing:9){
            Button{s.selectZone(z.id)}label:{
                HStack(spacing:10){
                    Image(systemName:z.kind.symbol).font(.system(size:14,weight:.medium)).foregroundStyle(z.kind == .table || z.kind == .plot ? InkUI.blue:InkUI.muted)
                        .frame(width:29,height:29).background(z.kind == .table || z.kind == .plot ? InkUI.sky:InkUI.wash,in:RoundedRectangle(cornerRadius:7))
                    VStack(alignment:.leading,spacing:3) {
                        Text(z.name).font(.system(size:12.5,weight:.medium)).lineLimit(1)
                        Text(!z.enabled ? "已跳过":populated ? (z.kind == .plot && z.graph?.source != nil ? "关联数据表":z.kind == .table ? "\(LabData.parse(z.text).count) 行数据":"\(data?.count ?? 0) 笔"):"未填写")
                            .font(.system(size:11)).foregroundStyle(InkUI.muted)
                    }
                    Spacer(minLength:1)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button {
                s.edit{p in if let i=p.zones.firstIndex(where:{$0.id==z.id}){p.zones[i].enabled.toggle()}}
            }label:{Image(systemName:z.enabled ? "eye":"eye.slash").foregroundStyle(z.enabled ? InkUI.dim:InkUI.orange).frame(width:23,height:28)}
                .buttonStyle(.plain).help(z.enabled ? "跳过书写这个区域":"恢复书写")
        }.padding(.horizontal,6).frame(height:43).background(highlight ? InkUI.wash:Color.clear,in:RoundedRectangle(cornerRadius:7))
            .onHover{highlight=$0}
    }
}
struct TextInspector:View {
    @ObservedObject var s:Studio
    var body:some View {
        let binding=Binding(get:{s.doc.text},set:{v in s.edit("text"){$0.text=v}})
        HStack{Text("手稿正文").font(.system(size:15,weight:.semibold));Spacer();LButton("square.and.arrow.down","导入",compact:true){s.getSource(false)}}
        PaperPad(text:binding,placeholder:"输入或粘贴要写的文字…",minH:240).frame(height:245)
        HStack{Text("\(s.doc.text.count) 字符　\(s.result.pages.count) 张").font(.system(size:11.5)).foregroundStyle(InkUI.muted);Spacer()
            LButton("text.line.first.and.arrowtriangle.forward","整理断行",compact:true){s.edit{$0.text=Typesetter.cleanPDF($0.text)}}.help("合并从 PDF 复制的段内换行，可撤销")
        }
        PrimaryAction("智能排版","sparkles",blue:true){s.show(.assistant)}
        PrimaryAction("缩放到一页","arrow.down.right.and.arrow.up.left"){s.fitPage()}
        Hairline()
        PrimaryAction(s.background==nil ? "导入表格或纸张底图":"分析底图与表格","doc.viewfinder"){if s.background==nil{s.getSource(true)}else{s.show(.paperTools)}}
        if s.background != nil {PrimaryAction("框选填写区域","textformat"){s.setTool(.text)}}
        NoteLine("导入 DOCX、PDF、图片或纯文本后，检查断行和单位。正文较长时会自动分成多张。")
    }
}
struct FieldInspector:View {
    @ObservedObject var s:Studio
    let zone:Zone
    var body:some View {
        HStack{
            LButton("chevron.left","区域列表",compact:true){s.selectZone(nil)}
            Spacer()
            LButton(zone.enabled ? "eye":"eye.slash",compact:true){s.editZone{$0.enabled.toggle()}}.help("是否书写此区域")
            LButton("trash",compact:true,destructive:true){s.deleteZone()}.help("删除区域")
        }
        InlineTitle(text:s.field(\.name,""))
        switch zone.kind {
        case .table:TableInspector(s:s,z:zone)
        case .plot:PlotInspector(s:s,z:zone)
        case .drawing:
            NoteLine("线稿 · \(zone.paths?.count ?? 0) 笔。可拖动位置或右下角，也可在下面输入精确的毫米数。")
        case .text,.formula:
            let formula=zone.kind == .formula
            PaperPad(text:s.field(\.text,""),placeholder:formula ? "例如 P = \\frac{Tn}{9550}":"输入要写在这里的文字…",minH:formula ? 90:158).frame(height:formula ? 94:178)
            if formula {NoteLine("支持单个分式、希腊字母、数字上下标和常见数学符号。")}
            else{
                Toggle("放不下时自动缩小",isOn:s.field(\.fit,true))
                if let fit=s.page.fitSizes[zone.id],fit<(zone.size ?? s.doc.style.size)-0.05 {NoteLine("本区已适配到 \(decimal(fit)) mm。")}
            }
            Toggle("水平、垂直居中",isOn:s.field(\.center,false))
        }
        if zone.kind != .drawing && !(zone.kind == .plot && zone.graph?.printedAxes == true) {
            HStack{
                NumericBox("字高",Binding(get:{zone.size ?? s.doc.style.size},set:{n in s.editZone("size"){$0.size=n}}),2.5...22)
                if zone.kind == .text {
                    NumericBox("行距",Binding(get:{zone.pitch ?? s.doc.style.pitch},set:{n in s.editZone("pitch"){$0.pitch=n}}),2.5...40)
                }
            }
            if zone.kind == .text {PrimaryAction("导入本区文字","doc.text"){s.getSource(false)}}
        }
        Hairline()
        Subhead("位置和大小","毫米")
        VStack(spacing:7){
            HStack{valueBox("左",\.x);valueBox("上",\.y)}
            HStack{valueBox("宽",\.w);valueBox("高",\.h)}
        }
        if let msg=s.page.warnings.first {NoteLine(msg,warn:true)}
        else {NoteLine("拖动选区移动位置，拖右下角调整大小。")}
    }
    func valueBox(_ name:String,_ path:WritableKeyPath<Area,Double>)->some View {
        NumericBox(name,Binding(get:{zone.area[keyPath:path]},set:{num in var a=zone.area;a[keyPath:path]=num;s.moveZone(zone.id,a)}),0...600,unit:"",digits:2)
    }
}
struct TableInspector:View {
    @ObservedObject var s:Studio
    var z:Zone
    func size(_ name:String,_ path:WritableKeyPath<TableSpec,Int>,max:Int)->some View {
        NumericBox(name,Binding(get:{Double(z.table?[keyPath:path] ?? 0)},set:{v in s.editZone(name){$0.table?[keyPath:path]=Int(v)}}),0...Double(max),unit:"",digits:0,step:1)
    }
    var body:some View {
        PrimaryAction("编辑或粘贴数据","tablecells",blue:true){s.show(.spreadsheet)}
        if s.doc.template == .engine && z.table?.widths.isEmpty==false {
            NoteLine("已按印刷表格锁定行列，只写单元格内容。")
        } else {
        HStack{size("行",\.rows,max:100);size("列",\.columns,max:40)}
        Toggle("绘制表格线",isOn:Binding(get:{z.table?.rules ?? false},set:{v in s.editZone{$0.table?.rules=v}}))
        if z.table?.labels.isEmpty==false {Toggle("绘制列名",isOn:Binding(get:{z.table?.headings ?? false},set:{v in s.editZone{$0.table?.headings=v}}))}
        }
        let n=s.book.pages.flatMap(\.zones).filter{$0.graph?.source==z.id}.count
        NoteLine(n>0 ? "已连接 \(n) 张曲线图。修改数据会同步更新关联页。":"支持粘贴 Excel 区域、CSV 或 ChatGPT 表格。行列为 0 时自动计算。")
    }
}
struct PlotInspector:View {
    @ObservedObject var s:Studio
    let z:Zone
    var tables:[Zone]{s.book.pages.flatMap(\.zones).filter{$0.kind == .table}}
    var body:some View {
        let g=z.graph ?? GraphSpec()
        PrimaryAction(g.source==nil ? "编辑测点":"编辑关联数据","tablecells",blue:true){s.show(.spreadsheet)}
        Picker("数据源",selection:s.graph(\.source,nil)) {
            Text("独立数据").tag(nil as UUID?)
            ForEach(tables){t in Text(t.name).tag(Optional(t.id))}
        }
        if let data=tables.first(where:{$0.id==g.source}){
            let labels=data.table?.labels ?? []
            let n=max(2,data.table?.columns ?? 0,labels.count,LabData.parse(data.text).map(\.count).max() ?? 0)
            colPicker("横轴",\.xColumn,n,labels);colPicker("纵轴",\.yColumn,n,labels)
        }
        OptionStrip(names:SeriesStyle.allCases.map(\.rawValue),selected:SeriesStyle.allCases.firstIndex(of:g.style) ?? 1){i in s.editZone{$0.graph?.style=SeriesStyle.allCases[i]}}
        let printed=g.printedAxes == true
        VStack(alignment:.leading,spacing:9) {
            Toggle(isOn:Binding(get:{printed},set:{on in
                s.editZone {item in
                    guard item.id==z.id else{return}
                    var spec=item.graph ?? GraphSpec()
                    // Keep the normal graph's title, axis switches and labels.
                    // Never replace missing paper bounds with the data extrema.
                    spec.printedAxes=on ? true:nil
                    item.graph=spec
                }
            })) {
                Label("套用原纸坐标轴",systemImage:"chart.xyaxis.line")
                    .font(.system(size:12.5,weight:.semibold))
                    .foregroundStyle(printed ? InkUI.blue:InkUI.ink)
            }.toggleStyle(.switch).controlSize(.small)
            if printed {
                NoteLine("选区四边对齐原纸坐标范围，按原纸刻度填写上下限。只画曲线与测点。")
                HStack(spacing:7){paperLimit("X 最小",\.lowerX);paperLimit("X 最大",\.upperX)}
                HStack(spacing:7){paperLimit("Y 最小",\.lowerY);paperLimit("Y 最大",\.upperY)}
                if !g.hasFixedRanges {
                    let missing=[g.lowerX,g.upperX,g.lowerY,g.upperY].contains(nil)
                    NoteLine(missing ? "请填齐四个有效数值，未填完整时暂停绘图。":"每条轴的最大值必须大于最小值。",warn:true)
                }
            }
        }.padding(10).background(printed ? InkUI.sky:InkUI.wash,in:RoundedRectangle(cornerRadius:10))
        if !printed {
            VStack(spacing:7){
                field("图名",\.caption);field("X 标签",\.xlabel);field("Y 标签",\.ylabel)
            }
            Toggle("坐标轴与刻度",isOn:s.graph(\.axes,true))
        }
        Toggle("标出实测点",isOn:s.graph(\.showPoints,true)).disabled(g.style == .scatter)
        if !printed {normalRanges(g)}
    }
    @ViewBuilder private func normalRanges(_ g:GraphSpec)->some View {
        let manual=g.lowerX != nil || g.lowerY != nil || g.upperX != nil || g.upperY != nil
        Toggle("自动计算坐标范围",isOn:Binding(get:{!manual},set:{on in
            let raw=s.book.resolved(s.current).zones.first{$0.id==z.id}?.text ?? ""
            let pts=(try? LabData.points(raw,g)) ?? []
            s.editZone{item in
                item.graph?.lowerX=on ? nil:pts.map(\.x).min() ?? 0;item.graph?.upperX=on ? nil:pts.map(\.x).max() ?? 10
                item.graph?.lowerY=on ? nil:pts.map(\.y).min() ?? 0;item.graph?.upperY=on ? nil:pts.map(\.y).max() ?? 10
            }
        }))
        if manual {
            VStack(spacing:6){HStack{lim("X 小",\.lowerX);lim("X 大",\.upperX)};HStack{lim("Y 小",\.lowerY);lim("Y 大",\.upperY)}}
        }
    }
    private func paperLimit(_ title:String,_ key:WritableKeyPath<GraphSpec,Double?>)->some View {
        PrintedAxisValue(title:title,value:Binding(get:{z.graph?[keyPath:key]},set:{value in
            s.editZone("printed."+title){item in
                guard item.id==z.id,item.graph?.printedAxes==true else{return}
                item.graph?[keyPath:key]=value
            }
        }))
    }
    func lim(_ name:String,_ path:WritableKeyPath<GraphSpec,Double?>)->some View {
        NumericBox(name,Binding(get:{z.graph?[keyPath:path] ?? 0},set:{v in s.editZone(name){$0.graph?[keyPath:path]=v}}),-1000000000...1000000000,unit:"",digits:4)
    }
    func colPicker(_ name:String,_ path:WritableKeyPath<GraphSpec,Int>,_ count:Int,_ labels:[String])->some View {
        Picker(name,selection:s.graph(path,0)) {
            ForEach(0..<min(40,count),id:\.self){i in Text(labels.indices.contains(i) ? labels[i]:"第 \(i+1) 列").tag(i)}
        }
    }
    func field(_ name:String,_ path:WritableKeyPath<GraphSpec,String>)->some View {
        HStack{Text(name).font(.system(size:12)).foregroundStyle(InkUI.muted).frame(width:40,alignment:.leading)
            TextField(name,text:s.graph(path,"")).textFieldStyle(.roundedBorder)}
    }
}
// Empty text, an unfinished minus sign and invalid numbers invalidate this
// endpoint immediately. A real typed zero must remain distinct from no value.
private struct PrintedAxisValue:View {
    let title:String
    @Binding var value:Double?
    @State private var draft=""
    @FocusState private var focused:Bool
    private func number(_ raw:String)->Double? {
        let input=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:"−",with:"-").replacingOccurrences(of:"，",with:".")
            .replacingOccurrences(of:",",with:".")
        guard let n=Double(input),n.isFinite,abs(n)<1e12 else{return nil}
        return n
    }
    private var display:String {
        guard let value,value.isFinite,abs(value)<1e12 else{return ""}
        return value.rounded()==value ? String(Int(value)):String(value)
    }
    var body:some View {
        HStack(spacing:4) {
            Text(title).font(.system(size:11)).foregroundStyle(InkUI.muted).fixedSize()
            TextField("必填",text:Binding(get:{draft},set:{text in
                draft=text
                let n=number(text)
                if value != n {value=n}
            })).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                .font(.system(size:12.5,weight:.medium).monospacedDigit())
                .focused($focused).accessibilityLabel(title)
                .onAppear{draft=display}
                .onChange(of:value){_,new in if !focused || number(draft) != new {draft=display}}
                .onChange(of:focused){_,editing in if !editing && value != nil {draft=display}}
                .onSubmit{focused=false}
        }.padding(.horizontal,7).frame(maxWidth:.infinity).frame(height:30)
            .background(.white,in:RoundedRectangle(cornerRadius:7))
            .overlay{RoundedRectangle(cornerRadius:7).stroke(focused ? InkUI.blue:value==nil ? InkUI.orange.opacity(0.65):InkUI.stroke,lineWidth:1)}
    }
}
struct FormatInspector:View {
    @ObservedObject var s:Studio
    @State private var custom=false
    var body:some View {
        let f=s.doc.style
        HStack{
            Subhead("纸张")
            Picker("",selection:Binding(get:{custom ? SheetKind.custom:f.kind},set:{value in
                custom=value == .custom
                if value != .custom {s.editStyle{$0.choose(value)}}
            })) {ForEach(SheetKind.allCases,id:\.self){Text($0.rawValue).tag($0)}}.labelsHidden().frame(width:94)
            LButton("rectangle.portrait.rotate",compact:true){s.editStyle{let w=$0.width;$0.width=$0.height;$0.height=w}}.help("切换横竖方向")
        }
        HStack{NumericBox("宽",s.link(\.width),40...600);NumericBox("高",s.link(\.height),40...600)}
        OptionStrip(names:GuidePaper.allCases.map(\.rawValue),selected:GuidePaper.allCases.firstIndex(of:f.paper) ?? 0){i in s.editStyle{$0.paper=GuidePaper.allCases[i]}}
        if s.doc.zones.isEmpty {
            Subhead("页边距","毫米")
            VStack(spacing:6){
                HStack{NumericBox("左",s.link(\.left),0...600,unit:"");NumericBox("右",s.link(\.right),0...600,unit:"")}
                HStack{NumericBox("上",s.link(\.top),0...600,unit:"");NumericBox("下",s.link(\.bottom),0...600,unit:"")}
            }
        }
        Hairline()
        Subhead("单线笔迹")
        PrimaryAction("字体对比  ·  "+(f.face ?? .kai).title,"pencil.line"){s.show(.faces)}
        PrimaryAction("个人笔迹与补字建议","signature"){s.show(.writer)}
        PrimaryAction("从照片学习我的笔迹","photo.on.rectangle"){s.show(.handwriting)}
        if !s.book.custom.isEmpty {
            Toggle("使用个人字库（\(s.book.custom.count) 字）",isOn:Binding(get:{f.usePersonal != false},set:{v in s.editStyle{$0.usePersonal=v}}))
                .font(.system(size:12.5))
            if let traits=f.hand,f.usePersonal != false {
                Toggle("未收录汉字沿用手写风格",isOn:Binding(get:{f.useTraits != false},set:{v in s.editStyle{$0.useTraits=v}}))
                    .font(.system(size:12.5))
                if traits.adjustment != nil {
                    let text=(f.face ?? .kai)==traits.base ? "由 \(traits.count) 个例字学习字形。原字优先，其他汉字按\(traits.base.title)逐笔调整。" : "已切换字体。选回\(traits.base.title)即可使用专属字形模型。"
                    NoteLine(f.useTraits == false ? "仅使用已收录原字，其他字保留基础字体。":text)
                } else {
                    NoteLine("基于 \(traits.count) 个汉字拟合，字宽 \(Int((traits.width*100).rounded()))%，倾斜 \(decimal(atan(traits.lean)*180/Double.pi,1))°。可单独编辑已收录字形。")
                }
            }
        }
        OptionStrip(names:ScriptStyle.allCases.map(\.rawValue),selected:ScriptStyle.allCases.firstIndex(of:f.script) ?? 1){i in
            s.editStyle{$0.script=ScriptStyle.allCases[i];$0.variation=$0.script.spread}
        }
        HStack{NumericBox("字高",s.link(\.size),2.5...22);NumericBox("行距",s.link(\.pitch),2.5...40)}
        HStack{NumericBox("字距",s.link(\.gap),0...8);NumericBox("笔宽",s.link(\.nib),0.15...1.5,step:0.05)}
        Toggle("自然运笔",isOn:Binding(get:{f.penRhythm == true},set:{v in s.editStyle{$0.penRhythm=v}}))
            .font(.system(size:12.5)).help("使用手写数字和单位，轻微调整正文行势。数据表、曲线和公式不变。")
        HStack{Text("自然变化").font(.system(size:12));Slider(value:s.link(\.variation),in:0...1).controlSize(.small)
            Text("\(Int(f.variation*100))%").font(.system(size:12).monospacedDigit()).frame(width:34)
            LButton("shuffle",compact:true){s.editStyle{$0.seed &+= 129}}.help("更换变化组合")}
        if s.doc.zones.isEmpty {
            Stepper("段首缩进 \(f.indent) 字",value:s.link(\.indent),in:0...4)
        }
        if !s.doc.zones.isEmpty {
            PrimaryAction("字号和行距应用到所有文字区"){s.edit{p in for i in p.zones.indices where p.zones[i].kind == .text{p.zones[i].size=nil;p.zones[i].pitch=nil}}}
        }
        NoteLine("笔宽用于预览和导出。纸面粗细由实际用笔、压力和速度决定。")
        Hairline()
        PrimaryAction("个人字库与补字","pencil.and.scribble"){s.show(.glyphs)}
        PrimaryAction("智能排版","sparkles"){s.show(.assistant)}
    }
}
