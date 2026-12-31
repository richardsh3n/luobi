import SwiftUI
import AppKit

extension Color {
    init(rgb:Int){self.init(.sRGB,red:Double((rgb>>16)&255)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255,opacity:1)}
}
enum InkUI {
    static let blue=Color(rgb:0x3159DB),ink=Color(rgb:0x1C2434),muted=Color(rgb:0x676F80)
    static let dim=Color(rgb:0x8A91A0),stroke=Color(rgb:0xE1E4EA),wash=Color(rgb:0xF4F5F8)
    static let side=Color(rgb:0xF9FAFC),surface=Color(rgb:0xEBEDF2),sky=Color(rgb:0xE8EEFE)
    static let orange=Color(rgb:0xB55F18),green=Color(rgb:0x138364),red=Color(rgb:0xCE483A)
}
struct Hairline:View {
    var vertical=false
    var body:some View {Rectangle().fill(InkUI.stroke).frame(width:vertical ? 1:nil,height:vertical ? nil:1)}
}
struct LBButtonStyle:ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @State private var hovering=false
    var strong=false
    var selected=false
    var boxed=false
    var compact=false
    var destructive=false
    func makeBody(configuration:Configuration)->some View {
        let base:Color=destructive ? InkUI.red:InkUI.blue
        let fg=strong ? Color.white:selected || destructive ? base:InkUI.ink
        let bg=strong ? base:selected ? InkUI.sky:hovering ? Color.black.opacity(0.055):boxed ? Color.white:Color.clear
        return configuration.label
            .font(.system(size:compact ? 12:13,weight:strong || selected ? .semibold:.medium))
            .foregroundStyle(fg)
            .padding(.horizontal,strong ? 15:boxed ? 11:compact ? 6:8)
            .frame(height:strong ? 34:compact ? 26:30)
            .background(RoundedRectangle(cornerRadius:8,style:.continuous).fill(bg))
            .overlay{if boxed && !strong && !selected {RoundedRectangle(cornerRadius:8).stroke(InkUI.stroke,lineWidth:1)}}
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.38:configuration.isPressed ? 0.70:1)
            .onHover{hovering=$0}
    }
}
struct LButton:View {
    let icon:String
    let name:String
    var style:LBButtonStyle
    let action:()->Void
    init(_ icon:String,_ name:String="",strong:Bool=false,selected:Bool=false,boxed:Bool=false,compact:Bool=false,destructive:Bool=false,action:@escaping ()->Void) {
        self.icon=icon;self.name=name;self.action=action
        self.style=LBButtonStyle(strong:strong,selected:selected,boxed:boxed,compact:compact,destructive:destructive)
    }
    var body:some View {
        Button(action:action) {
            HStack(spacing:6) {
                if !icon.isEmpty{Image(systemName:icon).font(.system(size:style.compact ? 12:14,weight:.medium)).frame(minWidth:15)}
                if !name.isEmpty{Text(name).lineLimit(1)}
            }
        }.buttonStyle(style)
    }
}
struct PrimaryAction:View {
    let name:String
    var image:String
    var blue:Bool
    var run:()->Void
    init(_ name:String,_ image:String="",blue:Bool=false,action:@escaping ()->Void){self.name=name;self.image=image;self.blue=blue;self.run=action}
    var body:some View {
        Button(action:run){HStack(spacing:6){
            if !image.isEmpty{Image(systemName:image)}
            Text(name).lineLimit(1)
        }.frame(maxWidth:.infinity)}
        .buttonStyle(LBButtonStyle(strong:blue,boxed:true))
    }
}
struct Subhead:View {
    let title:String
    var trailing:String
    init(_ title:String,_ trailing:String=""){self.title=title;self.trailing=trailing}
    var body:some View {
        HStack{Text(title).font(.system(size:13,weight:.semibold)).foregroundStyle(InkUI.ink)
            Spacer(minLength:3)
            if !trailing.isEmpty {Text(trailing).font(.system(size:11)).foregroundStyle(InkUI.muted)}
        }
    }
}
struct NumericBox:View {
    let label:String
    @Binding var value:Double
    var range:ClosedRange<Double>
    var unit:String
    var digits:Int
    var step:Double
    @State private var input=""
    @FocusState private var editing:Bool
    init(_ label:String,_ v:Binding<Double>,_ range:ClosedRange<Double>,unit:String="mm",digits:Int=2,step:Double=0.1){
        self.label=label;self._value=v;self.range=range;self.unit=unit;self.digits=digits;self.step=step
    }
    func commit(){
        if let n=Double(input.replacingOccurrences(of:",",with:".")),n.isFinite {
            value=n.clamped(range.lowerBound,range.upperBound)
        }
        input=decimal(value,digits)
    }
    var body:some View {
        HStack(spacing:4){
            if !label.isEmpty {Text(label).foregroundStyle(InkUI.muted).font(.system(size:11.5)).fixedSize()}
            TextField("",text:$input).focused($editing)
                .font(.system(size:12.5,weight:.medium).monospacedDigit()).textFieldStyle(.plain).multilineTextAlignment(.trailing)
                .frame(minWidth:25).onAppear{input=decimal(value,digits)}
                .onChange(of:value){_,n in if !editing {input=decimal(n,digits)}}
                .onChange(of:editing){_,active in if !active{commit()}}
                .onSubmit{commit();editing=false}
                .onMoveCommand {direction in
                    if direction == .up || direction == .down {
                        input=decimal((value+(direction == .up ? step:-step)).clamped(range.lowerBound,range.upperBound),digits);commit()
                    }
                }
            if !unit.isEmpty {Text(unit).font(.system(size:10.5)).foregroundStyle(InkUI.dim).fixedSize()}
        }.padding(.horizontal,8).frame(height:31).frame(maxWidth:.infinity)
            .background(InkUI.wash,in:RoundedRectangle(cornerRadius:7))
            .overlay{RoundedRectangle(cornerRadius:7).stroke(editing ? InkUI.blue:Color.clear,lineWidth:1.2)}
    }
}
struct OptionStrip:View {
    let names:[String]
    let selected:Int
    let action:(Int)->Void
    var body:some View {
        HStack(spacing:2){
            ForEach(names.indices,id:\.self) {i in
                Button {action(i)} label:{
                    Text(names[i]).font(.system(size:12,weight:selected==i ? .semibold:.regular))
                        .foregroundStyle(selected==i ? InkUI.ink:InkUI.muted)
                        .frame(maxWidth:.infinity).frame(height:26)
                        .background{if selected==i{RoundedRectangle(cornerRadius:6).fill(.white).shadow(color:.black.opacity(0.1),radius:1,y:1)}}
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(3).background(InkUI.wash,in:RoundedRectangle(cornerRadius:8))
    }
}
struct NoteLine:View {
    var text:String
    var warn:Bool
    init(_ text:String,warn:Bool=false){self.text=text;self.warn=warn}
    var body:some View {Text(text).font(.system(size:12)).foregroundStyle(warn ? InkUI.orange:InkUI.muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)}
}
struct InlineTitle:View {
    @Binding var text:String
    var placeholder="名称"
    var body:some View {
        TextField(placeholder,text:$text).textFieldStyle(.plain).font(.system(size:14,weight:.semibold))
            .padding(.horizontal,9).frame(height:32).background(InkUI.wash,in:RoundedRectangle(cornerRadius:7))
    }
}
struct PaperPad:View {
    @Binding var text:String
    var placeholder:String="输入内容"
    var minH:CGFloat=120
    var body:some View {
        ZStack(alignment:.topLeading){
            if text.isEmpty{Text(placeholder).foregroundStyle(InkUI.dim).padding(.horizontal,12).padding(.top,10).allowsHitTesting(false)}
            TextEditor(text:$text).font(.system(size:14)).lineSpacing(4)
                .scrollContentBackground(.hidden).padding(.horizontal,7).padding(.vertical,9)
        }.frame(minHeight:minH).background(Color.white,in:RoundedRectangle(cornerRadius:9))
            .overlay{RoundedRectangle(cornerRadius:9).stroke(InkUI.stroke,lineWidth:1)}
    }
}
struct DialogTitle:View {
    var symbol:String
    var text:String
    var detail:String
    let onClose:()->Void
    var body:some View {
        HStack(spacing:12){
            Image(systemName:symbol).font(.system(size:18,weight:.medium)).foregroundStyle(InkUI.blue).frame(width:38,height:38).background(InkUI.sky,in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:3){
                Text(text).font(.system(size:17,weight:.semibold))
                Text(detail).font(.system(size:12)).foregroundStyle(InkUI.muted)
            }
            Spacer()
            LButton("xmark",action:onClose).keyboardShortcut(.cancelAction)
        }
    }
}
struct LBLogo:Shape {
    func path(in r:CGRect)->Path {
        var p=Path()
        func pt(_ a:Double,_ b:Double)->CGPoint{CGPoint(x:a*r.width,y:b*r.height)}
        p.move(to:pt(0.15,0.64));p.addCurve(to:pt(0.65,0.19),control1:pt(0.47,0.45),control2:pt(0.81,0.08))
        p.addCurve(to:pt(0.37,0.79),control1:pt(0.53,0.26),control2:pt(0.22,0.83))
        p.addCurve(to:pt(0.87,0.61),control1:pt(0.48,0.76),control2:pt(0.68,0.49))
        return p
    }
}
