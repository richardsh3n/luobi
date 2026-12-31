import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Immutable lookup, including cross-sheet plot links. Never edit a plot's
// transient resolved text when a source data table exists.
private struct MatrixSource {
    struct Curve:Identifiable {
        let page:Int
        let zone:Zone
        var id:UUID {zone.id}
    }
    let page:Int
    let field:Zone
    let isPrinted:Bool
    let fromPlot:Bool
    let curves:[Curve]
    var headings:Int {field.table?.headings==true && !labels.isEmpty ? 1:0}
    var labels:[String] {field.table?.labels ?? []}
    var fixedRows:Int {
        if isPrinted,let t=field.table,t.rows>0 {return max(0,t.rows-headings)}
        return 0
    }
    var fixedCols:Int {isPrinted ? field.table?.columns ?? 0:0}
    var maxRows:Int {fixedRows>0 ? fixedRows:field.kind == .plot ? 500:100}
    var maxCols:Int {fixedCols>0 ? fixedCols:40}
    init?(_ s:Studio) {
        guard let selected=s.zone,[FieldKind.table,.plot].contains(selected.kind) else{return nil}
        let id=selected.graph?.source ?? selected.id
        guard let p=s.book.pages.firstIndex(where:{$0.zones.contains{$0.id==id}}),
              let z=s.book.pages[p].zones.first(where:{$0.id==id}),
              selected.graph?.source==nil || z.kind == .table else{return nil}
        field=z;page=p;fromPlot=selected.id != id
        isPrinted=z.kind == .table && z.table?.rules==false && (s.book.pages[p].template == .engine || s.book.pages[p].background != nil)
        var links=[Curve]()
        for (index,doc) in s.book.pages.enumerated() {
            for item in doc.zones where item.kind == .plot && (item.graph?.source==z.id || item.id==z.id) {
                links.append(Curve(page:index,zone:item))
            }
        }
        curves=links.sorted{ $0.id==selected.id && $1.id != selected.id }
    }
}

private struct MatrixDraft:Equatable {
    var capacityWarning:String?
    var rows=[[String]]()
    var labels=[String]()
    var heads=false
    var lines=false
    var rowCount:Int {rows.count}
    var colCount:Int {rows.first?.count ?? 0}
    var headerRows:Int { heads && !labels.isEmpty ? 1:0 }
    var inkText:String {
        var data=rows
        while data.last?.allSatisfy({$0.isEmpty})==true {data.removeLast()}
        return LabData.serialize(data)
    }
    var occupied:Int {rows.reduce(0){$0+$1.filter{!$0.isEmpty}.count}}
    init(_ source:MatrixSource?) {
        guard let src=source else{return}
        let t=src.field.table
        heads=t?.headings ?? false;lines=t?.rules ?? false
        labels=src.labels
        let data=LabData.parse(src.field.text)
        let n=max(max((t?.rows ?? 0)-src.headings,data.count),1)
        var m=max(t?.columns ?? 0,data.map(\.count).max() ?? 0,labels.count,1)
        if let g=src.field.graph {m=max(m,g.xColumn+1,g.yColumn+1)}
        let initialRows=src.field.kind == .plot && data.isEmpty ? 6:max(1,n)
        guard initialRows<=2000,m<=200 else {
            capacityWarning="表格有 \(initialRows) 行、\(m) 列，超过编辑范围。请拆分为不超过 \(src.maxRows) 行、\(src.maxCols) 列的表格。原数据已保留。"
            return
        }
        rows=data
        resize(initialRows,m)
    }
    mutating func resize(_ n:Int,_ m:Int) {
        guard n>0,m>0 else{return}
        if rows.count>n {rows.removeLast(rows.count-n)}
        if rows.count<n {rows+=Array(repeating:[],count:n-rows.count)}
        for i in rows.indices {
            if rows[i].count>m {rows[i].removeLast(rows[i].count-m)}
            if rows[i].count<m {rows[i]+=Array(repeating:"",count:m-rows[i].count)}
        }
        if labels.count>m {labels.removeLast(labels.count-m)}
    }
    func label(_ col:Int,source:MatrixSource)->String {
        if labels.indices.contains(col),!labels[col].isEmpty{return labels[col]}
        if let g=source.field.graph {
            if g.xColumn==col {return g.xlabel.isEmpty ? "X":g.xlabel}
            if g.yColumn==col {return g.ylabel.isEmpty ? "Y":g.ylabel}
        }
        let letter=String(UnicodeScalar(65+(col%26))!)
        return col<26 ? letter:"A"+letter
    }
    func issue(_ src:MatrixSource)->String? {
        if let capacityWarning {return capacityWarning}
        if rowCount>src.maxRows || colCount>src.maxCols {
            return "现有内容超过 \(src.maxRows) 行 × \(src.maxCols) 列。请先整理数据，未截断。"
        }
        if src.field.kind == .table && rowCount+headerRows>100 {return "含表头最多 100 行，请减少一行。"}
        if inkText.count>50000 {return "内容超过 50,000 字，请分批填写。"}
        if rows.contains(where:{$0.contains(where:{$0.contains("\n") || $0.contains("\t") || $0.contains("\r")})}) {
            return "单个格子不能包含换行或制表符，请重新粘贴。"
        }
        if colCount==1 && rows.contains(where:{row in row[0].contains(where:{$0.isWhitespace || ",，|".contains($0)})}) {
            return "单列表格中含有分隔符，请拆成多列。"
        }
        let check=LabData.parse(inkText)
        var expected=rows
        while expected.last?.allSatisfy({$0.isEmpty})==true {expected.removeLast()}
        if check != expected {return "格式存在歧义，请去掉单元格两端的空格或特殊分隔符。"}
        return nil
    }
}

