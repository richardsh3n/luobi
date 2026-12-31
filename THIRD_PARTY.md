# 落笔里的字从哪儿来

写字机得知道笔尖从哪儿走到哪儿。这里用到的几套字，取的是笔画中线，或是从字形整理出来的单线路径。能把中文写出来，要感谢下面这些项目和作者。

落笔原创代码采用 [GPL-3.0-only](LICENSE)。字库和 SDT 的上游代码各自沿用原许可。作者、来源和转换记录见 [NOTICE](Resources/NOTICE.txt)。

| 文件 | 来源和处理 | 许可 |
| --- | --- | --- |
| `Resources/PenKai.tsv` | [hanzi-writer-data](https://github.com/chanind/hanzi-writer-data) 2.0.1 和 [Make Me a Hanzi](https://github.com/skishore/makemeahanzi)，提取笔画中线并转换成逐行数据 | [Arphic Public License](Resources/ARPHICPL.TXT) |
| `Resources/LuobiDaily.tsv` | [Long Cang](https://github.com/google/fonts/tree/main/ofl/longcang)，处理为单线笔画 | [SIL OFL 1.1](Resources/Licenses/longcang.OFL.txt) |
| `Resources/LuobiRunning.tsv` | [Zhi Mang Xing](https://github.com/google/fonts/tree/main/ofl/zhimangxing)，处理为单线笔画 | [SIL OFL 1.1](Resources/Licenses/zhimangxing.OFL.txt) |
| `Resources/LuobiBallpoint.tsv` | [JasonHandwriting5](https://github.com/jasonhandwriting/JasonHandwriting)，处理为单线笔画 | [SIL OFL 1.1](Resources/Licenses/JasonHandwriting5.OFL.txt) |
| `Tools/SDTTrial/local/models` | [SDT](https://github.com/dailenson/SDT/tree/ba1da572c5c9947a192672e7de639987b878603f)，独立研究工具所用上游代码 | [MIT](Tools/SDTTrial/local/SDT-LICENSE) |

## 那七页实验报告呢？

开源版用的是一套重新画的空表。底图由 [DemoPaper.swift](Tools/DemoPaper.swift) 从空白页面绘制。项目根目录运行 `xcrun swift Tools/DemoPaper.swift` 会重新生成七页 PDF。演示数据仅用于检验排版。仓库不附带个人字库、训练照片、原始自用表单或第三方模型权重。
