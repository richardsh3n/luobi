# 想一起改落笔？

最容易帮上忙的一件事，是把你碰到的问题说得让我能在自己电脑上再碰一次。

拿之前那个 A 点拖不动的问题举例。「回零不准」听上去像电机丢步。再多说一句「第一页能拖，换了张同样大的纸，第二次拖十字它就不走了」，我就知道该先去看换页时界面记住了什么。

[开个 Issue](https://github.com/richardsh3n/luobi/issues/new?template=bug.md)，写上机器型号、Mac 和落笔版本。能用示例稿复现最好。涉及纸面位置时带上页码、缩放和 A 点位置。别把真实报告、字库或设备地址传上来。

## 直接看代码的话

入口都在 [Sources](Sources/)。

- 选点和换页先看 `Stage.swift`、`DeviceArt.swift`、`DeviceView.swift`。想知道换页后保留了什么，接着看 `Studio.swift` 和 `StudioFiles.swift`。
- 想加一张自己的表，先看 `Templates.swift`。字段和图线的关联在 `Fields.swift`，排版在 `Layout.swift`。
- 字怎么变成一笔一笔的线，见 `Ink.swift`。底图会不会压到字、导出到底画了什么，见 `Overlap.swift` 和 `PlotDrawing.swift`。
- 从纸面到机器，依次看 `Registration.swift`、`Toolpath.swift`、`Controller.swift`、`Transport.swift`。
- 接其他工具，从 [Bridge.md](Bridge.md) 和 `Bridge.swift` 开始。当前窗口的连接看 `LiveLink.swift`，选段改稿看 `CodexEdit.swift`。

## 发 PR 前

普通构建跑 `bash build.sh`。要调试界面或截图，跑 `bash build.sh ./preview-build preview`。[测试目录](Tests/README.md)里按问题列出了对应脚本。

写清改之前、改之后分别是什么表现，附上跑过的测试。界面改动最好有张示例截图。动到设备控制的，请用模拟端口覆盖断连、报警和停止，不用拿真机冒险复现。

只提交自己有权公开的内容。原创代码按 GPL-3.0-only 贡献，第三方文件请保留来源、修改说明和许可，并更新[这份清单](THIRD_PARTY.md)。
