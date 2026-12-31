# 落笔 Luobi

[English](docs/README.en.md)　[下载源码](https://github.com/richardsh3n/luobi/archive/refs/heads/main.zip)　[使用说明](docs/guide.md)　[设备兼容性](docs/device.md)

我学车辆工程，平时有一堆实验报告要写。买了台写字机，配套的软件在 Mac 上用着不太顺手，就自己写了一个。落笔是我现在用的这套。

![落笔在 macOS 上排版《发动机原理》实验报告，左侧是七页手稿，中间是数据表和四张曲线图](docs/workspace.png)

我用的实验报告纸，表格都已经印好了。比方说写完第一页，换了张纸，第二页的表格位置跟前一页不一样，得重新找个基准点。在落笔里可以直接拖动这个点，每页单独保存。

后来我把画图也加了进去。拿上面这页来说，做完一次发动机转速特性实验，九组数据要填进表里，还得画四张图。现在我只填一次表。碰到坐标轴也印好了的纸，框一下绘图区，填好量程，就可以只画测点和曲线。

![同一组数据填入表格并画出转矩曲线](docs/torque.gif)

*第 3 页局部，按软件生成的笔画加速回放。蓝色表头和格线在原纸上。*

## 试试这份报告

仓库里有一份重新画的[七页空表](Resources/Engine.pdf)和一组[示例数据](Resources/Engine-Demo.csv)。不用接写字机就能试。

打开《发动机原理》示例第 3 页，点「编辑本页数据」，把 1700 r/min 那行的转矩从 **26.3** 改成 **23.0**，保存。转矩曲线中间会多一个凹口。功率是单独录入的，数值保持不变。

按 **⇧⌘B** 隐藏底图，只看笔尖要走的线。按 **⌘B** 放回原纸，对照一下数字在格子里的位置。

## 换成自己的纸和字

把 PDF 或照片当底图，在哪儿写就在哪儿框一块。除了实验报告，拿来填记录单、写信封也可以。排好的稿子存成 `.luobi`，下次换内容还能沿用原来的位置。

落笔用一条条线记录每个字，写一个「口」，笔尖沿着笔画走，粗细取决于夹上去的那支笔。可以直接用内置字库，也可以从自己的笔记照片里挑字，存成一套个人笔迹。照片里没有笔顺，导入后建议先看一遍回放。

只需要电子稿的话，可以导出整本 PDF、单页 SVG 或带底图的对照 PNG。

## 在 Mac 上运行

目前提供源码。构建需要 Apple 芯片的 Mac 和完整版 [Xcode 26 或更新版本](https://developer.apple.com/support/xcode/)，包含 macOS 26 或更新的 SDK。把 Xcode 放在 `/Applications/Xcode.app`，首次使用先启动一次。

```bash
git clone https://github.com/richardsh3n/luobi.git
cd luobi
bash build.sh
open ./build/落笔.app
```

下载 ZIP 后，在解压目录执行最后两行即可。应用最低部署目标为 macOS 14，未逐版验证。日常排版在本机完成，无需 API Key。

我用的是金千 BtWriter。其他机型请先看[设备说明](docs/device.md)，即使同样用 GRBL，轴向、行程和抬笔方式也可能不同。想体验书写流程，可以在「零点与书写」里选「模拟器 → 进入模拟」。

[笔迹与排版](docs/guide.md) · [Codex 接口](Bridge.md) · [参与开发](CONTRIBUTING.md) · [GPL-3.0-only](LICENSE) · [字库与第三方许可](THIRD_PARTY.md)
