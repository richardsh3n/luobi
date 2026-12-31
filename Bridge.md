# 我在落笔里怎么用 Codex

有时候我就想知道，笔尖对准了页眉，第一笔到底离它多远？

这句不用发给 Codex。按 **⌘L**，输入「第一笔在哪」，落笔自己会在纸上标出来。想换字号、查缺字、看一遍笔画，也可以先在这儿试。

## 什么时候我会把稿子交给 Codex

比如第 6 页那张表，改完还得翻去第 7 页看图。我想让它帮我把两页一起核对，就会在落笔里打开「Codex 实时连接」，然后在接好落笔工具的 Codex 对话里说：

> 第 6 页我改了两行数。你帮我看下，第 7 页那两张图取的是哪两列？先把图给我看一下，别动原稿。

只改一段话更简单。按 **⇧⌘L**，在「问 Codex…」里挑要发的正文。打开窗口时不会发送，点「发送给 Codex」才会用这台 Mac 已登录的账号在线处理，可能消耗用量。

- 每次能勾选 1 到 24 个正文区，名称和正文加起来最多 12,000 字，改稿要求最多 1,200 字。
- 选区编号、名称、正文和要求会发出去。表格、公式区、底图、照片和字库不会自动附上。你写在正文里的个人信息也会一起发，点发送前看一眼。
- 收到结果后可以对着原文和笔迹看。点「应用改动」才更新，之后能撤销。数字、单位或排版检查没过，原稿会保留。只收到建议时，可以选「记入对话」。

要另外起一份，按 **⌘K** 打开「Codex 草稿箱」。双击打开，点「复制编号」拿到 `draft_id`。每次 `luobi_compose` 都会新建副本。

## 发出去的图里有没有原纸？

默认没有。想核对套写位置，才需要把底图也带上。记得先看看上面有没有姓名或别的个人资料。

| 输出 | 画面或文件内容 |
|---|---|
| 默认 PNG 预览、当前页 PNG · 仅笔迹 | 只看新增笔迹。`luobi_preview` 默认关闭底图，返回 `output_layer` 为 `ink_only`。 |
| 套写对照图 PNG · 仅供预览 | 有底图时，将笔迹叠在原纸上检查位置。仅在 `luobi_preview` 中明确传入 `"backdrop": true` 才请求对照图，返回 `output_layer` 为 `proof_only`。请勿将对照图当作书写原稿。 |
| 整册 PDF、当前页单线 SVG | 始终只含新增笔迹，返回 `output_layer` 为 `ink_only`、`backdrop` 为 `false`。`luobi_export` 会忽略旧参数 `backdrop`，即使传入 `true` 也不会导出底图。 |

手工添加的文字、图线和自建表格的格线也属于新增笔迹。使用预印表格时，请先看「只看要写的笔迹」，确认没有重复输入已印内容。发动机原理的七页空白模板和单独的底图不会生成可书写笔画。通用伏安法模板自带可书写的表头和格线，适合在空白纸上作表。

本机草稿保存在落笔的「Codex 草稿箱」，可在草稿箱中选择在 Finder 显示。为保留手写效果和对纸位置，可编辑的 `.luobi` 草稿可能包含个人字库、字形参数或原纸图片。请按个人文稿保管。关闭实时连接会停止控制当前窗口，已生成的本机草稿仍会保留，知道编号的工具仍可读取相应草稿。

收起对话栏不会关闭实时连接。实时连接允许 Codex 通过草稿编号读取对应稿件的正文、填写区和表格内容。发给 Codex 的资料、工具返回的文字和预览图会进入对话。请求对照图时，图中的原纸内容也会随图显示。工具不会返回整份个人字库、拟合参数或底图原始文件，包含个人笔迹资料或自定义底图的草稿也不会在创建和打开时返回工程文件路径。

## 给自己接工具

原生应用提供标准输入输出 MCP 服务和命令行工具，共用排版、字库和图表引擎。工具以落笔生成的草稿编号读稿，不能读取任意路径、覆盖磁盘上的原稿、执行串口命令或操作实体写字机。要在纸上书写，仍须在应用中核对对纸位置并确认。

