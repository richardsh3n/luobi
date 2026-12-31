# 代码、字库和示例材料

落笔原创代码使用 [GNU GPL v3.0 only](LICENSE)。下列随附材料保留各自的许可、作者信息和使用条件。完整说明见 [Resources/NOTICE.txt](Resources/NOTICE.txt)。

| 文件 | 来源和处理 | 许可 |
| --- | --- | --- |
| `Resources/PenKai.tsv` | [hanzi-writer-data](https://github.com/chanind/hanzi-writer-data) 2.0.1 和 [Make Me a Hanzi](https://github.com/skishore/makemeahanzi)，提取笔画中线并转换成逐行数据 | [Arphic Public License](Resources/ARPHICPL.TXT) |
| `Resources/LuobiDaily.tsv` | [Long Cang](https://github.com/google/fonts/tree/main/ofl/longcang)，处理为单线笔画 | [SIL OFL 1.1](Resources/Licenses/longcang.OFL.txt) |
| `Resources/LuobiRunning.tsv` | [Zhi Mang Xing](https://github.com/google/fonts/tree/main/ofl/zhimangxing)，处理为单线笔画 | [SIL OFL 1.1](Resources/Licenses/zhimangxing.OFL.txt) |
| `Resources/LuobiBallpoint.tsv` | [JasonHandwriting5](https://github.com/jasonhandwriting/JasonHandwriting)，处理为单线笔画 | [SIL OFL 1.1](Resources/Licenses/JasonHandwriting5.OFL.txt) |
| `Tools/SDTTrial/local/models` | [SDT](https://github.com/dailenson/SDT/tree/ba1da572c5c9947a192672e7de639987b878603f)，独立研究工具所用上游代码 | [MIT](Tools/SDTTrial/local/SDT-LICENSE) |

公开示例底图由 [DemoPaper.swift](Tools/DemoPaper.swift) 从空白页面绘制。项目根目录运行 `xcrun swift Tools/DemoPaper.swift` 会重新生成七页 PDF。演示数据仅用于检验排版。仓库不附带个人字库、训练照片、原始自用表单或第三方模型权重。
