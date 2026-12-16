# Stow · 浅丁香紫历史方案

本文记录原版静态稿和导出尺寸。工程内同名素材已更新，当前配色、图集和文件尺寸见[雾蓝方案](../Sky/Art.md)。

[24 屏产品说明图](../../Overview/Product/Stow-Product-HD.png) · [手机预览](../../Overview/Product/Stow-Product-Mobile.jpg) · [睡狐图标](../../AppIcon/Lilac/Stow-Fox.png) · [Flutter 样式](../../../lib/ui/style.dart) · [生成提示词](Light/Prompts.md)

[账户与订阅静态稿](../../Overview/Stow-Plus.png) · [手机预览](../../Overview/Stow-Plus-Mobile.png) · [订阅界面](../../../lib/ui/plus.dart) · [Plus 插画提示词](Light/PlusPrompts.md)

账户页横幅整块可点，未订阅时显示 View plans，已有权益时显示 Manage plan。窄屏或大字号时，文字和插画上下排列。订阅页使用另一张透明睡狐插画，三个图标分别对应传输、免广告和保存到照片。预览仅展示查价中的布局，实际扣费金额与周期由 StoreKit 提供。

[主页面](../../Overview/Product/02-Tabs.png)展示空账户。[上传](../../Overview/Product/03-Upload.png)、[分享](../../Overview/Product/04-Share.png)与[审阅](../../Overview/Product/05-Review.png)的操作示例使用 Stow 自有插画。应用运行时从当前账户读取数据，只有收到真实分享链接才展示成功插画。

[登录页](../../Overview/Product/01-Start.png)使用 [Apple 和 Google 官方控件](../../../ios/Runner/SignInButtons.swift)。两个控件上下排列，各高 48 点，间隔 12 点。Apple 白底描边，Google 浅色。两侧按 GoogleSignIn 9.2.0 的 4 点内边距对齐，按钮图标、标题和按压反馈由各自 SDK 提供。

## 色彩与排版

| 用途 | 底色 | 文字或图形 |
| --- | --- | --- |
| 页面、启动页和原生媒体底色 | `#F7F6FE` | 正文 `#322946`，辅助文字 `#6B637F` |
| 文件列表与操作区 | `#FFFFFF` | 链接和操作图标 `#654B9D` |
| 主按钮、添加入口和筛选选中项 | `#D4C5FB` | `#40296D` |
| 次要操作 | `#ECE6FF` | `#654B9D` |
| 传输与容量进度 | `#EFEDF9` | `#866DC2` |

正文使用 SF Pro Rounded，回退到 Avenir Next 和系统正文。默认字号为正文 16、辅助文字 13、分区标题 20、页面标题 22。列表组使用白色底、24 点圆角和浅色分隔线。底栏保留四个入口和独立的添加操作。窄屏和大字号下沿用自适应布局及安全区避让。

## 原图与应用资源

图集用 Garden GPT Image 2 宿主工作流和内置 ImageGen 制作。区域采用 ImageMagick 的宽×高、横向偏移和纵向偏移格式。文件类型图标等比缩至 156 像素宽，其余素材按原尺寸导出。Flutter 和 [iOS 启动页](../../../ios/Runner/Assets.xcassets/FoxRest.imageset/FoxRest.png) 复用同一张 522 × 354 的睡狐。

| 图集 | 应用资源 | 用途 | 区域 |
| --- | --- | --- | --- |
| 独立横幅 | [MoonFox](../../../assets/prints/MoonFox.png) | 登录、最近文件、传输 | 全图 1808 × 870 |
| 独立横幅 | [PlusSky](../../../assets/prints/PlusSky.png) | 账户订阅入口 | 全图 1942 × 809 |
| [PlusCloud](Light/PlusCloud.png) | [PlusCloud](../../../assets/prints/PlusCloud.png) | 订阅页和引导 | `1582x774+138+59`，缩至宽 896 |
| [PlusBenefits](Light/PlusBenefits.png) | [PlusTransfer](../../../assets/prints/PlusTransfer.png) | 更快传输 | `562x366+99+206`，长边 192 |
| [PlusBenefits](Light/PlusBenefits.png) | [PlusQuiet](../../../assets/prints/PlusQuiet.png) | 免广告 | `432x455+877+135`，长边 192 |
| [PlusBenefits](Light/PlusBenefits.png) | [PlusPhotos](../../../assets/prints/PlusPhotos.png) | 保存到照片 | `484x421+1570+160`，长边 192 |
| [Marks](Light/Marks.png) | [PineFolder](../../../assets/prints/PineFolder.png) | 云盘、容量、分享管理 | `557x424+73+68` |
| [Marks](Light/Marks.png) | [MoonFolder](../../../assets/prints/MoonFolder.png) | 本机文件、预览手势引导 | `557x424+744+68` |
| [Marks](Light/Marks.png) | [FoxRest](../../../assets/prints/FoxRest.png) | 启动、账户、下拉刷新 | `522x354+81+706` |
| [Marks](Light/Marks.png) | [DreamPost](../../../assets/prints/DreamPost.png) | 分享成功 | `574x402+719+641` |
| [Empty](Light/Empty.png) | [EmptyRecent](../../../assets/prints/EmptyRecent.png) | 最近文件 | `473x378+51+115` |
| [Empty](Light/Empty.png) | [EmptyStar](../../../assets/prints/EmptyStar.png) | 收藏 | `365x451+592+53` |
| [Empty](Light/Empty.png) | [EmptyFlight](../../../assets/prints/EmptyFlight.png) | 传输、分享 | `420x321+1046+136` |
| [Empty](Light/Empty.png) | [EmptyDirectory](../../../assets/prints/EmptyDirectory.png) | 文件夹、离线文件、转存 | `402x291+57+646` |
| [Empty](Light/Empty.png) | [EmptyFind](../../../assets/prints/EmptyFind.png) | 搜索、筛选 | `348x358+579+593` |
| [Empty](Light/Empty.png) | [EmptyNotes](../../../assets/prints/EmptyNotes.png) | 审阅、沙箱说明 | `380x373+1065+570` |
| [Types](Light/Types.png) | [PaperPhoto](../../../assets/prints/PaperPhoto.png) | 照片 | `296x367+98+72` |
| [Types](Light/Types.png) | [PaperGrid](../../../assets/prints/PaperGrid.png) | 表格 | `296x367+493+72` |
| [Types](Light/Types.png) | [PaperType](../../../assets/prints/PaperType.png) | 文本 | `296x367+888+72` |
| [Types](Light/Types.png) | [PaperPlain](../../../assets/prints/PaperPlain.png) | 通用 | `296x367+1283+72` |
| [Types](Light/Types.png) | [PaperMovie](../../../assets/prints/PaperMovie.png) | 视频 | `296x367+98+501` |
| [Types](Light/Types.png) | [PaperSound](../../../assets/prints/PaperSound.png) | 音频 | `296x367+493+501` |
| [Types](Light/Types.png) | [PaperPDF](../../../assets/prints/PaperPDF.png) | PDF | `296x367+888+501` |
| [Types](Light/Types.png) | [PaperArchive](../../../assets/prints/PaperArchive.png) | 压缩包 | `296x367+1283+501` |