private struct MatrixPaste {
    var data:[[String]]
    var title:String
    var skipHeading=false
    var skipIndex=false
    var atSelection=false
    var selection:MatrixIndex
    var rowCount:Int {data.count-(skipHeading ? 1:0)}
    var colCount:Int {(data.map(\.count).max() ?? 0)-(skipIndex ? 1:0)}
    var startRow:Int {atSelection ? selection.row:0}
    var startCol:Int {atSelection ? selection.column:0}
    func bodyRow(_ r:Int)->[String] {
        let i=r+(skipHeading ? 1:0)
        guard data.indices.contains(i) else {return []}
        return Array(data[i].dropFirst(skipIndex ? 1:0))
    }
    init(_ input:String,title:String,selected:MatrixIndex,source:MatrixSource,atCell:Bool)throws {
        guard input.utf8.count<=2_000_000 else {throw LuobiError("数据过大。请只复制需要的表格，限制为 2 MB。")}
        let raw=input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            .trimmingCharacters(in:.newlines)
        let csv=try Self.parse(raw)
        guard !csv.isEmpty,csv.contains(where:{$0.contains(where:{!$0.isEmpty})}) else{throw LuobiError("未发现有效单元格。请从表格或 Excel 复制数据后再试。")}
        guard csv.count<=2000, (csv.map(\.count).max() ?? 0)<=200 else{throw LuobiError("输入超过 2,000 行或 200 列，未载入任何数据。")}
        data=csv;self.title=title;selection=selected;atSelection=atCell
        let header=csv[0]
        let markdown=raw.components(separatedBy:"\n").dropFirst().first.map{line in line.contains("|") && line.contains("--") && line.allSatisfy{"|:- \t".contains($0)}} ?? false
        func letters(_ row:[String])->Int {row.filter{c in Double(c)==nil && c.contains(where:{$0.isLetter})}.count}
        skipHeading=markdown || (csv.count>1 && letters(header)>0 && letters(csv[1])==0)
        let numberOfCols=csv.map(\.count).max() ?? 0
        if source.fixedCols>0 && numberOfCols==source.fixedCols+1 {
            let samples=csv.dropFirst(skipHeading ? 1:0)
            skipIndex = !samples.isEmpty && samples.enumerated().allSatisfy{Int($0.element.first ?? "")==$0.offset+1}
        }
    }
    // CSV quotes and escaped double quotes must survive import. One physical
    // cell in the report cannot represent a multiline CSV value.
    private static func parse(_ text:String)throws->[[String]] {
        let first=text.prefix(while:{$0 != "\n"})
        guard !first.contains("\t"),!first.hasPrefix("|"),first.contains(",") || first.contains("，") else {
            return LabData.parse(text)
        }
        let delimiter:Character=first.contains(",") ? ",":"，"
        var result=[[String]]()
        for raw in text.components(separatedBy:"\n") {
            var cells=[String](),cell="",quoted=false,closed=false
            var iterator=raw.trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}")).makeIterator()
            var next=iterator.next()
            while let char=next {
                next=iterator.next()
                if quoted {
                    if char=="\"" {
                        if next=="\"" {cell.append("\"");next=iterator.next()}
                        else {quoted=false;closed=true}
                    } else {cell.append(char)}
                } else if char==delimiter {
                    cells.append(cell.trimmingCharacters(in:.whitespaces));cell="";closed=false
                    if cells.count>=200 {throw LuobiError("输入超过 200 列，未载入任何数据。")}
                } else if char=="\"" && cell.trimmingCharacters(in:.whitespaces).isEmpty {
                    quoted=true;cell=""
                } else if closed && !char.isWhitespace {
                    throw LuobiError("CSV 第 \(result.count+1) 行的引号与分隔符不匹配。请核对后重试。")
                } else {cell.append(char)}
            }
            guard !quoted else {throw LuobiError("CSV 第 \(result.count+1) 行的引号未闭合，或单元格内含换行。请先整理成单行单元格。")}
            cells.append(cell.trimmingCharacters(in:.whitespaces))
            result.append(cells)
            if result.count>2000 {throw LuobiError("输入超过 2,000 行，未载入任何数据。")}
        }
        return result
    }
    private func newHeading(_ source:MatrixSource,_ draft:MatrixDraft)->Bool {
        !atSelection && !source.isPrinted && source.field.kind == .table && skipHeading && draft.labels.isEmpty && draft.lines
    }
    func issue(_ source:MatrixSource,_ draft:MatrixDraft)->String? {
        if rowCount<=0 || colCount<=0 {return "去掉表头或序号后没有数据。"}
        let h=source.maxRows - (source.fixedRows>0 ? 0:newHeading(source,draft) ? 1:draft.headerRows)
        let w=source.maxCols
        if startRow+rowCount>h || startCol+colCount>w {
            return "需要 \(startRow+rowCount) 行 × \(startCol+colCount) 列，当前最多 \(h) 行 × \(w) 列。请核对表头和序号列，数据未截断。"
        }
        return nil
    }
    func applying(to draft:MatrixDraft,source:MatrixSource)->MatrixDraft {
        var d=draft
        let growRows=max(rowCount+startRow,d.rowCount)
        let growColumns=max(colCount+startCol,d.colCount)
        d.resize(growRows,growColumns)
        if !atSelection {
            d.rows=Array(repeating:Array(repeating:"",count:growColumns),count:growRows)
            if skipHeading && !source.isPrinted && source.field.kind == .table {
                if newHeading(source,draft) {d.heads=true}
                d.labels=Array(data[0].dropFirst(skipIndex ? 1:0))
            }
        }
        for r in 0..<rowCount {
            for (c,v) in bodyRow(r).enumerated(){d.rows[startRow+r][startCol+c]=v}
        }
        return d
    }
    func affected(_ old:MatrixDraft)->(replaced:Int,erased:Int){
        var changed=0,erased=0
        let values=(0..<max(0,rowCount)).map(bodyRow)
        for (i,row) in old.rows.enumerated() {for (j,value) in row.enumerated() where !value.isEmpty {
            let u=i-startRow,v=j-startCol
            if values.indices.contains(u),values[u].indices.contains(v) {
                if values[u][v].isEmpty {erased+=1}
                else if values[u][v] != value {changed+=1}
            } else if !atSelection {erased+=1}
        }}
        return (changed,erased)
    }
}

