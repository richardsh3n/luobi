import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Store editing text unchanged. Incomplete typed numbers, including "-" and
// a comma decimal separator, must never fall back to a prior valid value.
struct DeviceDraft:Equatable {
    var jinqian:Bool
    // All four choices are absolute, measured from the original paper.
    // Preserve the difference between an old profile and explicit "original".
    var selectedOrientation:PaperOrientation?
    var orientation:PaperOrientation {
        get {selectedOrientation ?? .normal}
        set {selectedOrientation=newValue}
    }
    var mode:LiftType
    var invertX:Bool,invertY:Bool,swap:Bool
    var travelX:String,travelY:String,zDrop:String,zFeed:String,up:String,down:String
    var write:String,travel:String,dwell:String
    var measuredX:String,measuredY:String
    init(_ p:MachineProfile) {
        jinqian=p.jinqian==true
        if p.rotated180 != nil || p.mirrored != nil {selectedOrientation=p.orientation}
        mode=p.mode;invertX=p.invertX;invertY=p.invertY;swap=p.swap
        travelX=decimal(p.maxX,3);travelY=decimal(p.maxY,3)
        zDrop=p.zDrop==0 ? "":decimal(p.zDrop,3)
        zFeed=decimal(p.zFeed,3)
        up=p.mode == .servo ? decimal(p.servoUp,3):""
        down=p.mode == .servo ? decimal(p.servoDown,3):""
        write=decimal(p.writeFeed,3);travel=decimal(p.travelFeed,3);dwell=decimal(p.waitMS,2)
        measuredX=decimal(100/max(p.scaleX,0.001),4);measuredY=decimal(100/max(p.scaleY,0.001),4)
    }
    func result(_ limits:[Int:Double])throws->MachineProfile {
        func converted(_ input:String,_ key:String)throws->Double {
            let clean=input.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"，",with:".").replacingOccurrences(of:",",with:".").replacingOccurrences(of:"−",with:"-")
            guard let n=Double(clean),n.isFinite,abs(n)<1_000_000 else{throw LuobiError("请填写有效的\(key)。")}
            return n
        }
        var p=MachineProfile()
        p.jinqian=jinqian ? true:nil
        if let selectedOrientation {p.orientation=selectedOrientation}
        p.mode=mode;p.invertX=invertX;p.invertY=invertY;p.swap=swap
        guard mode != .unset else{throw LuobiError("请按原机设置选择抬笔方式。")}
        p.maxX=try converted(travelX,"X 行程");p.maxY=try converted(travelY,"Y 行程")
        p.writeFeed=try converted(write,"书写速度");p.travelFeed=try converted(travel,"移动速度")
        p.waitMS=try converted(dwell,"等待时间")
        if mode == .z {
            p.zDrop=try converted(zDrop,"落笔位移");p.zFeed=try converted(zFeed,"Z 轴速度")
        } else {
            p.servoUp=try converted(up,"抬笔值");p.servoDown=try converted(down,"落笔值")
        }
        p.scaleX=100/(try converted(measuredX,"X 实测长度"))
        p.scaleY=100/(try converted(measuredY,"Y 实测长度"))
        if let issue=p.validation {throw LuobiError(issue)}
        if let x=limits[130],x>0,p.maxX>x+0.1 {throw LuobiError("X 可用行程不能超过控制器报告的 \(decimal(x)) mm。")}
        if let y=limits[131],y>0,p.maxY>y+0.1 {throw LuobiError("Y 可用行程不能超过控制器报告的 \(decimal(y)) mm。")}
        if let z=limits[132],z>0,p.mode == .z,abs(p.zDrop)>z+0.001 {throw LuobiError("落笔位移超过 Z 轴行程。")}
        return p
    }
}
struct DeviceSettings:View {
    @Binding var draft:DeviceDraft
    var limits:[Int:Double]
    @State private var advanced=false
    @State private var scaling=false
    private var limitsHint:String {
        if let x=limits[130],let y=limits[131] {
            return "控制器报告 X \(decimal(x)) / Y \(decimal(y)) mm。请填写实际可用行程。"
        }
        return "请核对有效行程，避开压纸夹和机架。"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            VStack(alignment:.leading,spacing:7) {
                HStack(alignment:.top,spacing:12) {
                    VStack(alignment:.leading,spacing:7) {
                        HStack(spacing:8) {
                            Text("抬笔方式").font(.system(size:13,weight:.semibold))
                            Spacer(minLength:0)
                            LegacyLiftButton(draft:$draft,limits:limits).fixedSize()
                        }
                        Picker("抬笔方式",selection:$draft.mode) {
                            ForEach(LiftType.allCases,id:\.self) {kind in Text(kind.rawValue).tag(kind)}
                        }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(height:24)
                    }.frame(width:186)
                    VStack(alignment:.leading,spacing:7) {
                        HStack(spacing:5) {
                            Image(systemName:"rotate.right").font(.system(size:12,weight:.semibold))
                            Text("纸面朝向").font(.system(size:13,weight:.semibold))
                            Spacer()
                            if draft.jinqian && draft.orientation != .flipY {
                                Button { draft.orientation = .flipY } label:{
                                    Text("本机建议 · 上下翻转").font(.system(size:11,weight:.semibold))
                                        .padding(.horizontal,7).frame(height:17)
                                        .background(DeviceColor.blue.opacity(0.09),in:Capsule())
                                }.buttonStyle(.plain).fixedSize()
                                    .help("相对原方向选「上下翻转」，纸面向右为 X+，向下为 Y+。无需再点左右翻转，机器不会立即移动。")
                            } else if draft.jinqian {
                                Text("向右 X+ · 向下 Y+").font(.system(size:11,weight:.semibold))
                            } else {
                                Text("相对原方向 · 预览保持正向").font(.system(size:11)).foregroundStyle(DeviceColor.muted)
                            }
                        }.foregroundStyle(DeviceColor.blue)
                        Picker("纸面朝向",selection:$draft.orientation) {
                            ForEach(PaperOrientation.allCases,id:\.self) {option in Text(option.rawValue).tag(option)}
                        }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
                            .frame(maxWidth:.infinity,alignment:.leading).frame(height:24)
                            .help("四种朝向都相对于原方向，互不叠加。只改变点动和书写方向，切换时机器不会移动。")
                    }.frame(maxWidth:.infinity)
                }
                if draft.mode == .z {
                    HStack(spacing:12) {
                        DeviceNumberField(label:"落笔相对位移（带正负号）",value:$draft.zDrop,units:"mm")
                        DeviceNumberField(label:"Z 轴速度",value:$draft.zFeed,units:"mm/min")
                    }
                    DeviceNote(text:draft.jinqian ? "金千默认下行 5 mm。静止时笔尖可能贴纸，移动前请亲眼确认持续离纸。":"以亲眼确认笔尖悬空的位置为基准。Z 负方向落笔时填负数，反之填正数。",color:draft.jinqian ? DeviceColor.amber:DeviceColor.muted)
                } else if draft.mode == .servo {
                    HStack(spacing:12) {
                        DeviceNumberField(label:"抬笔 S 值",value:$draft.up)
                        DeviceNumberField(label:"落笔 S 值",value:$draft.down)
                    }
                    DeviceNote(icon:"exclamationmark.triangle",text:"仅用于确认采用 M3 S 控笔的写字机。请从旧软件抄入参数，禁止连接激光头或主轴。",color:DeviceColor.amber)
                } else {
                    DeviceNote(text:"从奎享的机器设置核对笔控类型。只看到“默认 Grbl”还无法确定抬笔方式。")
                }
            }
            Divider()
            HStack(spacing:12) {
                DeviceNumberField(label:"X 可用行程",value:$draft.travelX,units:"mm")
                DeviceNumberField(label:"Y 可用行程",value:$draft.travelY,units:"mm")
            }
            DeviceNote(text:limitsHint)
            HStack(spacing:22) {
                Toggle("交换 X / Y",isOn:$draft.swap)
                Toggle("反向 X",isOn:$draft.invertX)
                Toggle("反向 Y",isOn:$draft.invertY)
            }.toggleStyle(.checkbox).font(.system(size:12))
            DisclosureGroup("速度与等待",isExpanded:$advanced) {
                HStack(spacing:8) {
                    DeviceNumberField(label:"书写",value:$draft.write,units:"mm/min")
                    DeviceNumberField(label:"空走",value:$draft.travel,units:"mm/min")
                    DeviceNumberField(label:"抬落笔后等待",value:$draft.dwell,units:"ms")
                }.padding(.top,6)
            }
            DisclosureGroup("100 mm 比例修正（可选）",isExpanded:$scaling) {
                VStack(alignment:.leading,spacing:10) {
                    DeviceNote(text:"用未修正的 100 mm 校准卡测量两轴长度。按机器物理轴填写，未测量时保留 100。只在软件内换算坐标。")
                    HStack(spacing:10) {
                        DeviceNumberField(label:"机器 X 实测",value:$draft.measuredX,units:"mm")
                        DeviceNumberField(label:"机器 Y 实测",value:$draft.measuredY,units:"mm")
                        Button("重置"){draft.measuredX="100";draft.measuredY="100"}.buttonStyle(DeviceButtonStyle(height:30)).padding(.top,17)
                    }
                }.padding(.top,7)
            }
        }.foregroundStyle(DeviceColor.ink)
    }
}