| 工具 | 用途 |
|---|---|
| luobi_current | 无参数。查看落笔实时状态、当前 draft_id、页码、对纸点，以及有笔迹时的第一笔位置。 |
| luobi_focus | 针对当前稿切页、缩放、查看原纸与笔迹、标记对纸点和第一笔、屏幕预演、检查、应用直接副本、撤销或重做。 |
| luobi_templates | 不带参数列出模板。指定 template 可看各页区域名、稳定编号、表格列名、曲线绑定和对纸点。指定 draft_id 可读对应草稿的内容。 |
| luobi_compose | 从模板或已有草稿副本生成新手稿。参数中的 fields 按区域编号、唯一名称或 UUID 填写。 |
| luobi_preflight | 检查缺字、区域溢出、重叠、无效数据和空白位置。可用 page 只看某页。 |
| luobi_preview | 返回 PNG，默认仅笔迹。明确设置 `"backdrop": true` 可查看套写对照图。 |
| luobi_export | 导出仅含新增笔迹的整册 PDF 或单页 SVG。 |
| luobi_open | 通过 macOS 把手稿交给落笔打开。打开请求不会驱动电机。 |

查出一个数塞不进格子，软件能提醒你。把 1700 抄成 7100，光靠排版检查可看不出来。缺的数留空，演示数据用 `example`，有实际测量记录才用 `measured`。预检不检查实机。

## 改当前这份稿，先分清两个编号

`source_id` 指向你从哪份稿开始改，返回的 `draft_id` 指向新副本。最容易搞反的是最后一步。应用时，把当前稿编号放在 `draft_id`，把你看过的那份副本放在 `target_id`。

1. 调用 `luobi_current` 获取当前编号。检查 `connected` 和 `editable` 是否均为 true。弹窗、对纸或书写期间暂时不能改稿。未连接时，可以继续用下面的离线模板和草稿工具。
2. 只想查看时，使用 `luobi_focus` 并传入 `draft_id` 和 `action`。可选 `page` 从 1 开始。想改稿时，先对该编号调用 `luobi_templates`，查明正文、字段及版式。修改已有填写区时，建议同时传回它的 `signature`，防止内容变化或选错字段。
3. 对这一份 `draft_id` 调用 `luobi_compose`。返回的 `source_id` 是原编号，`draft_id` 是修改稿编号。用修改稿编号预检并查看预览。发现缺字、溢出或底图疑似压线时先核对。
4. 用 `luobi_focus` 的 `apply` 将修改应用到当前稿。操作完成后重新读取 `luobi_current`，继续使用最新编号。如果原稿有变化，重新读取并从最新版本生成副本。其他手稿、间接副本及被外部修改过的文件无法直接应用。

| action | 作用 |
|---|---|
| page、fit、zoom | 翻页、适配页面或缩放。只有 zoom 需要同名参数，范围为 0.5 到 4，1 表示适配页面。 |
| original、ink、compare | 查看原纸、笔迹或对照效果。 |
| first_ink | 在画面上标出对纸点 A 和第一笔的位置。只显示标记，不会移动笔架、落笔或启动书写。 |
| replay、inspect | 在画面中预演笔画或打开页面检查器。预演前先切到目标页，等 `rendering` 为 false。 |
| apply、undo、redo | 应用副本、撤销或重做。只有 apply 接受并要求 target_id。撤销和重做针对整本手稿最近的修改，不能指定其他页。 |

### 第一笔离 A 点有多远

先切到目标页，等 `luobi_current` 返回 `rendering` 为 `false`，再用当前稿号调用 `luobi_focus`。`first_ink` 会将画面适配到整页，在原纸上显示位置标记，全程只在屏幕上操作。

~~~json
{"draft_id":"<当前编号>","action":"first_ink"}
~~~

纸张左上角为原点，向右为 X 正方向，向下为 Y 正方向，单位为毫米。对纸点 A 可以是页眉线左端或纸张左上角，实际第一笔由手稿内容决定。通过 `luobi_current` 可以读取这些纸面坐标。

