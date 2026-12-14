# 仅裁首尾静音

独立单节点包org.ffmpegpp.examples.silence-trim，Version=1.0.0、IsPreview=true，音频一入一出、output_policy=required。要求应用>=6.0.0-beta3 <7.0.0、media_analysis.v1与本次可信输入绑定，并检查最终ffmpeg.execute及所需选项/滤镜；files.read/write=false，network=[]。ABI v1两导入四入口保持。此包为真实完整宿主请求声明WASM fuel=8000000（SDK上限10000000）：涵盖完整媒体能力/locale/settings/file_context及分析续调响应，在原首轮与实测续调上至少留有3M燃料余量；不改变宿主默认值或上限。

## 从SDK构建

从解压后的SDK根目录运行：

~~~sh
python3 tools/build_plugin.py --example examples/silence-trim --output dist/silence-trim.fppplugin --emit-wasm dist/silence-trim.wasm --self-test --fixtures dist/silence-trim-selftest.json
~~~

依赖Python3.9+、clang+wasm-ld和Node.js。入口为[plugin.c](plugin.c)，清单见[manifest.json](manifest.json)。共享实现位于[adaptive_media.h](../common/adaptive_media.h)，复制开发时保留相对目录。构建失败时不要安装旧产物；不需要build.json，builder默认使用plugin.c。

## 参数、测量与最终计划

threshold_db=-45（-80..-20 dBFS）、min_silence_seconds=0.25（0.05..2秒）。宿主补经过验证的默认值，guest再次检查严格类型/范围。

整轨所有声道联合静音分析取得L/R，返回atrim=start=L:end=R,asetpts=PTS-STARTPTS，只移除起点与终点合格静音。内部停顿保留，不使用silenceremove。

L=0且R=D时media.copy生成真实副本；all_silent（两个trim_*为null）返回guest error，不生成零时长媒体，不使用output.none。测量缺失/错误、缺流与普通失败均错误。

首轮只输出media.analyze及固定stage；续调使用同轮原请求和host_response进入全新Wasm，校验stage、ID、analyzer、stream、状态、有限数值后构造计划。没有固定业务测量或跨输入缓存；错误续调不会重新发首轮。helper与预算见[SDK说明](../../README.md)、[头文件](../../include/ffmpegpp_media_analysis.h)及[Schema](../../schema/media-analysis.schema.json)。

## 导入与运行

在应用启用插件系统，导入dist/silence-trim.fppplugin，核对来源和preview提示后启用；缺能力会被拒绝。将“音频开始 → Silence Trim → 输出”连接，设置参数、选择新的输出名，经普通任务队列运行。分析不产生媒体文件，最终产物只有宿主成功执行计划并发布后才存在；取消/失效不应替换公开目标。

用1秒零+2秒tone+1秒零+2秒tone+1秒零的7秒PCM，结果L≈1/R≈6，输出5秒误差<=0.02秒，输出2..3秒的内部停顿仍在。只有内部停顿的输入应真实复制，全静音应错误且无本轮公开产物。

## 自测与验证边界

[selftest.json](selftest.json)包含73个确定性用例，测量明确标为synthetic。两组不同测量应产生不同第二遍计划；每一步显式给出完整原请求+continuation+host_response，并创建全新Wasm。覆盖缺能力/analyzer、错ID/stage、普通失败、缺/错测量、参数边界、缓冲溢出与宿主限制，以及本节点的正常无结果策略。

Node只执行guest与两个ABI替身，不执行真实FFmpeg或media.analyze。--fixtures保留的是本次合成请求/预期响应，不是第一遍实测证据。目标宿主还须独立验证真实媒体、FFI、输入绑定、暂停/取消、代次失效和原子发布；未跑平台不能标为通过。单次分析<=120000ms、累计<=240000ms、同轮<=3次并共享16个请求ID，后端可更小，暂停仍计时。