// The file never becomes a program. Only these fields may change, and only
// when the user accepts the reviewed values in a still-open settings draft.
extension DeviceDraft {
    func legacyBlock(_ p:LegacyProfile,limits:[Int:Double])->String? {
        if let laser=limits[32],laser != 0 {return "控制器报告激光模式，不能填入参数。"}
        if p.kind == .z {
            if let z=limits[132],z>0,abs(p.displacement)>z+0.001 {return "候选位移超过已知的 Z 轴行程，不能填入。"}
        } else if limits[30] != nil || limits[31] != nil {
            var candidate=MachineProfile()
            candidate.mode = .servo;candidate.servoUp=p.up;candidate.servoDown=p.down
            return candidate.servoIssue(limits)
        }
        return nil
    }
    mutating func acceptLegacy(_ p:LegacyProfile,limits:[Int:Double],confirmed:Bool) {
        guard confirmed,legacyBlock(p,limits:limits)==nil else{return}
        jinqian=false
        switch p.kind {
        case .z:mode = .z;zDrop=fixed(p.displacement)
        case .servo:mode = .servo;up=fixed(p.up);down=fixed(p.down)
        }
    }
}

private struct LegacyReading:Identifiable {
    let id=UUID()
    let name:String
    let result:Result<LegacyProfile,Error>
}

