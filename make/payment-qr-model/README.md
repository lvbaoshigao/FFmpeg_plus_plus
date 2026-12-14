# FFmpeg++ 双面收款牌

薄款圆角矩形，银色金属边框，白色哑光面板。正面为微信收款码，背面为支付宝收款码。

[完整模型](payment-qr.glb)内嵌两张 PNG 贴图，可导入支持 glTF 2.0 的软件。模型自身不含地面、灯光和相机。应用中的原生查看器位于“设置 → 关于 → 查看收款码”，详见[Android 查看器](../../android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/logs/PaymentPlaque.kt)。

| 项目 | 规格 |
| --- | --- |
| 外形尺寸 | 94 × 139 × 4 mm |
| 外圆角 / 边框宽度 | 9 mm / 2 mm |
| 坐标 | +Y 向上；+Z 微信正面；-Z 支付宝背面 |
| 单位 | 米（宽度 0.094 m） |
| 几何 | 2,040 个三角面，1,228 个顶点，3 个网格 / 材质 |
| 模型大小 | 284,672 bytes，约 278 KiB |
| 贴图 | 两张 1024 × 1536 PNG，内嵌 GLB |
| 材质 | 银色边框使用 PBR；二维码面使用 KHR_materials_unlit 保持印刷颜色与对比度 |

背面使用独立的朝外网格与 180° 旋转，翻转后文字和二维码方向正常。二维码直接裁自项目原始图片，保留中心图案和白色静区，未重新编码收款信息。原图路径与 SHA-256 记录在 GLB 元数据中。

## 调整与重新生成

[模型生成脚本](generate_model.py)需要 Python 3、Pillow，以及 Noto Sans CJK / DejaVu Sans 字体。字体路径在脚本顶部，可按系统调整。原图为[微信收款码](../../android/app/src/main/assets/about/wechat-pay.png)和[支付宝收款码](../../android/app/src/main/assets/about/alipay.jpg)。

在仓库根目录执行：

```sh
python3 make/payment-qr-model/generate_model.py
cp make/payment-qr-model/payment-qr.glb android/app/src/main/assets/about/payment-qr.glb
sha256sum make/payment-qr-model/payment-qr.glb android/app/src/main/assets/about/payment-qr.glb
```

生成时输出的独立纹理和模型统计属于本地产物，由仓库忽略规则排除。将 GLB 同步到应用资源后，检查两份文件的 SHA-256 一致。