private struct MatrixIndex:Equatable {
    var row=0
    var column=0
}

// Reuse AppKit table cells. Only the visible range creates native fields, even
// for a 500-point plot with many columns. Edits propagate while typing.
private final class CenteredMatrixCell:NSTextFieldCell {
    override func drawingRect(forBounds rect:NSRect)->NSRect {
        var area=super.drawingRect(forBounds:rect)
        let h=ceil(cellSize.height)
        if area.height>h {area.origin.y+=floor((area.height-h)/2);area.size.height=h}
        return area
    }
}
private final class MatrixTextField:NSTextField {
    var address=MatrixIndex()
    var select:((MatrixIndex)->Void)?
    override func mouseDown(with event:NSEvent) {
        select?(address);super.mouseDown(with:event)
    }
}
private struct NativeMatrix:NSViewRepresentable {
    @Binding var draft:MatrixDraft
    @Binding var selected:MatrixIndex
    let labels:[String]
    let onPaste:(String)->Void
    final class Coordinator:NSObject,NSTableViewDelegate,NSTableViewDataSource,NSTextFieldDelegate {
        var model:NativeMatrix
        var snapshot:MatrixDraft
        weak var table:NSTableView?
        var monitor:Any?
        var lastHeaders=[String]()
        init(_ parent:NativeMatrix) {model=parent;snapshot=parent.draft}
        func listen(){
            monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard let self,let table=self.table,let window=table.window,event.window===window,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,event.charactersIgnoringModifiers=="v",
                      let data=NSPasteboard.general.string(forType:.string) else{return event}
                let trimmed=data.trimmingCharacters(in:.newlines)
                if trimmed.contains("\t") || trimmed.contains("\n") || trimmed.contains("\r") || trimmed.contains("|") || trimmed.contains(",") {
                    self.model.onPaste(data);return nil
                }
                return event
            }
        }
        func stop() { if let m=monitor {NSEvent.removeMonitor(m);monitor=nil} }
        deinit {stop()}
        func numberOfRows(in tableView:NSTableView)->Int {model.draft.rowCount}
        func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int)->NSView? {
            guard let column,model.draft.rows.indices.contains(row) else{return nil}
            let idx=Int(column.identifier.rawValue) ?? -1
            if idx<0 {
                let id=NSUserInterfaceItemIdentifier("rowMarker")
                let label=(tableView.makeView(withIdentifier:id,owner:self) as? NSTextField) ?? NSTextField(labelWithString:"")
                if label.identifier==nil {
                    label.cell=CenteredMatrixCell(textCell:"")
                    label.isEditable=false;label.isSelectable=false;label.isBordered=false;label.drawsBackground=false
                }
                label.identifier=id;label.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
                label.stringValue=String(row+1);label.textColor = .secondaryLabelColor;label.alignment = .center
                return label
            }
            guard model.draft.rows[row].indices.contains(idx) else{return nil}
            let id=NSUserInterfaceItemIdentifier("cell")
            let f=(tableView.makeView(withIdentifier:id,owner:self) as? MatrixTextField) ?? MatrixTextField(frame:.zero)
            if f.identifier==nil {f.cell=CenteredMatrixCell(textCell:"")}
            f.identifier=id;f.delegate=self;f.isBezeled=false;f.isBordered=false;f.drawsBackground=false
            f.isEditable=true;f.isSelectable=true;f.usesSingleLineMode=true;f.isAutomaticTextCompletionEnabled=false
            f.font = .monospacedDigitSystemFont(ofSize:13,weight:.medium);f.alignment = .center;f.textColor=NSColor(InkUI.ink)
            f.address=MatrixIndex(row:row,column:idx)
            f.stringValue=model.draft.rows[row][idx]
            f.toolTip=f.stringValue.isEmpty ? nil:f.stringValue
            f.setAccessibilityLabel("第 \(row+1) 行，\(column.title)")
            f.select={ [weak self] pos in self?.model.selected=pos }
            return f
        }
        func controlTextDidBeginEditing(_ obj:Notification) {
            if let field=obj.object as? MatrixTextField { model.selected=field.address }
        }
        func controlTextDidChange(_ obj:Notification) {
            guard let field=obj.object as? MatrixTextField else{return}
            let a=field.address
            guard model.draft.rows.indices.contains(a.row),model.draft.rows[a.row].indices.contains(a.column) else{return}
            let value=field.stringValue
            snapshot.rows[a.row][a.column]=value
            model.draft.rows[a.row][a.column]=value
        }
        func control(_ control:NSControl,textView view:NSTextView,doCommandBy selector:Selector)->Bool {
            guard let f=control as? MatrixTextField,let table else{return false}
            let rows=model.draft.rowCount,cols=model.draft.colCount
            var a=f.address
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                a.column+=1;if a.column==cols {a.column=0;a.row+=1}
            case #selector(NSResponder.insertBacktab(_:)):
                a.column-=1;if a.column<0 {a.column=cols-1;a.row-=1}
            case #selector(NSResponder.insertNewline(_:)),#selector(NSResponder.moveDown(_:)): a.row+=1
            case #selector(NSResponder.moveUp(_:)): a.row-=1
            default:return false
            }
            guard a.row>=0,a.row<rows,a.column>=0,a.column<cols else{return true}
            table.scrollRowToVisible(a.row);table.scrollColumnToVisible(a.column+1)
            if let field=table.view(atColumn:a.column+1,row:a.row,makeIfNecessary:true) as? MatrixTextField {
                model.selected=a;table.window?.makeFirstResponder(field);field.selectText(nil)
            }
            return true
        }
        func columns(_ table:NSTableView,available:CGFloat) {
            for old in table.tableColumns {table.removeTableColumn(old)}
            let number=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("number"))
            number.title="#";number.width=34;number.minWidth=34;number.maxWidth=34
            number.headerCell.alignment = .center;table.addTableColumn(number)
            let total=CGFloat(max(1,model.labels.count))
            let room=available-35-total-1
            let preferred=model.labels.map { name -> CGFloat in
                let title=(name as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:11.5)]).width
                return min(230,max(65,ceil(title)+14))
            }
            let extra=max(0,(room-preferred.reduce(0,+))/total)
            for (i,name) in model.labels.enumerated() {
                let c=NSTableColumn(identifier:NSUserInterfaceItemIdentifier(String(i)))
                c.title=name;c.headerToolTip=name;c.minWidth=45;c.maxWidth=850;c.headerCell.alignment = .center
                c.width=floor((preferred[i]+extra)*2)/2;table.addTableColumn(c)
            }
            lastHeaders=model.labels
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView(frame:.zero),table=NSTableView(frame:.zero)
        scroll.hasHorizontalScroller=true;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        scroll.borderType = .noBorder;scroll.drawsBackground=true;scroll.backgroundColor = .white
        table.style = .plain;table.dataSource=context.coordinator;table.delegate=context.coordinator
        table.columnAutoresizingStyle = .noColumnAutoresizing;table.allowsColumnReordering=false
        table.focusRingType = .none;table.rowHeight=draft.rowCount>=9 ? 22:29;table.intercellSpacing=NSSize(width:1,height:2)
        table.gridStyleMask=[.solidHorizontalGridLineMask,.solidVerticalGridLineMask]
        table.gridColor=NSColor(InkUI.stroke);table.backgroundColor = .white
        table.usesAlternatingRowBackgroundColors=true;table.selectionHighlightStyle = .none
        context.coordinator.table=table;context.coordinator.columns(table,available:856)
        scroll.documentView=table;context.coordinator.listen();return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        let c=context.coordinator
        c.model=self
        guard let table=c.table else{return}
        let changed=c.lastHeaders != labels
        if c.snapshot.rowCount != draft.rowCount {table.rowHeight=draft.rowCount>=9 ? 22:29}
        if changed {c.columns(table,available:scroll.bounds.width>300 ? scroll.bounds.width:850)}
        if changed || c.snapshot != draft {c.snapshot=draft;table.reloadData()}
    }
    static func dismantleNSView(_ nsView:NSScrollView,coordinator:Coordinator) {
        coordinator.stop();coordinator.table?.delegate=nil;coordinator.table?.dataSource=nil
    }
}

