# 我怎么检查落笔有没有改坏

改完排版，我最怕的就是预览看着没问题，一导出，连底下的格子也进去了。所以第一条测试会把 PDF 和 SVG 里的线读回来，一笔一笔对。

在仓库根目录跑下面这些命令。装好完整 Xcode，部分脚本还需要 Python 3。机器不用接。

```bash
bash Tests/InkOnlyChecks.sh
bash Tests/PrintedPlotChecks.sh
bash Tests/BridgeChecks.sh
bash Tests/StreamlinedFlowChecks.sh
bash Tests/WriterDeviceTests.sh
```

- InkOnlyChecks 检查 PDF 和 SVG 的单线轨迹，确认底图不进入笔迹。
- PrintedPlotChecks 核对预印坐标轴、裁切、留白与兼容性。
- BridgeChecks 在临时收件箱中检查草稿、字段、预检、预览和导出。
- StreamlinedFlowChecks 检查快速书写流程。WriterDeviceTests 用内存板覆盖应答丢失、停止与异常状态。

## 如果你改了拖动、换页或者存盘

登录 Mac 桌面后逐条跑。测试会在屏幕外开一个透明窗口，把鼠标事件送进去。碰到「点了没反应」，先检查按钮有没有换位置。把 LUOBI_CAPTURE 设成一个已有的文件夹，失败时可以在那里找截图。

```bash
bash Tests/WorkspaceChecks.sh
LUOBI_CURSOR_TEST=1 bash Tests/WorkspaceChecks.sh
LUOBI_DAILY_TEST=1 LUOBI_WORKSPACE_RUNS=3 bash Tests/WorkspaceChecks.sh
```

第一条从选中表格一直试到保存重开。第二条专门试两张 A4 连着用，第二张还能不能拖 A 点。第三条比较狠，每轮改 240 次，存盘重开，再改一处。等恢复文件落盘，直接结束隔离的测试进程，换个进程看最后那处修改还在不在。

其他脚本包含研究工具与早期界面用例，部分需要外部样本。不要直接批量执行所有脚本。`CodexEditChecks.sh --online` 会发起在线请求。离线结果不能证明实体机的落墨、方向和停机表现。
