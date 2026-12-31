# 离线验证

从仓库根目录运行。需要完整 Xcode，部分脚本还需要 Python 3。下列用例使用合成数据、模拟器或内存端口，无需连接写字机。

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

## 窗口和恢复

需要已登录的 macOS 图形会话。请逐条运行。窗口测试使用透明离屏窗口，点按坐标可能受系统布局影响。测试程序不会开启实体串口。

```bash
bash Tests/WorkspaceChecks.sh
LUOBI_CURSOR_TEST=1 bash Tests/WorkspaceChecks.sh
LUOBI_DAILY_TEST=1 LUOBI_WORKSPACE_RUNS=3 bash Tests/WorkspaceChecks.sh
```

第一条测试编辑器常用操作。第二条覆盖同尺寸换页、A 点微调、旧稿恢复。第三条在隔离目录中每轮做 240 次修改，保存、重开，等自动恢复写入后结束测试子进程，再用新进程核对恢复结果。

其他脚本包含研究工具与早期界面用例，部分需要外部样本。不要直接批量执行所有脚本。`CodexEditChecks.sh --online` 会发起在线请求。离线结果不能证明实体机的落墨、方向和停机表现。
