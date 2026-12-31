# 参与落笔开发

遇到问题时，先尝试用内置示例和模拟器复现。请说明 macOS 版本、应用版本、操作顺序、期望结果和实际结果。涉及套写时，附上纸张尺寸、缩放比例、当前页和 A 点位置。请用合成示例替换个人资料。

## 从哪里开始读

| 要改的内容 | 源码入口 |
| --- | --- |
| 窗口、手稿与恢复 | `Main.swift`、`Workspace.swift`、`Studio.swift`、`StudioFiles.swift` |
| 页面坐标、文字、表格与曲线 | `Model.swift`、`Layout.swift`、`Fields.swift`、`Templates.swift` |
| 单线笔迹、压线检查与导出 | `Ink.swift`、`Overlap.swift`、`PlotDrawing.swift` |
| 纸面选点、预览与设备界面 | `Stage.swift`、`DeviceArt.swift`、`DeviceView.swift` |
| 轨迹、状态机与串口 | `Registration.swift`、`Toolpath.swift`、`Controller.swift`、`Transport.swift` |
| 草稿与可选的 Codex 连接 | `Bridge.swift`、`LiveLink.swift`、`CodexEdit.swift` |

以上文件在 [Sources](Sources/) 目录下。应用使用 SwiftUI、AppKit 和 macOS 系统框架。开发时运行 `bash build.sh ./preview-build preview`。普通构建运行 `bash build.sh`，生成 arm64 本地签名应用。

## 提交前

选择与修改相关的[离线测试](Tests/README.md)，在 PR 里写清楚验证了什么、还有什么未验证。涉及真实运动的改动请附模拟端口回归，说明连接丢失、报警和停止路径。不要求连接真实机器。涉及界面的改动尽量附上使用内置示例的截图。

请确认你有权贡献代码或数据。原创代码按本项目 GPL-3.0-only 许可提交。引入第三方文件时保留来源、修改说明和相应许可。不要提交本地账号、原始笔记、个人手稿或凭据。