private struct LinkedPlot:View {
    var item:MatrixSource.Curve
    var data:String
    var body:some View {
        let g=item.zone.graph ?? GraphSpec()
        let printed=g.printedAxes == true
        let result=Result { () throws -> [Pt] in
            if printed && !g.hasFixedRanges {
                throw LuobiError("请在曲线设置核对原纸 X、Y 上下限。")
            }
            let pts=try LabData.points(data,g)
            if pts.isEmpty{return []}
            let xr=try LabData.limits(pts.map(\.x),low:g.lowerX,high:g.upperX,ticks:g.ticksX)
            let yr=try LabData.limits(pts.map(\.y),low:g.lowerY,high:g.upperY,ticks:g.ticksY)
            return pts.map{p in Pt((p.x-xr.lowerBound)/(xr.upperBound-xr.lowerBound),(yr.upperBound-p.y)/(yr.upperBound-yr.lowerBound))}
        }
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:4) {
                Text(item.zone.name).font(.system(size:11.5,weight:.medium)).lineLimit(1)
                Spacer(minLength:4)
                if printed {Text("套印").font(.system(size:10.5,weight:.medium)).foregroundStyle(InkUI.blue).fixedSize()}
                Text("P\(item.page+1)").font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(InkUI.dim)
            }
            switch result {
            case .success(let points):
                if points.isEmpty {
                    Text("待填数据").font(.system(size:11.5)).foregroundStyle(InkUI.dim).frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    Canvas{ctx,dim in
                        let w=max(0,dim.width-8),h=max(0,dim.height-8)
                        let grey=GraphicsContext.Shading.color(InkUI.stroke)
                        let blue=GraphicsContext.Shading.color(InkUI.blue)
                        if !printed {
                            var grid=Path()
                            for i in 0...2 {
                                let y=4+Double(i)*h/2
                                grid.move(to:CGPoint(x:4,y:y));grid.addLine(to:CGPoint(x:w+4,y:y))
                            }
                            ctx.stroke(grid,with:grey,lineWidth:0.75)
                        }
                        let marks=points.map{Pt(4+$0.x*w,4+$0.y*h)}
                        if g.style != .scatter {
                            let dots=g.style == .line ? marks:LabData.curve(marks)
                            var path=Path()
                            path.addLines(dots.map(\.cg));ctx.stroke(path,with:blue,lineWidth:1.6)
                        }
                        if g.style == .scatter || (g.showPoints && marks.count<90) {
                            for p in marks {
                                let r:Double=marks.count<90 ? 2.1:0.8
                                let dot=Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
                                ctx.fill(dot,with:.color(.white));ctx.stroke(dot,with:blue,lineWidth:1.35)
                            }
                        }
                    }
                }
            case .failure(let err):
                Text(err.localizedDescription).font(.system(size:11.5)).foregroundStyle(InkUI.orange)
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            }
        }.padding(.horizontal,11).padding(.vertical,8).frame(height:87)
            .background(InkUI.side,in:RoundedRectangle(cornerRadius:9))
            .overlay{RoundedRectangle(cornerRadius:9).stroke(InkUI.stroke,lineWidth:0.7)}
    }
}

