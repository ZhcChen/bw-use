# brand

bw-use 的品牌素材，各客户端共用。这里只放与平台无关的源文件和导出脚本，导出的图标写进各客户端目录，随客户端一起提交。

## 标志

两个交叠的圆：实心圆是你本人，空心圆是浏览器分身，重叠部分表示两者共用同一个身份、又彼此隔离。

| 文件 | 用途 |
| --- | --- |
| `logo/app-icon.svg` | 应用图标源文件：蓝色渐变底板 + 白色图形，按 macOS 图标网格绘制（1024 画布、824 底板） |
| `logo/mark.svg` | 图形标志（无底板，蓝色），用于浅色背景上的文档、网页等 |

| 颜色 | 值 |
| --- | --- |
| 底板渐变（上 → 下） | `#3D8BFF` → `#0047D6` |
| 图形（底板上） | `#FFFFFF` |
| 重叠区 | `#9CC3FF` |
| 图形（无底板） | `#0A6CFF` |

## 导出

在仓库根目录执行：

```sh
make brand.export.macos   # 重新生成 desktop-macos/App/Assets.xcassets/AppIcon.appiconset
```

脚本 `scripts/export.swift` 只依赖 macOS 自带的 AppKit，不需要安装任何工具。Windows 图标（`.ico`）在 Windows 客户端开工时再加。
