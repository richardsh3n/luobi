# Luobi 落笔

[中文](../README.md)　[Source ZIP](https://github.com/richardsh3n/luobi/archive/refs/heads/main.zip)　[Device notes in Chinese](device.md)

I study automotive engineering and write a lot of lab reports. I bought a pen plotter, had a hard time with the software on my Mac, and ended up writing my own. Luobi is what I use now.

![Luobi on macOS with an engine test report open to a table and four plots](workspace.png)

Our lab sheets come with the tables already printed. The tables sit in different places from one page to the next, so I added a draggable reference point. Each page keeps its own setting.

I added plotting because the same nine readings on this sheet go into four graphs. Now I enter the data once. If the axes are already on the paper, I mark the plot area and enter the axis limits so the pen draws just the points and the curve.

![Three columns of readings and the corresponding torque curve](torque.gif)

*An accelerated replay of the strokes from page 3. The blue header and grid are part of the paper.*

## Try the sample without a plotter

Open page 3 of the engine report. Click **编辑本页数据**, change the torque at 1700 rpm from **26.3** to **23.0**, then click **保存数据**. A dip appears in the torque curve. Power has its own column and stays unchanged.

Press **⇧⌘B** to see just the pen strokes. Press **⌘B** to check them against the printed sheet. The [blank PDF](../Resources/Engine.pdf) and [sample readings](../Resources/Engine-Demo.csv) are included in the repository.

## Other paper and handwriting

Use a PDF or photo as a background and draw boxes where you want the pen to write. Save a form or envelope layout as a `.luobi` file to reuse it. Export a PDF of the strokes, a single page as SVG, or a PNG showing the strokes over the original sheet.

Luobi follows the centre lines of Chinese characters. You can also collect characters from photos of your own notes. Check the replay before plotting since a photo doesn't capture stroke order.

## Build on Apple silicon

Install the full [Xcode 26 or later](https://developer.apple.com/support/xcode/) at `/Applications/Xcode.app` and launch it once. Building requires the macOS 26 SDK or later. The deployment target is macOS 14. I haven't tested every OS version.

```bash
git clone https://github.com/richardsh3n/luobi.git
cd luobi
bash build.sh
open ./build/落笔.app
```

For a ZIP download, run the last two lines in the extracted folder. Layout works offline without an API key.

I use a JinQian (金千) BtWriter. For a dry run, choose **零点与书写 → 模拟器 → 进入模拟**. Verify travel limits, axis directions and pen lift before connecting hardware. GRBL support alone doesn't establish compatibility.

[User guide](guide.md) · [Codex integration](../Bridge.md) · [Contributing](../CONTRIBUTING.md) · [GPL-3.0-only](../LICENSE) · [Third-party licences](../THIRD_PARTY.md)
