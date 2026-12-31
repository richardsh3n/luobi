import Foundation

/// Physical page coordinates (mm) for the original A4 worksheets. All printed
/// rules, row numbers, headers and signature fields belong to the backdrop.
enum Templates {
    private static func area(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->Area {
        Area(x:x,y:y,w:w,h:h)
    }
    private static func style(_ seed:UInt64)->Format {
        var f=Format();f.choose(.a4)
        f.paper = .blank;f.size=4.8;f.pitch=7.6;f.gap=0.24;f.nib=0.32
        f.script = .natural;f.face = .line;f.variation=0.42;f.seed=seed
        return f
    }
    private static func text(_ name:String,_ body:String,_ x:Double,_ y:Double,_ w:Double,_ h:Double,
                             _ size:Double?=nil,_ pitch:Double?=nil,center:Bool=false,legend:Bool=false)->Zone {
        var z=Zone(name:name,text:body,area:area(x,y,w,h))
        z.size=size;z.pitch=pitch;z.center=center;z.isLegend=legend
        return z
    }
    private static func plot(_ name:String,_ caption:String,_ unit:String,_ box:Area,_ table:Zone,
                             _ col:Int,_ x0:Double,_ x1:Double,_ y0:Double,_ y1:Double,
                             _ xLabel:String="n (r/min)",ticks:Int=5)->Zone {
        var z=Zone(name:name,text:"",area:box);z.kind = .plot;z.size=4.05
        var g=GraphSpec()
        g.caption=caption;g.xlabel=xLabel;g.ylabel=unit
        g.lowerX=x0;g.upperX=x1;g.lowerY=y0;g.upperY=y1
        g.source=table.id;g.xColumn=0;g.yColumn=col;g.ticksX=ticks;g.ticksY=3
        z.graph=g
        return z
    }
    private static func stable(_ family:Int,_ page:Int,_ index:Int)->UUID {
        UUID(uuidString:String(format:"1195D4B1-050C-46ED-9000-%04d%04d%04d",family,page,index))!
    }
    private static func page(_ family:Int,_ n:Int,_ title:String,_ zones:[Zone])->Manuscript {
        var p=Manuscript(title:title,style:style(UInt64(642+79*n)))
        p.zones=zones.enumerated().map { i,old in
            var z=old;z.id=stable(family,n,i+1);return z
        }
        if family==1 {
            p.template = .engine;p.templatePage=n-1
            if [2,3,4,6,7].contains(n) {p.reference = .engineHeader}
        }
        return p
    }
    private static func table(_ experiment:Int,_ data:String)->Zone {
        // Column boundaries are the centres of the .17 mm printed rules.
        let first=experiment==1
        let xs:[Double]=first
            ? [31.155,45.045,57.485,70.015,85.005,99.995,119.975,140.035,159.515,180.005]
            : [23.025,46.485,69.850,93.215,116.675,140.035,163.495,186.855]
        let y=first ? 69.005:74.335
        let end=first ? 143.845:134.365
        let names=first
            ? ["转速 (r/min)","转矩 (N·m)","功率 (kW)","油耗量 (kg/h)","油耗率 (g/kWh)","出水温度 (℃)","机油温度 (℃)","机油压力 (kPa)","排气温度 (℃)"]
            : ["转速 (r/min)","CO (%)","CO₂ (%)","HC (ppm)","NOx (ppm)","O₂ (%)","机油温度 (℃)"]
        var z=Zone(name:first ? "实验一数据":"实验二数据",text:data,area:area(xs[0],y,xs.last!-xs[0],end-y))
        z.id=stable(1,first ? 3:6,1);z.kind = .table;z.size=first ? 4.05:4.7
        z.table=TableSpec(rows:first ? 10:6,columns:xs.count-1,
            widths:zip(xs.dropFirst(),xs).map{$0-$1},labels:names,rules:false,headings:false)
        return z
    }
    /// Data here are the earlier, explicitly synthetic pre-lab examples.
    /// Narrow printed cells show the same precision as the accompanying guide.
    private static func exampleData()->(String,String) {
        let url=Bundle.main.url(forResource:"Engine-Demo",withExtension:"csv") ?? URL(fileURLWithPath:"Resources/Engine-Demo.csv")
        guard let csv=try? String(contentsOf:url,encoding:.utf8) else {return ("","")}
        func number(_ field:String,_ places:Int)->String {
            guard let n=Double(field) else{return field}
            return String(format:"%.*f",locale:Locale(identifier:"en_US_POSIX"),places,n)
        }
        var speed=[[String]](),exhaust=[[String]]()
        for row in LabData.parse(csv) {
            guard let first=row.first,Int(first) != nil else{continue}
            if row.count==12 {
                speed.append([row[0],number(row[4],1),number(row[5],2),number(row[6],2),number(row[7],0)]+Array(row[8...11]))
            } else if row.count==7 {
                exhaust.append([row[0],number(row[1],2),number(row[2],1),row[3],row[4],number(row[5],2),row[6]])
            }
        }
        return (LabData.serialize(speed),LabData.serialize(exhaust))
    }
    private static func identity(_ first:Bool)->[Zone] {
        let name=first ? "实验一":"实验二"
        let dy=first ? 0:2.88
        return [
            text(name+"地点","",46.8,70.5+dy,26,5.6,4.1,5,center:true),
            text(name+"日期","",95.3,70.5+dy,20.1,5.6,3.8,5,center:true),
            text(name+"指导教师","",139.9,70.5+dy,17.8,5.6,4.1,5,center:true),
            text(name+"同组成员","",51.0,84.6+dy,106,5.6,4.1,5,center:true)
        ]
    }
    static func engine(sample:Bool)->Notebook {
        let d=sample ? exampleData():("","")
        let speed=table(1,d.0),exhaust=table(2,d.1)
        let p1=page(1,1,"封面",[
            text("班级","",97,136.3,33.2,6.5,5.1,6,center:true),
            text("学号","",97,145.5,33.2,6.5,4.2,6,center:true),
            text("姓名","",97,154.7,33.2,6.5,5.1,6,center:true)
        ])
        let p2=page(1,2,"速度特性 · 实验步骤",identity(true)+[
            text("实验一目的","　　掌握汽油机速度特性的测试方法，研究节气门开度一定时，转矩、功率和有效燃油消耗率随转速的变化，确定经济转速范围。",27,108,155,17.5,4.65,7.2),
            text("实验一设备","　　汽油机、测功机、油耗仪。",27,137,155,22),
            text("实验一步骤","""
            1、检查台架连接、油路、冷却系统和仪表，启动汽油机，逐步加负荷预热，使冷却水出水温度保持在 75 至 85 摄氏度。
            2、调节节气门和测功机，使转速为 1950 至 2050 r/min，测功机读数为 40 至 60 N。固定节气门开度，之后只改变测功机负荷。
            3、减小负荷，将转速升至 2380 至 2420 r/min。工况稳定后记录转速和测功机读数，对消耗 100 mL 燃油所需的时间测两次，取平均值。
            4、逐步增加负荷，每次降速 100 或 200 r/min，直至 1200 r/min。各点重复测量，同步记录出水温度、机油温度、机油压力和排气温度。
            5、以转速为横坐标、测功机读数为纵坐标绘制监督曲线，核查测点。
            6、逐渐卸载，低速空载运转数分钟后停机，整理数据，清理台架。
            """,27,173,155,91,4.65,7.45)
        ])
        let p3=page(1,3,"速度特性 · 数据与曲线",[
            speed,
            text("实验一数据说明","示例数据，非实测",32,146,98,7.5,4.0,6,center:true,legend:true),
            plot("转矩曲线","转矩","T (N·m)",area(23,168.5,78.5,48.5),speed,1,1000,2600,20,28),
            plot("有效功率曲线","有效功率","P (kW)",area(108,168.5,78.5,48.5),speed,2,1000,2600,2,6),
            plot("油耗量曲线","油耗量","B (kg/h)",area(23,221.5,78.5,48.5),speed,3,1000,2600,1,2),
            plot("有效燃油消耗率曲线","有效燃油消耗率","(g/kWh)",area(108,221.5,78.5,48.5),speed,4,1000,2600,280,440)
        ])
        let p4=page(1,4,"速度特性 · 分析与思考",[
            text("实验一结果分析","""
            　　按示例数据，转矩在 1700 r/min 时最大，为 26.3 N·m。此后转矩虽下降，但转速仍在升高。由 P = Tn / 9550 可知，功率取决于两者的乘积，在 2200 r/min 时达到各测点中的最大值 5.30 kW。
            　　将每小时油耗量乘以 1000，再除以有效功率，得到有效燃油消耗率。1200 r/min 时每小时耗油最少，但输出功率也较低，单位有效功的油耗较大。1800 r/min 时油耗率最低，约为 296 g/kWh。
            　　因此，在给定开度和所选测点下，1800 r/min 附近较经济。这组示例不能用来确定其他负荷下的最佳转速。
            """,27,43,155,78),
            text("实验一思考题一","""
            　　汽油机节气门全开时，转矩、有效功率和有效燃油消耗率等随转速变化的关系称为外特性。节气门保持在某一固定的部分开度时，测得的上述关系称为部分速度特性。
            　　不同的部分开度对应不同的曲线。仅固定节气门开度，不能据此认定所测曲线就是外特性。
            """,27,142,155,48),
            text("实验一思考题二","""
            　　测出汽油机在各转速下所能输出的最大转矩和有效功率，确定最大转矩、最大功率及各自对应的转速。
            　　用这些数据可以评价发动机的动力性，分析转速降低时的转矩储备，并为选择传动比、确定换挡转速和整车动力性计算提供依据。
            """,27,206,155,60)
        ])
        let p5=page(1,5,"排放性能 · 实验步骤",identity(false)+[
            text("实验二目的","　　了解汽车排放标准及废气分析仪的工作原理，掌握不同转速下尾气成分的测量方法，分析各组分浓度随转速变化的原因。",27,112,155,21),
            text("实验二设备","　　汽车发动机、废气分析仪及配套转速夹、油温探头和采样管。",27,148,155,20),
            text("实验二步骤","""
            1、启动发动机，怠速预热至冷却液和润滑油温度达到 85 摄氏度。
            2、打开分析仪电源和气泵，设置发动机最高转速，选择双怠速模式。
            3、将转速夹装在第一缸点火高压线上，箭头朝向火花塞。将油温探头插入机油标尺孔，确认转速和油温读数正常。
            4、在额定怠速下，将采样管插入排气管至少 30 cm。按仪器提示完成采样，记录转速、油温和五种气体的浓度。
            5、逐步升至最高转速的 40%，在至少五个不同转速下稳定后测量，记录 CO、CO₂、HC、NOx 和 O₂ 的读数，按仪器提示取出采样管。
            6、低速空载运转数分钟后停机，整理数据，分别绘制排放曲线。
            """,27,183,155,84,4.65,7.35)
        ])
        let p6=page(1,6,"排放性能 · 数据与曲线",[
            exhaust,
            text("实验二数据说明","示例数据，非实测。HC 和 NOx 的单位为 ppm。",26,138.5,115,10,3.95,6,center:true,legend:true),
            plot("一氧化碳曲线","一氧化碳","CO (%)",area(23,171,78.5,48),exhaust,1,600,2600,0,0.6),
            plot("二氧化碳曲线","二氧化碳","CO₂ (%)",area(108,171,78.5,48),exhaust,2,600,2600,13,15),
            plot("氧气曲线","氧气","O₂ (%)",area(25,223,159,47),exhaust,5,600,2600,0,1.4)
        ])
        let p7=page(1,7,"排放性能 · 分析与思考",[
            plot("碳氢化合物曲线","碳氢化合物","HC (ppm)",area(23,28,78.5,66),exhaust,3,600,2600,40,160),
            plot("氮氧化物曲线","氮氧化物","NOx (ppm)",area(108,28,78.5,66),exhaust,4,600,2600,0,100),
            text("排放曲线说明","示例数据，非实测",33,98,144,9,4.1,6,center:true,legend:true),
            text("实验二思考题一","""
            　　混合气浓度、点火提前角、发动机负荷和转速都会影响燃烧。混合气过浓时氧气不足，CO 增多。过稀引起失火时，未燃的 HC 会增多。高温、富氧和较长的高温停留时间有利于 NOx 生成。
            　　冷却液温度、燃油雾化、点火状况以及三元催化器的温度和转化效率也会影响排气管出口处的浓度。
            """,27,142,155,49),
            text("实验二思考题二","""
            　　示例中，转速从 800 升至 2000 r/min 时，CO 从 0.48% 降至 0.13%，HC 从 135 降至 54 ppm，CO₂ 上升而 O₂ 下降。这与混合改善、燃烧更充分相符，催化器升温也可能使 CO 和 HC 降低。
            　　NOx 先升后降，可能与燃烧温度升高及高温停留时间缩短有关。到 2400 r/min 时，CO 和 HC 略有回升。仅凭浓度无法判定排放总量，还需排气流量等数据。
            """,27,206,155,62)
        ])
        var book=Notebook(name:"发动机原理 · 示例",pages:[p1,p2,p3,p4,p5,p6,p7],sample:true,templateKey:"engine",preferred:2)
        if !sample {
            book=book.clearEntries()
            for i in book.pages.indices {
                for j in book.pages[i].zones.indices where book.pages[i].zones[j].kind == .plot {
                    // No assumptions about actual readings or their range.
                    book.pages[i].zones[j].graph?.lowerX=nil;book.pages[i].zones[j].graph?.upperX=nil
                    book.pages[i].zones[j].graph?.lowerY=nil;book.pages[i].zones[j].graph?.upperY=nil
                }
            }
        }
        return book
    }

    static func lab()->Notebook {
        var formula=text("计算公式",#"R = \frac{U}{I}"#,23,61,50,16,5.3)
        formula.kind = .formula
        var t=Zone(name:"实验数据",text:"1\t0.10\t10\n2\t0.20\t10\n3\t0.30\t10\n4\t0.40\t10\n5\t0.50\t10",area:area(23,98,164,57))
        t.kind = .table;t.id=stable(2,1,8);t.size=4.65
        t.table=TableSpec(rows:6,columns:3,widths:[1,1,1],labels:["电压 U (V)","电流 I (A)","电阻 R (Ω)"],rules:true,headings:true)
        var figure=plot("伏安特性曲线","电阻的伏安特性","I (A)",area(29,164,150,70),t,1,0,6,0,0.6,"电压 U (V)",ticks:7)
        figure.graph?.style = .line;figure.graph?.ticksY=4
        let p=page(2,1,"伏安法测电阻",[
            text("标题","伏安法测电阻",22,17,166,13,8.5,10,center:true),
            text("数据说明","示例数据，非实测",22,31,166,7,3.6,6,center:true,legend:true),
            text("实验目的","一、实验目的与原理",23,42,164,7,5.2),
            text("原理正文","改变定值电阻两端的电压，记录电流，观察二者的关系。",23,51,164,8),
            formula,
            text("变量说明","电压 U 以 V 计，电流 I 以 A 计。\n两者之比即为电阻 R，单位为 Ω。",74,61,113,16,4.55,7.4),
            text("数据标题","二、实验记录",23,85,164,8,5.2),
            t,figure,
            text("分析标题","三、结果分析",23,241,164,8,5.2),
            text("结果分析","　　这组示例中的电压每升高 1 V，电流就增加 0.10 A。各点的电压与电流之比均为 10 Ω，伏安特性曲线呈直线。",23,252,164,27)
        ])
        return Notebook(name:"伏安法测电阻 · 示例",pages:[p],sample:true,templateKey:"lab")
    }
    static func calibration()->Notebook {
        // The four crosshair centres define the 100 x 100 square exactly.
        // Keep the extensions outside the square to avoid double-inking its edges.
        var mark=Zone(name:"100 mm 校准框",text:"",area:area(7,7,106,106))
        mark.kind = .drawing
        let a=3.0/106,b=103.0/106
        var paths:Glyph=[[Pt(a,a),Pt(b,a),Pt(b,b),Pt(a,b),Pt(a,a)]]
        for x in [a,b] {for y in [a,b] {
            paths.append([Pt(x==a ? 0:1,y),Pt(x,y),Pt(x,y==a ? 0:1)])
        }}
        mark.paths=paths
        var p=page(3,1,"100 mm 校准卡",[mark])
        p.style.variation=0;p.style.script = .formal
        return Notebook(name:"100 mm 校准卡",pages:[p],templateKey:"calibration")
    }
}
