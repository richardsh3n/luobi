# Luobi · 落笔

[中文](../README.md) · [Sample worksheet](../Resources/Engine.pdf) · [Build and tests](../CONTRIBUTING.md)

Luobi is a native macOS workspace for Chinese handwriting and pen plotters. The interface is in Simplified Chinese.

We started with a stack of preprinted lab sheets. The numbers were already in a spreadsheet. Getting them onto paper meant fitting decimals between narrow rules, keeping graphs in sync and finding a new reference point every time we changed sheets.

Luobi keeps the printed page and the strokes you add on separate layers. Import a scan or PDF, position fields in millimetres, link plots to table columns and watch the pen path before writing. Export the new strokes alone as PDF, SVG or PNG. You can do all of this without connecting a plotter.

![Luobi displaying a synthetic engine study with four plots linked to one table](workspace.png)

## Try it offline

Build with full [Xcode 26 or newer](https://developer.apple.com/support/xcode/) at `/Applications/Xcode.app`, including the macOS 26 SDK or later. Complete Xcode's first launch before building. The compiler needs the Foundation Models macros. The deployment target is macOS 14 on Apple silicon. System-model-assisted layout requires macOS 26 or later and an available model. Older runtime versions have not all been tested.

```bash
git clone https://github.com/richardsh3n/luobi.git
cd luobi
bash build.sh
open ./build/落笔.app
```

The default project opens on page 3. Its readings are synthetic. Press **Shift–Command–B** to hide the form and inspect just the strokes. **Command–B** restores the overlay. **Command–E** exports an ink-only PDF. **Shift–Command–E** exports the current page as SVG.

In **零点与书写**, choose **模拟器** and then **进入模拟**. Select **重选 A 点** to place a paper reference and **完成点选** to finish. Drag the A badge or crosshair to refine its position. Each page has its own reference. Moving the marker on screen does not move the pen.

## Limits and privacy

The hardware workflow was developed around a specific BtWriter setup. GRBL firmware alone does not establish compatibility. Matching devices can become ready automatically. Use the simulator first. Never rely on the app as a physical emergency stop. This public build was checked offline.

Core editing and export run locally. Codex integration is optional. Online editing sends the selected content and request to the configured service. Projects may contain original scans and identifiable handwriting. Use synthetic examples for public issues.

Original code is licensed under [GPL-3.0-only](../LICENSE). Font data and optional upstream research code have [separate licenses](../THIRD_PARTY.md).