private struct PasteReview:View {
    let source:MatrixSource
    var draft:MatrixDraft
    @Binding var paste:MatrixPaste
    let apply:()->Void
    let cancel:()->Void
    var body:some View {
        let err=paste.issue(source,draft)
        let touched=paste.affected(draft)
        VStack(alignment:.leading,spacing:14) {
            DialogTitle(symbol:"doc.on.clipboard",text:"核对导入内容",
                        detail:"\(paste.title)  ·  \(paste.rowCount) 行 × \(paste.colCount) 列",onClose:cancel)
            HStack(spacing:16) {
                OptionStrip(names:["整表替换","从选中格覆盖"],selected:paste.atSelection ? 1:0){paste.atSelection=($0==1)}.frame(width:236)
                if paste.atSelection {
                    Text("起点  \(paste.startRow+1) 行 \(paste.startCol+1) 列").font(.system(size:12)).foregroundStyle(InkUI.blue)
                }
                Spacer()
                Toggle("首行是表头",isOn:$paste.skipHeading)
                Toggle("忽略首列序号",isOn:$paste.skipIndex)
            }.toggleStyle(.checkbox).font(.system(size:12))
            ScrollView([.vertical,.horizontal]) {
                LazyVStack(alignment:.leading,spacing:1,pinnedViews:.sectionHeaders) {
                    Section {
                        ForEach(0..<max(0,paste.rowCount),id:\.self){row in
                            let values=paste.bodyRow(row)
                            HStack(spacing:1){
                                marker(String(paste.startRow+row+1),title:false)
                                ForEach(0..<max(0,paste.colCount),id:\.self){col in
                                    value(values.indices.contains(col) ? values[col]:"",label:false)
                                }
                            }
                        }
                    } header:{
                        VStack(alignment:.leading,spacing:1) {
                            HStack(spacing:1) {
                                marker("写入",title:true)
                                ForEach(0..<max(0,paste.colCount),id:\.self){i in
                                    value(draft.label(paste.startCol+i,source:source),label:true)
                                }
                            }
                            if paste.skipHeading {
                                HStack(spacing:1) {
                                    marker("导入",title:true)
                                    ForEach(0..<max(0,paste.colCount),id:\.self){i in
                                        let column=i+(paste.skipIndex ? 1:0)
                                        value(paste.data[0].indices.contains(column) ? paste.data[0][column]:"",label:true,blue:true)
                                    }
                                }
                            }
                        }
                    }
                }.background(InkUI.stroke)
            }
            .background(Color.white,in:RoundedRectangle(cornerRadius:8))
            .clipShape(RoundedRectangle(cornerRadius:8))
            .overlay{RoundedRectangle(cornerRadius:8).stroke(InkUI.stroke)}
            NoteLine(err ?? "按列顺序写入，将改写 \(touched.replaced) 格、清空 \(touched.erased) 格。"+(paste.atSelection ? "其余内容保持原样。":"粘贴范围以外的旧数据会清空。"),warn:err != nil || touched.erased>0)
            HStack {
                Text("先写入编辑区，保存后才会更新报告。").font(.system(size:12)).foregroundStyle(InkUI.muted)
                Spacer()
                LButton("","返回",boxed:true,action:cancel)
                LButton("checkmark","确认导入",strong:true,action:apply).disabled(err != nil)
            }
        }.padding(22)
    }
    func marker(_ text:String,title:Bool)->some View {
        Text(text).font(.system(size:11.5,weight:title ? .medium:.regular))
            .foregroundStyle(InkUI.muted).frame(width:46,height:29).background(InkUI.wash)
    }
    func value(_ text:String,label:Bool,blue:Bool=false)->some View {
        Text(text.isEmpty ? " ":text).font(.system(size:label ? 11.5:12.5,weight:label ? .medium:.regular).monospacedDigit())
            .foregroundStyle(blue ? InkUI.blue:InkUI.ink).lineLimit(1).minimumScaleFactor(0.86).frame(width:min(260,max(88,floor(809/CGFloat(max(1,paste.colCount)))-1)),height:29)
            .background(blue ? InkUI.sky:label ? InkUI.side:.white).help(text)
    }
}

