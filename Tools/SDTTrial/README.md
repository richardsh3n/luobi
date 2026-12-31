# SDT 单线笔迹对照试验

这个工具独立于落笔应用。它在本机生成候选笔画，不发送指令，不直接修改手稿。日常选字无需安装模型。落笔 0.9.2 的个人档案可以存放逐字审核后的两种备选路径。只有用户选择并应用后才用于排版。

## 来源与变动

- 原项目为 [Disentangling Writer and Character Styles for Handwriting Generation](https://github.com/dailenson/SDT/tree/ba1da572c5c9947a192672e7de639987b878603f)。对照[作者的个人笔迹教程](https://github.com/dailenson/SDT/issues/43)实现。模型结构的上游代码在 local/models 下，保留 [MIT 许可证](local/SDT-LICENSE)。权重和数据需按各自提供方的使用条件单独获得。
- 本地实现关闭了 ResNet 自动取权重，使用训练好的 SDT 状态字典。逐步解码缓存注意力的 K、V，按最大概率的混合分量及落笔状态输出。默认使用 CPU，--mps 可在 Apple 芯片 Mac 上试验。GPU 计算前显式展开批次共享的 K、V，避免广播带来的批次错位。--check 会在 CPU 上比对原版推理函数的前 16 步。忽略结束符之后的填充。
- 参考集按字抽取。使用笔记照片做测试前应核实每个样本，过滤批注、邻字和纸面格线。实测中，先提取参考笔迹的中心线再规范线宽，明显影响连笔和抬笔位置。模型可能把字写错，生成内容只作候选。

## 准备研究环境

已验证 Python 3.10、PyTorch 2.14.1、TorchVision 0.29.2、NumPy 2.2.6、SciPy 1.15.3 和 einops 0.8.2。可复用 HandFit 的虚拟环境，另行安装 torchvision、scipy、einops。从上游取得中文模型后，在执行命令的当前目录准备以下文件。

| 文件 | 格式 |
| --- | --- |
| weights/SDT.pth | 上游 Chinese SDT 的纯状态字典，使用 weights_only=True 加载 |
| weights/content.npz | 上游 Chinese_content 字模的 NumPy 存档，alphabet 为 Unicode 字符数组，images 为对应的 N × 64 × 64 灰度 uint8 数组，禁止对象反序列化 |

应从可信来源取得权重和内容模板。不要直接加载来历不明的 pickle。如使用本次核对过的上游 Chinese_content.pkl 版本，可执行下方工具生成 NPZ。工具只接受校验一致的内容文件，使用 NumPy 2。

~~~sh
python Tools/SDTTrial/pack_content.py weights/Chinese_content.pkl weights/content.npz
~~~

本源码包不附带第三方权重、原始训练集或个人笔迹。参考图像是 15 个 64 × 64 深色字白底的灰度数组，以 uint8 保存。

## 从已有个人档案准备候选

以下示例从工程根目录运行。在 reference.txt 写 15 个本人已收录的不同汉字。target.txt 中写想补的字。先剔除本人已有原字，并确认目标字都能在内容字模中找到。若要作对照测试，参考字和测试字不能重合。

~~~sh
source ../hand-env/bin/activate
python -m pip install torchvision scipy einops
python Tools/SDTTrial/references.py mine.luobipen reference.txt thin.npy --magnify 1.08 --width 0.88
python Tools/SDTTrial/references.py mine.luobipen reference.txt regular.npy --magnify 1.12 --width 1.35
python Tools/SDTTrial/infer.py thin.npy target.txt thin.json --check
python Tools/SDTTrial/infer.py regular.npy target.txt regular.json
~~~

坐标范围为 0 到 1，笔画间不连线。先对照原始汉字审核两种结果，去掉漏笔、过度连笔、相同或误写的字。把确认可供选择的字记入 reviewed.json，值为两个从零开始的输出文件序号。以下仅示意格式。

~~~json
{"速":[0,1],"测":[0,1]}
~~~

~~~sh
python Tools/SDTTrial/attach.py mine.luobipen reviewed.json candidates.luobipen thin.json regular.json
~~~

工具拒绝覆盖原字和已有候选，写到独立文件。每个档案最多存放 512 对。新加入的写法默认都未选用。进入「个人笔迹与补字建议 → 挑选 AI 补字」，单独选字，放回上下文复核。新笔迹优先采用本人原字。若需要恢复，先在挑字窗口选「全部恢复」，返回预览并应用到整本。
