# 两遍响度归一化

独立单节点包org.ffmpegpp.examples.loudness-normalize，Version=1.0.0、IsPreview=true，音频一入一出、output_policy=required。要求应用>=6.0.0-beta3 <7.0.0、media_analysis.v1与本次可信输入绑定，并检查最终ffmpeg.execute及所需选项/滤镜；files.read/write=false，network=[]。ABI v1两导入四入口保持。此包为真实完整宿主请求声明WASM fuel=8000000（SDK上限10000000）：涵盖完整媒体能力/locale/settings/file_context及分析续调响应，在原首轮与实测续调上至少留有3M燃料余量；不改变宿主默认值或上限。

## 从SDK构建

从解压后的SDK根目录运行：

~~~sh
python3 tools/build_plugin.py --example examples/loudness-normalize --output dist/loudness-normalize.fppplugin --emit-wasm dist/loudness-normalize.wasm --self-test --fixtures dist/loudness-normalize-selftest.json
~~~

依赖Python3.9+、clang+wasm-ld和Node.js。入口为[plugin.c](plugin.c)，清单见[manifest.json](manifest.json)。共享实现位于[adaptive_media.h](../common/adaptive_media.h)，复制开发时保留相对目录。构建失败时不要安装旧产物；不需要build.json，builder默认使用plugin.c。

## 参数、测量与最终计划

target_i=-16（-70..-5 LUFS）、target_tp=-1.5（-9..0 dBTP）、target_lra=7（1..50 LU）、dual_mono=false（bool）。宿主补经过验证的默认值，guest再次检查严格类型/范围。

完整处理首音轨到EOF取得五个测量，把本轮input_i、input_tp、input_lra、input_thresh、target_offset分别写入第二遍measured_I、measured_TP、measured_LRA、measured_thresh、offset。目标参数与dual_mono使用首轮快照；映射0:a:0、输出48000Hz。linear=true是可行时请求，FFmpeg仍可能按LRA/峰值限制采用动态模式。

全静音常出现非有限测量，以no_result/non_finite_measurement表示；有限但超安全范围为measurement_out_of_range。两者均返回guest error，不填零、不clamp、不回退单遍，也不宣称all_silent。缺流/分析失败同样错误。

首轮只输出media.analyze及固定stage；续调使用同轮原请求和host_response进入全新Wasm，校验stage、ID、analyzer、stream、状态、有限数值后构造计划。没有固定业务测量或跨输入缓存；错误续调不会重新发首轮。helper与预算见[SDK说明](../../README.md)、[头文件](../../include/ffmpegpp_media_analysis.h)及[Schema](../../schema/media-analysis.schema.json)。

## 导入与运行

在应用启用插件系统，导入dist/loudness-normalize.fppplugin，核对来源和preview提示后启用；缺能力会被拒绝。将“音频开始 → Loudness Normalize → 输出”连接，设置参数、选择新的输出名，经普通任务队列运行。分析不产生媒体文件，最终产物只有宿主成功执行计划并发布后才存在；取消/失效不应替换公开目标。

用8秒单声道48kHz PCM，前后各4秒1kHz tone实际样本峰值分别0.03/0.10；独立loudnorm JSON与五测量差应<=0.05，最终输出-16LUFS偏差<=0.5LU、true peak<=-1.3dBTP。Node合成测量不能证明这些结果。

## 自测与验证边界

[selftest.json](selftest.json)包含87个确定性用例，测量明确标为synthetic。两组不同测量应产生不同第二遍计划；每一步显式给出完整原请求+continuation+host_response，并创建全新Wasm。覆盖缺能力/analyzer、错ID/stage、普通失败、缺/错测量、参数边界、缓冲溢出与宿主限制，以及本节点的正常无结果策略。

Node只执行guest与两个ABI替身，不执行真实FFmpeg或media.analyze。--fixtures保留的是本次合成请求/预期响应，不是第一遍实测证据。目标宿主还须独立验证真实媒体、FFI、输入绑定、暂停/取消、代次失效和原子发布；未跑平台不能标为通过。单次分析<=120000ms、累计<=240000ms、同轮<=3次并共享16个请求ID，后端可更小，暂停仍计时。