struct DataPanel:View {
    @ObservedObject var s:Studio
    private let source:MatrixSource?
    @State private var draft:MatrixDraft
    @State private var selected=MatrixIndex()
    @State private var pending:MatrixPaste?
    @State private var undoPaste:MatrixDraft?
    @State private var alert=""
    @State private var discard=false
    private let original:MatrixDraft
    init(s:Studio) {
        self.s=s
        let src=MatrixSource(s)
        source=src
        let data=MatrixDraft(src)
        original=data
        _draft=State(initialValue:data)
    }
    var body:some View {
        Group {
            if let source {
                if let warning=draft.capacityWarning {
                    VStack(spacing:16) {
                        Image(systemName:"tablecells.badge.ellipsis").font(.system(size:30)).foregroundStyle(InkUI.dim)
                        Text(warning).multilineTextAlignment(.center).frame(maxWidth:440)
                        HStack {
                            LButton("doc.on.doc","复制原始数据",boxed:true){
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(source.field.text,forType:.string)
                            }
                            LButton("chevron.left","返回",strong:true){s.panel=nil}
                        }
                    }
                } else if let review=pending {
                    PasteReview(source:source,draft:draft,paste:Binding(get:{pending ?? review},set:{pending=$0}),apply:{apply(source)},cancel:{pending=nil})
                } else {editor(source)}
            } else {
                VStack(spacing:16) {
                    Image(systemName:"link.badge.plus").font(.system(size:30)).foregroundStyle(InkUI.dim)
                    Text("没有找到数据源。请回到图表设置，选择一张已有的数据表。")
                    LButton("chevron.left","返回",boxed:true){s.panel=nil}
                }
            }
        }.frame(width:900,height:610).background(Color.white).foregroundStyle(InkUI.ink)
            .preferredColorScheme(.light).tint(InkUI.blue).interactiveDismissDisabled()
            .alert("未能载入数据",isPresented:Binding(get:{!alert.isEmpty},set:{if !$0 {alert=""}})){Button("好"){alert=""}} message:{Text(alert)}
            .alert("放弃未保存的表格改动？",isPresented:$discard){
                Button("继续编辑",role:.cancel){}
                Button("放弃改动",role:.destructive){s.panel=nil}
            }
    }
    func close() {
        if draft != original {discard=true} else {s.panel=nil}
    }
    private func editor(_ src:MatrixSource)->some View {
        let issue=draft.issue(src)
        let labels=(0..<draft.colCount).map{draft.label($0,source:src)}
        let detail=(src.fromPlot ? "正在编辑曲线源表   ·   ":"")+"第 \(src.page+1) 页   ·   \(draft.rowCount) 行 × \(draft.colCount) 列"+(s.book.sample ? "   ·   示例数据，非实测":"")
        return VStack(alignment:.leading,spacing:12) {
            DialogTitle(symbol:"tablecells",text:src.field.name,detail:detail,onClose:close)
            HStack(spacing:6) {
                LButton("doc.on.clipboard","粘贴表格",boxed:true){pasteBoard(src)}
                LButton("folder","导入 CSV",boxed:true){open(src)}
                LButton("doc.on.doc","复制数据",boxed:true){copyData()}
                if let undo=undoPaste {
                    LButton("arrow.uturn.backward","还原导入",compact:true){draft=undo;undoPaste=nil;selected=MatrixIndex()}
                }
                Spacer(minLength:5)
                if src.isPrinted {
                    Label("已印表头和格线，仅写内容",systemImage:"lock.fill").font(.system(size:12)).foregroundStyle(InkUI.muted)
                } else {
                    dimensions(src)
                }
            }
            NativeMatrix(draft:$draft,selected:$selected,labels:labels,onPaste:{stage($0,title:"剪贴板",src:src,atCell:true)})
                .frame(maxWidth:.infinity,maxHeight:.infinity).clipShape(RoundedRectangle(cornerRadius:8))
                .overlay{RoundedRectangle(cornerRadius:8).stroke(InkUI.stroke,lineWidth:1)}
            HStack(spacing:10) {
                Text("第 \(selected.row+1) 行  ·  \(draft.label(selected.column,source:src))")
                    .lineLimit(1).foregroundStyle(InkUI.blue)
                if !src.isPrinted && src.field.kind == .table {
                    Toggle("绘制格线",isOn:$draft.lines)
                    if !draft.labels.isEmpty {Toggle("书写表头",isOn:$draft.heads)}
                }
                Spacer()
                Text("双击或点按编辑    Tab 换列    回车换行    ⌘V 粘贴表格").foregroundStyle(InkUI.muted).lineLimit(1)
            }.font(.system(size:11.5)).toggleStyle(.checkbox)
            if !src.curves.isEmpty {graphs(src)}
            Hairline()
            HStack(spacing:10) {
                if let issue {NoteLine(issue,warn:true).lineLimit(2)}
                else {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(InkUI.green)
                    Text("已填 \(draft.occupied) 格"+(src.curves.isEmpty ? "":"，保存后更新 \(src.curves.count) 张关联图"))
                        .font(.system(size:12)).foregroundStyle(InkUI.muted)
                }
                Spacer(minLength:6)
                LButton("","取消",boxed:true){close()}
                LButton("checkmark",src.fromPlot ? "保存源表":"保存数据",strong:true){save(src)}
                    .keyboardShortcut("s",modifiers:.command).disabled(issue != nil || !s.canEdit)
            }
        }.padding(.horizontal,22).padding(.vertical,19)
    }
    private func graphs(_ src:MatrixSource)->some View {
        VStack(alignment:.leading,spacing:6) {
            Subhead("关联曲线","编辑时实时预览")
            let str=draft.inkText
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(src.curves) { item in
                        LinkedPlot(item:item,data:str).frame(width:856/CGFloat(min(src.curves.count,5))-8)
                    }
                }
            }.frame(height:88)
        }
    }
    private func dimensions(_ src:MatrixSource)->some View {
        HStack(spacing:5) {
            LButton("minus",compact:true){resize(rows:draft.rowCount-1,cols:draft.colCount)}
                .disabled(draft.rowCount<=1)
            Text("\(draft.rowCount) 行").frame(minWidth:32)
            LButton("plus",compact:true){resize(rows:draft.rowCount+1,cols:draft.colCount)}.disabled(draft.rowCount>=src.maxRows-draft.headerRows)
            Hairline(vertical:true).frame(height:15)
            LButton("minus",compact:true){resize(rows:draft.rowCount,cols:draft.colCount-1)}.disabled(draft.colCount<=1)
            Text("\(draft.colCount) 列").frame(minWidth:32)
            LButton("plus",compact:true){resize(rows:draft.rowCount,cols:draft.colCount+1)}.disabled(draft.colCount>=src.maxCols)
        }.font(.system(size:12).monospacedDigit()).padding(.horizontal,4).background(InkUI.wash,in:RoundedRectangle(cornerRadius:8))
    }
    private func resize(rows:Int,cols:Int) {
        if rows<draft.rowCount && draft.rows.last?.contains(where:{!$0.isEmpty})==true {alert="最后一行还有内容。请先清空，避免丢失数据。";return}
        if cols<draft.colCount && draft.rows.contains(where:{!($0.last ?? "").isEmpty}) {alert="最后一列还有内容。请先清空，避免丢失数据。";return}
        draft.resize(rows,cols)
        selected.row=min(rows-1,selected.row);selected.column=min(cols-1,selected.column)
    }
    private func pasteBoard(_ src:MatrixSource) {
        guard let text=NSPasteboard.general.string(forType:.string) else{alert="剪贴板中没有表格文字。";return}
        stage(text,title:"剪贴板",src:src,atCell:false)
    }
    private func stage(_ text:String,title:String,src:MatrixSource,atCell:Bool) {
        do {pending=try MatrixPaste(text,title:title,selected:selected,source:src,atCell:atCell)}
        catch {alert=error.localizedDescription}
    }
    private func apply(_ src:MatrixSource) {
        guard let p=pending,p.issue(src,draft)==nil else{return}
        undoPaste=draft
        draft=p.applying(to:draft,source:src)
        selected=MatrixIndex(row:p.startRow,column:p.startCol);pending=nil
    }
    private func copyData() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(draft.inkText,forType:.string)
    }
    private func open(_ src:MatrixSource) {
        let p=NSOpenPanel()
        p.allowedContentTypes=[.commaSeparatedText,.plainText,.tabSeparatedText]+["tsv","md"].compactMap{UTType(filenameExtension:$0)}
        p.prompt="预览导入";p.allowsMultipleSelection=false
        guard p.runModal() == .OK,let url=p.url else{return}
        do {
            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<=2_000_000 else{throw LuobiError("请先拆分大于 2 MB 的表格。")}
            let data=try Data(contentsOf:url)
            let gb=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            let encoding:String.Encoding=data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff]) ? .utf16:.utf8
            guard let content=String(data:data,encoding:encoding) ?? String(data:data,encoding:gb) else{throw LuobiError("无法解码表格。请导出为 UTF-8 CSV。")}
            stage(content,title:url.lastPathComponent,src:src,atCell:false)
        } catch {alert=error.localizedDescription}
    }
    private func save(_ src:MatrixSource) {
        guard s.canEdit,draft.issue(src)==nil else{return}
        guard s.book.pages.indices.contains(src.page),let n=s.book.pages[src.page].zones.firstIndex(where:{$0.id==src.field.id}) else {alert="原数据表已被移除，请重新选择。";return}
        var field=src.field
        field.text=draft.inkText
        if field.kind == .table {
            var t=field.table ?? .init()
            if !src.isPrinted {
                t.columns=draft.colCount;t.rows=draft.rowCount+draft.headerRows;t.labels=draft.labels
                if t.widths.count != t.columns {t.widths=[]}
                t.rules=draft.lines;t.headings=draft.heads
            }
            field.table=t
        }
        let replacement=field
        var trial=s.book
        trial.pages[src.page].zones[n]=replacement
        do {_=try trial.checked()} catch {alert=error.localizedDescription;return}
        s.thumbnails.removeValue(forKey:src.page)
        s.mutate(refreshNow:true){book in book.pages[src.page].zones[n]=replacement}
        s.panel=nil
        s.toast(src.curves.isEmpty ? "已更新表格":"已更新第 \(src.page+1) 页数据和 \(src.curves.count) 张关联曲线")
    }
}
