# Placard Depth

面向 iOS 27 分层锁屏壁纸的本机配置修复工具。基于 LinkPass888 维护的 Placard 2.1.0（f755338），保留社区浏览和动画预览，使用独立的应用标识。最低支持 iOS 18。

## 使用

打开「修复」选择一份 `.tendies` 文件，或从「壁纸库」选择作品并点击「下载并修复」。也可以在系统「文件」中将壁纸交给 Placard Depth 打开。处理结果会说明已修复、已就绪和已跳过的数量。点「保存到文件」或「分享壁纸包」即可导出副本。在「最近的副本」中左滑可单独移除副本。

本工具在应用沙盒内处理文件，不写入系统墙纸库。处理本地文件无需联网，在线浏览需要访问公开社区目录。原始文件不会被覆盖。结果不代表真机已经启用景深。

## 范围

构建 4 修复部分 CAPlayground 壁纸的放大和偏移。对于此前由构建 3 写入了错误倍率的双层画布，可直接重新导入之前的副本。修复只调整画布与容器，保留原作者的动作和人物位置。

- 检查分层 CollectionsPoster 壁纸的背景、浮动层和前景。迁移到 Clownfish 兼容布局，修复图层标识、动画引用、资源路径和两份景深配置。
- 保留独立素材和已有动画时间线。缺少第三层时补齐透明占位层，不会把单张图片分割成多个主体。外部脚本引用会被移除并提示，交互可能改变。
- 对已就绪的兼容包保留原文件数据。跳过不匹配的版本，避免破坏空间照片、网格效果和无法识别的图层绑定。实际遮挡取决于原作者制作的画面和系统版本。
- 限制输入为 300 MB、展开后 512 MB 和 6000 个条目。按独立临时文件处理，校验路径与 CRC，保留隐藏的渲染配置。

## 构建

使用 Xcode 26.5 或兼容版本打开 `placard.xcodeproj`。运行 `swift test` 可验证转换逻辑。GitHub Actions 的 Placard Depth 工作流在测试与设备构建成功后上传未签名 IPA，安装需要自行签名。

## 致谢与许可

基于 [Placard](https://github.com/LinkPass888/placard) 和 [原项目](https://github.com/frs0n/placard)。文件格式参考 [TendiesPy](https://github.com/AYIn99011/TendiesPy) 和 GoldenNugget 的 Clownfish 配置。压缩处理使用 [ZIPFoundation](https://github.com/weichsel/ZIPFoundation)。社区目录来自 SerStars/Nugget-Wallpapers 和 CAPlayground/wallpapers，作品归各自作者所有。修改后的应用源码遵循仓库中的 GPL-3.0 许可。
