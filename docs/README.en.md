# Luobi · 落笔

I sat down to write an engine lab report and ended up writing a Mac app for my pen plotter.

[中文](../README.md) · [Download source](https://github.com/richardsh3n/luobi/archive/refs/heads/main.zip) · [Sample sheets](../Resources/Engine.pdf)

![Nine rows of readings being written in a printed form, followed by the torque curve](torque.gif)

*Three columns and one plot from page 3, replayed from Luobi’s stroke paths. My plotter is considerably slower.*

That point at the top of the curve is 26.3 N·m at 1,700 rpm. It’s also sitting right there in the second column. I already had the numbers and the plot on my Mac. Now I had to put them on a sheet of paper that already had half the job printed on it.

Getting a pen to write “26.3” was one thing. Getting it into the right box, without tracing the box again, was the part I cared about. Then I turned the page.

![Luobi running on macOS with four plots linked to the same table](workspace.png)

## Try breaking the curve

The app opens on this page. Click **编辑本页数据** on the right. Find the row for **1700** and change **26.3** to **23.0**, then click **保存数据**. The peak in the top-left plot should turn into a dip. The power column stays as entered. Luobi plots the values you give it.

Press **Shift–Command–B**. The printed grid disappears. The numbers stay exactly where they were. That’s what the pen will draw. **Command–B** brings the paper back.

The [readings](../Resources/Engine-Demo.csv) are made up. You can try this whole thing without a plotter. Export the strokes as a PDF with **Command–E** or save one page as SVG with **Shift–Command–E**.

## Build it

The UI is in Simplified Chinese. You’ll need an Apple silicon Mac and full [Xcode 26 or newer](https://developer.apple.com/support/xcode/) in `/Applications/Xcode.app`. Open Xcode once to finish setup.

```bash
git clone https://github.com/richardsh3n/luobi.git
cd luobi
bash build.sh
open ./build/落笔.app
```

The build needs the macOS 26 SDK or newer for Foundation Models. The app targets macOS 14 and up. I haven’t tested every older release. Editing and export work offline. Codex is optional.

## About the machine

Mine is a Jinqian BtWriter. Start in **零点与书写 → 模拟器 → 进入模拟**. Drag the A badge or the crosshair to move the reference on paper. That gesture won’t jog the machine. Set a fresh reference when you change sheets.

A matching controller can become ready automatically. A GRBL label alone tells you very little about travel, axis direction or the pen lift. Check your own hardware before connecting. The public build was tested offline.

If you own a different machine, [tell me what it is and how far you got](https://github.com/richardsh3n/luobi/issues/new?template=bug.md). Even “it didn’t show up” is useful. Please leave out device IDs and personal handwriting.

If this saved you a few pages of copying, I’d appreciate a star.

[GPL-3.0-only](../LICENSE) · [Third-party licenses](../THIRD_PARTY.md)