// Also usable offline without a draft, e.g. before a user has a USB cable.
struct LegacyLiftButton:View {
    var draft:Binding<DeviceDraft>?
    var limits:[Int:Double]=[:]
    @State private var reading=false
    @State private var review:LegacyReading?
    var body:some View {
        Button(action:choose) {
            HStack(spacing:5) {
                if reading {ProgressView().controlSize(.small)}
                else {Image(systemName:"doc.text.magnifyingglass")}
                Text(reading ? "正在分析…":"分析旧 G-code…")
            }.font(.system(size:12,weight:.medium)).foregroundStyle(DeviceColor.blue)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(reading)
            .help("只读分析本地 .nc、.gcode 或 .txt 文件，不发送任何指令。")
            .sheet(item:$review){item in
                LegacyReview(item:item,draft:draft,limits:limits){review=nil}
            }
    }
    private func choose() {
        let picker=NSOpenPanel()
        picker.title="分析写字机旧文件"
        picker.message="请选择奎享导出的写字机样本，至少包含两笔。仅读取本地文件，不会运行指令。"
        picker.prompt="只读分析"
        picker.canChooseDirectories=false;picker.allowsMultipleSelection=false;picker.resolvesAliases=false
        picker.allowedContentTypes=["nc","gcode","txt"].compactMap{UTType(filenameExtension:$0)}
        guard picker.runModal() == .OK,let url=picker.url else{return}
        reading=true
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result {try LegacyProfile.read(url)}
            DispatchQueue.main.async {
                reading=false
                review=LegacyReading(name:url.lastPathComponent,result:result)
            }
        }
    }
}