| 返回字段 | 如何使用 |
|---|---|
| `reference_mm.name` | 查看本页采用的对纸基准。 |
| `reference_mm.a`、`reference_mm.b` | 两个参考点相对于纸张左上角的 `[x, y]`。印刷页眉线可用左右两端作参考点。 |
| `first_ink_mm.paper` | 第一笔落下的位置，按纸张左上角算起，格式为 `[x, y]`。 |
| `first_ink_mm.from_a` | 第一笔相对于 A 点的偏移 `[dx, dy]`。例如 `[3, 90]` 表示从 A 点向右 3 毫米、向下 90 毫米。 |
| `first_ink_mm.field` | 第一笔所属的填写区名称，自由正文显示为「正文」。 |
| `start_markers` | 当前画面是否正在显示位置标记。 |

排版和底图检查完成后，当前纸面有笔迹且没有阻止预演的问题时，才会返回 `first_ink_mm`。这些坐标仅供预览和核对，不可直接当作机器坐标。空白页没有第一笔，屏幕上的 A 点标记也不会变成墨点。

### 只动第 2 页，其他页留着

下面是按页修改的 `luobi_compose` 参数。手稿里的个人字库、底图和已有图表会随副本保留。

~~~json
{
  "draft_id": "<当前编号>",
  "page_edits": [
    {"page": 2, "format": {
      "size": 4.8, "pitch": 7, "gap": 0.3, "nib": 0.38,
      "use_personal": true, "use_traits": true, "pen_rhythm": true
    }}
  ]
}
~~~

每页最多出现一次。无填写区的自由正文也可在单页对象内传 `text`。有填写区时使用 `fields`。字号和行距会同步调整正文框，自动适配仍可能缩小实际字号。数据、公式和图表标签保留清晰写法。

选 AI 写法前先查这页的 `format.ai_available`。这里只列出正文里有候选且没有本人原字的字。字体 `face` 需匹配 `profile_base`，且 `use_personal` 和 `use_traits` 均启用。可在 `format` 中加入 `"ai_picks":[{"char":"速","choice":"joined"}]`，其中「速」需换成实际可选的字。用 `clear` 选清晰写法，`joined` 选连写，`reset` 恢复原先拟合。工具无法上传或改写字库。

## 给实验报告填数

- engine 为发动机原理七页空白表，engine_demo 为非实测示范。实验一数据表 p3.1 最多 10 行、每行 9 列。实验二 p6.1 最多 6 行、每行 7 列。按模板列顺序填写，不传印好的表头和序号。第 6 页数据会同步更新第 7 页的曲线。
- lab 与 lab_demo 分别提供伏安法手稿的待填版和示例版。plain 为自由正文，custom 可精确布置文字、公式、表格、线稿与曲线，calibration 为校准卡。
- 页码、页内分页和图表列号从 1 开始。`rect_mm` 依次表示左边距、上边距、宽度和高度。自定义页面的 `reference_mm` 输入为两个端点组成的数组 `[[xA,yA],[xB,yB]]`，可指定已印刷的参考线。实时状态中的同名字段另含基准名称，采用上表的对象格式。
- 表格的 rows 接收嵌套数组。保留小数位时传字符串，比如 "3.00"。空格用空字符串占位。独立曲线可直接传 X 和 Y 两列。关联曲线填写 graph.source，更新表格后曲线会随之重绘。
- 公式可用 Unicode 数学符号、简单上下标与单个分式。paths 是相对于线稿框的折线数组，每个点由两个 0 至 1 的数表示。每条折线对应一次落笔。

### 在预印坐标上只补曲线和测点

先量原纸上实际绘图区的左上角、宽和高，读出两根轴各自的最小值和最大值。将这些尺寸填入 `rect_mm`，启用 `graph.printed_axes`。图框四边直接对应量程边界，不留边距，X 向右增大，Y 向上增大。标题、坐标轴、刻度、数字和轴标签都不会重画。只传 `axes: false` 会保留普通图表的排版边距。

下面是可传给 `luobi_compose` 或粘贴到报告导入窗口的合成样例。原纸绘图区从纸张左上角向右 45 mm、向下 150 mm，宽 120 mm、高 72 mm，两轴均为 0 到 6。这一页直接按数据画图，不另画来源表。示例数据会在图框外保留「示例数据，非实测」标记。

~~~json
{
  "template": "custom",
  "data_kind": "example",
  "pages": [{
    "paper": "A4",
    "elements": [{
      "type": "plot",
      "name": "原纸曲线",
      "rect_mm": [45, 150, 120, 72],
      "rows": [[1, 1], [2, 3], [3, 4], [4, 3], [5, 1]],
      "graph": {
        "printed_axes": true,
        "x_range": [0, 6],
        "y_range": [0, 6],
        "style": "smooth",
        "points": true
      }
    }]
  }]
}
~~~

图框高 72 mm，纵轴从 0 到 6，一格就是 12 mm。第三个点原来在纸面 (105, 174) mm。把第三行改成 `[3, 5]`，它就该到 (105, 162) mm。其他四个点不动。测点用半径 1 mm 的空心圆表示，曲线在圆内留白。只要平滑曲线或折线时，可设 `points: false`。散点图始终显示测点。

- 新图须传 `x_range` 和 `y_range`，每项均为两个有限数值组成的 `[下限, 上限]`，跨度须大于 1e-10。不会从测点或底图推测印刷量程。超量程的数据会在预检时报错，请核对原纸和数据。
- 修改已有草稿时，先用 `luobi_templates` 查询图表字段。若已明确设置两轴范围且图框与原纸吻合，`fields` 只需传 `[{"field":"p1.1","graph":{"printed_axes":true}}]`。改为 `false` 可恢复普通图框。未指定的图表设置、列号及来源绑定保持不变。已关联表格的曲线应修改来源表中的读数。
- 查询结果中的 `rect_role` 为 `plot_area` 表示原纸绘图区，`chart_box` 表示普通图框。`draws_axes` 表示是否绘制坐标轴。`graph.axes` 保留普通模式的选择，套印时即使为 `true` 也不会绘轴。已设完整上下限时，`graph` 会返回相应的 `x_range` 或 `y_range`。
- 旧图默认保持普通排版。含套印图的页面按页面格式第 2 版保存，需用落笔 1.1.1 或更高版本打开，以免旧版按普通图框重排。

## 在终端里试一遍

### 打开一份稿子，先别连机器

从源码构建后，先把一份可读取的手稿放在当前目录，文件名以 `report.luobi` 为例。启动参数需要完整路径，示例用当前目录自动拼接。

~~~sh
BIN="$PWD/build/落笔.app/Contents/MacOS/Luobi"
"$BIN" --setup-draft "$PWD/report.luobi"
~~~

`--setup-draft` 是本机应用启动参数。它打开手稿并切到仅笔迹视图，等待排版完成，设备仍离线且没有其他弹窗时才显示「零点与书写」。它不会打开串口、开启 Codex 实时连接、授权点动、试笔或书写。匹配的设备可能自动就绪，请优先使用模拟器。

### 用命令行改副本

MCP 的八个工具和 `--cli` 均不提供设备动作。`luobi_open` 只请求打开草稿，`first_ink` 只显示位置，`replay` 只在屏幕预演。`luobi_current` 中的 `connected` 表示手稿实时连接状态，无法授权设备运动。

把 BIN 设为应用包内的可执行文件绝对路径。用 --mcp 启动 JSON-RPC stdio 服务。用 --cli 运行单个工具，参数是从标准输入读取的 JSON 对象。命令行 preview 会在收件箱保存 PNG，MCP preview 直接返回图片。

~~~sh
echo '{}' | "$BIN" --cli current
echo '{"draft_id":"<当前编号>","action":"first_ink"}' | "$BIN" --cli focus
echo '{"draft_id":"<当前编号>","action":"zoom","page":2,"zoom":1.6}' | "$BIN" --cli focus
echo '{"draft_id":"<当前编号>","page_edits":[{"page":2,"format":{"nib":0.38}}]}' | "$BIN" --cli compose
echo '{"draft_id":"<修改稿编号>","page":2}' | "$BIN" --cli preview
echo '{"draft_id":"<当前编号>","action":"apply","target_id":"<修改稿编号>","page":2}' | "$BIN" --cli focus
~~~

~~~sh
echo '{"template":"engine"}' | "$BIN" --cli templates
echo '{"template":"engine_demo"}' | "$BIN" --cli compose
~~~