private struct LegacyReview:View {
    let item:LegacyReading
    var draft:Binding<DeviceDraft>?
    let limits:[Int:Double]
    let close:()->Void
    @State private var verified=false
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:"doc.text.magnifyingglass").font(.system(size:21,weight:.medium))
                    .foregroundStyle(DeviceColor.blue).frame(width:42,height:42)
                    .background(DeviceColor.blue.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
                VStack(alignment:.leading,spacing:4) {
                    Text("旧文件分析").font(.system(size:17,weight:.semibold))
                    Text(item.name).lineLimit(1).truncationMode(.middle).foregroundStyle(DeviceColor.muted).font(.system(size:12))
                }
                Spacer()
                Label("仅读取",systemImage:"lock").font(.system(size:12)).foregroundStyle(DeviceColor.muted)
            }
            switch item.result {
            case .success(let candidate):details(candidate)
            case .failure(let error):
                Text("未提取参数").font(.system(size:14,weight:.semibold))
                DeviceNote(icon:"exclamationmark.triangle",text:error.localizedDescription,color:DeviceColor.amber)
                DeviceNote(text:"原设置没有变化。可回到奎享的机器设置中核对抬笔方式和数值。")
                HStack {Spacer();dismissButton}
            }
        }.padding(22).frame(width:480).fixedSize(horizontal:false,vertical:true)
            .background(.white).foregroundStyle(DeviceColor.ink).tint(DeviceColor.blue).preferredColorScheme(.light)
    }
    private var dismissButton:some View {
        Button("关闭",action:close).buttonStyle(DeviceButtonStyle()).keyboardShortcut(.cancelAction)
    }
    private func metric(_ heading:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(heading).font(.system(size:11.5)).foregroundStyle(DeviceColor.muted)
            Text(value).lineLimit(1).minimumScaleFactor(0.7).font(.system(size:16,weight:.semibold,design:.monospaced))
                .textSelection(.enabled)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    @ViewBuilder private func details(_ p:LegacyProfile)->some View {
        let z=p.kind == .z
        let conflict=draft?.wrappedValue.legacyBlock(p,limits:limits)
        Text(z ? "候选方式  ·  Z 轴步进":"候选方式  ·  舵机 M3 S").font(.system(size:14,weight:.semibold))
        HStack(spacing:8) {
            metric("抬笔", (z ? "Z":"S")+fixed(p.up))
            metric("落笔", (z ? "Z":"S")+fixed(p.down))
            if z {
                metric("落笔相对位移", (p.displacement>0 ? "+":"")+fixed(p.displacement)+" mm")
            }
        }.padding(13).background(DeviceColor.fog,in:RoundedRectangle(cornerRadius:10))
        VStack(alignment:.leading,spacing:6) {
            Text("G21 毫米  ·  G90 绝对坐标  ·  \(p.cycles) 组完整动作").font(.system(size:12.5,weight:.medium))
            Text("抬笔 → G0 空走 → 落笔 → G1 书写 → 再抬笔")
            Text("首组对应行号  "+p.evidence.map(String.init).joined(separator:" → ")).monospacedDigit().textSelection(.enabled)
        }.font(.system(size:12)).foregroundStyle(DeviceColor.muted)
        DeviceNote(icon:"exclamationmark.triangle",text:z
                   ? "请核对奎享中抬落笔的高度和方向。只取两者的差值，绝对高度不沿用。"
                   : "M3 S 也能控制主轴或激光。文件无法证明硬件类型，须核对原机和奎享中的两项 S 值。",
                   color:DeviceColor.amber)
        if let conflict {DeviceNote(icon:"xmark.octagon",text:conflict,color:DeviceColor.red)}
        else if draft != nil {
            Toggle("已与奎享原设置核对，确认是无激光、无主轴的纯写字机。",isOn:$verified)
                .toggleStyle(.checkbox).font(.system(size:12.5,weight:.medium))
        } else {DeviceNote(text:"仅供核对。连接后可在“抬笔方式”中手动填入，或再次分析并确认。")}
        Divider()
        HStack(spacing:10) {
            Text("没有执行文件，也没有更改设备。").foregroundStyle(DeviceColor.muted).font(.system(size:11.5))
            Spacer(minLength:1)
            dismissButton
            if let draft,conflict==nil {
                Button("仅填入草稿") {
                    guard verified else{return}
                    var updated=draft.wrappedValue
                    updated.acceptLegacy(p,limits:limits,confirmed:verified)
                    draft.wrappedValue=updated
                    close()
                }.buttonStyle(DeviceButtonStyle(tone:.main)).disabled(!verified)
            }
        }
    }
}