把结果中的草稿编号放进下面的 `draft_id`。两次 PNG 预览依次查看新增笔迹和原纸对照效果。PDF 和 SVG 都只导出新增笔迹。

~~~sh
echo '{"draft_id":"<UUID>","page":3}' | "$BIN" --cli preflight
echo '{"draft_id":"<UUID>","page":3}' | "$BIN" --cli preview
echo '{"draft_id":"<UUID>","page":3,"backdrop":true}' | "$BIN" --cli preview
echo '{"draft_id":"<UUID>","format":"pdf"}' | "$BIN" --cli export
echo '{"draft_id":"<UUID>","format":"svg","page":3}' | "$BIN" --cli export
echo '{"draft_id":"<UUID>"}' | "$BIN" --cli open
~~~

以下数据仅用于展示实验二的跨页绘图。表格的值与原稿的实测信息相互独立。

~~~json
{
  "template": "engine",
  "title": "排放曲线演示",
  "data_kind": "example",
  "preferred_page": 6,
  "fields": [
    {"field": "实验二目的", "text": "观察不同转速下的尾气成分变化。"},
    {"field": "p6.1", "rows": [
      [800, "0.48", "13.4", 135, 24, "1.18", 85],
      [1400, "0.24", "14.1", 84, 48, "0.72", 86],
      [2400, "0.15", "14.5", 58, 69, "0.47", 89]
    ]}
  ]
}
~~~

要将 ChatGPT 整理出的报告交给落笔，可用这种结构作为 compose 输入。尺寸单位为毫米。示例中的连线取决于表格的第 1、2 列，修改表格便会更新图形。

~~~json
{
  "template": "custom",
  "title": "转速模拟",
  "data_kind": "example",
  "format": {"style": "natural", "nib": 0.38},
  "pages": [{
    "paper": "A4",
    "title": "数据与曲线",
    "reference_mm": [[24.47, 19.18], [185.50, 19.18]],
    "elements": [
      {"name":"说明","type":"text","rect_mm":[24,31,160,14],"text":"根据转矩和转速计算功率。"},
      {"name":"功率","type":"formula","rect_mm":[24,48,150,20],"text":"P = \\frac{Tn}{9550}"},
      {"name":"原表","type":"table","rect_mm":[24,75,160,54],"table":{"labels":["转速","转矩"]},"rows":[[800,"2.50"],[900,"3.10"],[1100,"3.60"]]},
      {"name":"转矩曲线","type":"plot","rect_mm":[24,140,160,80],"graph":{"source":"原表","x_column":1,"y_column":2,"style":"smooth","caption":"转矩","x_label":"n (r/min)","y_label":"T (N·m)"}},
      {"name":"示意图","type":"drawing","rect_mm":[24,236,40,22],"paths":[[[0,1],[0.5,0],[1,1],[0,1]]]}
    ]
  }]
}
~~~

## 怎么检查自己接对了

我会先跑 `BridgeChecks.sh` 看编号和预览，再跑 `LiveChecks.sh` 试当前窗口。这些脚本都不用接写字机。

| 命令 | 检查内容 |
|---|---|
| `bash Tests/InkOnlyChecks.sh` | 离线核对空白模板、纯底图、正文、替换底图后的每笔路径和两类抬笔程序，解析仅笔迹 PDF 和 SVG。可再传入实验一第一页个人手稿的 `.luobi` 路径及待核对的仅笔迹 PDF 路径。 |
| `bash Tests/BridgeChecks.sh` | 用临时草稿箱和模拟的当前稿检查 MCP 与命令行，覆盖字段签名、版本关系、笔迹继承、默认预览、仅笔迹导出、预印量程、测点原位坐标、表格联动和非法参数。 |
| `bash Tests/LiveChecks.sh` | 在隔离的应用实例与独立客户端之间测试实时连接、视图切换、改稿、撤销、过期编号和断开连接。 |
| `bash Tests/ChatChecks.sh` | 检查本机对话指令、当前选区和视图切换。 |
| `bash Tests/CodexEditChecks.sh` | 默认离线验证发送范围和改稿审核。额外传入 `--online` 才会使用固定样例请求一次在线改稿，可能消耗 Codex 用量。 |
