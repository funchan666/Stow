# Stow · 雾蓝

[App 图标原稿](../../AppIcon/Sky/Stow-Fox.png) · [iOS 图标](../../../ios/Runner/Assets.xcassets/AppIcon.appiconset/Stow.png) · [Flutter 颜色](../../../lib/ui/style.dart) · [应用插画](../../../assets/prints)

睡狐、纸飞机和松林沿用 Stow 的原创造型。页面用近白的雾蓝，按钮和中间加号用实蓝，浅蓝留给筛选、选中和次要操作。松林与月亮同时区分云盘和本机目录。视频、PDF 与压缩包使用原有的橙、红、金三色，便于从列表中快速辨认。文件缩略图、用户内容与 Apple、Google 登录控件使用原色。

| 用途 | 底色 | 前景 |
| --- | --- | --- |
| 启动、页面和原生预览 | `#F4F9FF` | 正文 `#192F49`，辅助文字 `#506780` |
| 文件列表 | `#FFFFFF` | 链接和图标 `#145DA6` |
| 主按钮和加号 | `#216ABC` | `#FFFFFF` |
| 当前筛选 | `#BEDFFF` | `#103F70` |
| 次要操作 | `#E0EFFF` | `#145DA6` |
| 传输和容量进度 | `#EAF2FA` | `#397BC1` |

## 资源

[登录横幅](../../../assets/prints/MoonFox.png) 为 1808 × 870。[Plus 横幅](../../../assets/prints/PlusSky.png) 为 1944 × 809，左侧留给可缩放的原生文字。启动页和 Flutter 首屏都使用 534 × 362 的 FoxRest，按 156 × 106 点等比显示。App 图标以 1024 × 1024 不透明 RGB 格式交给 iOS。

图集均保留透明通道。导出区域为像素宽高及左上角偏移，缩放时保持比例。

| 图集 | 应用资源 | 导出区域 | 尺寸限制 |
| --- | --- | --- | --- |
| [Marks](Marks.png) | [PineFolder](../../../assets/prints/PineFolder.png) | `576x432+63+65` | 原尺寸 |
| [Marks](Marks.png) | [MoonFolder](../../../assets/prints/MoonFolder.png) | `576x432+725+65` | 原尺寸 |
| [Marks](Marks.png) | [FoxRest](../../../assets/prints/FoxRest.png) | `534x362+73+702` | 原尺寸 |
| [Marks](Marks.png) | [DreamPost](../../../assets/prints/DreamPost.png) | `589x408+704+641` | 原尺寸 |
| [Empty](Empty.png) | [EmptyRecent](../../../assets/prints/EmptyRecent.png) | `478x380+47+114` | 原尺寸 |
| [Empty](Empty.png) | [EmptyStar](../../../assets/prints/EmptyStar.png) | `371x457+587+50` | 原尺寸 |
| [Empty](Empty.png) | [EmptyFlight](../../../assets/prints/EmptyFlight.png) | `424x326+1046+132` | 原尺寸 |
| [Empty](Empty.png) | [EmptyDirectory](../../../assets/prints/EmptyDirectory.png) | `408x295+54+644` | 原尺寸 |
| [Empty](Empty.png) | [EmptyFind](../../../assets/prints/EmptyFind.png) | `354x361+574+591` | 原尺寸 |
| [Empty](Empty.png) | [EmptyNotes](../../../assets/prints/EmptyNotes.png) | `382x378+1064+567` | 原尺寸 |
| [Plus](Plus.png) | [PlusCloud](../../../assets/prints/PlusCloud.png) | `1182x599+36+79` | 宽 896 |
| [Plus](Plus.png) | [PlusTransfer](../../../assets/prints/PlusTransfer.png) | `359x238+42+835` | 长边 192 |
| [Plus](Plus.png) | [PlusQuiet](../../../assets/prints/PlusQuiet.png) | `315x339+468+786` | 长边 192 |
| [Plus](Plus.png) | [PlusPhotos](../../../assets/prints/PlusPhotos.png) | `366x319+845+799` | 长边 192 |
| [Types](Types.png) | [PaperPhoto](../../../assets/prints/PaperPhoto.png) | `306x376+91+68` | 宽 156 |
| [Types](Types.png) | [PaperGrid](../../../assets/prints/PaperGrid.png) | `306x376+487+68` | 宽 156 |
| [Types](Types.png) | [PaperType](../../../assets/prints/PaperType.png) | `306x376+883+68` | 宽 156 |
| [Types](Types.png) | [PaperPlain](../../../assets/prints/PaperPlain.png) | `306x376+1277+68` | 宽 156 |
| [Types](Types.png) | [PaperMovie](../../../assets/prints/PaperMovie.png) | `306x376+91+496` | 宽 156 |
| [Types](Types.png) | [PaperSound](../../../assets/prints/PaperSound.png) | `306x376+487+496` | 宽 156 |
| [Types](Types.png) | [PaperPDF](../../../assets/prints/PaperPDF.png) | `306x376+883+496` | 宽 156 |
| [Types](Types.png) | [PaperArchive](../../../assets/prints/PaperArchive.png) | `306x376+1277+496` | 宽 156 |

## 生成记录

本组图由 Garden Image 2 的 Host-Native 工作流和内置 ImageGen 基于 Stow 原稿改色。App 图标以原紫色版为输入。两个横幅与各图集以对应的原版插画为输入，末图为新的蓝色图标色彩参考。以下保留实际提示词。

### App Icon

```text
Use case: precise-object-edit.
One final production-ready iOS app icon, truly square 1024 × 1024 pixels, full-bleed opaque RGB artwork. The supplied image is the edit target, Stow's original logo. Strict recolor only. Retain its exact silhouette, geometry, flat finish, clean edges, all existing proportions, sky around the artwork and the same size. This is a surgical change of color on the existing design.
Keep the tangerine orange sleeping fox, warm ivory fur, back curl, closed eyes, flowing long ivory S-shaped tail ending in the tiny paper airplane, the thin ivory sliver of paper peeking out and the tilted wave of the folder rim exactly as drawn. Recolor the whole front panel from lilac to a fresh medium-light cornflower SKY BLUE #619FE1. Change the light purple back tab to light cloud blue #AED7F8. Change the small violet crease of the airplane to pale sky blue. Change only the tiny dark purple eyes, ear tips and nose to navy ink #1C395F. Replace the nearly white lilac background with a very pale porcelain ice-blue #F2F8FE all the way to the edges and all four square corners. The overall feel is light, calm and fresh. The new blue is unmistakable, no violet or lavender, no teal. Keep the rich warm orange and creamy ivory unchanged.
Only the icon artwork. No text, mockup, margins added, system corner rounding, outlines, border, 3D, heavy shadows, gloss, gradients or texture.
```

### MoonFox

```text
Use case: precise-object-edit. Production art for Stow’s mobile app. Image 1 is the edit target. Wide full-bleed opaque 2.08:1 welcome panorama for mobile. Keep the sleeping orange fox floating in the center on a little cream cloud with the tiny folded paper airplane at its right, the crescent, sparkles and low pine hills exactly the same as image 1. Change all the air to pale mist-blue #D9ECFF, the far hills to soft powder #B7D9FA and foreground hills to #94C3EB with dusty azure pines in both corners. Keep the 4-point stars and crescent warm ivory. Sky must reach all edges, no margin or rounded corners. Keep the entire image soft, luminous and light.
Recolor only. Target the original flat graphic style, restrained and airy with elegant precise curves. Tint all lavender, lilac or purple to calm sky blue, soft azure and powder blue with navy ink for the darkest details. Keep all the ivory paper, tangerine fur and warm golden details exactly as they are. No violet, purple, cyan or teal. No new elements, letters, text, outlines, UI, signatures, cast shadows, glow, 3D or cinematic lighting. Preserve exact geometry, placement, relative scale, proportions and silhouettes. The final image reference is our approved blue app icon for PALETTE and fox identity only. Do not add its folder or background.
```

### PlusSky

```text
Use case: precise-object-edit. Production art for Stow’s mobile app. Image 1 is the edit target, 2.4:1 ultra-wide full-bleed opaque horizontal Stow Plus subscription banner. Match image 1 exactly, with the fox on the right sleeping on the great ivory origami plane. The entire left 54% must stay COMPLETELY EMPTY for the app to add live text later. Preserve the clear negative space. Sky pale airy #D9ECFF with the distant hills in #B7D9FA and foreground hills #94C3EB. Small pines, moon and stars on the right as in the reference. Edge to edge design, no white margin. No text.
Recolor only. Target the original flat graphic style, restrained and airy with elegant precise curves. Tint all lavender, lilac or purple to calm sky blue, soft azure and powder blue with navy ink for the darkest details. Keep all the ivory paper, tangerine fur and warm golden details exactly as they are. No violet, purple, cyan or teal. No new elements, letters, text, outlines, UI, signatures, cast shadows, glow, 3D or cinematic lighting. Preserve exact geometry, placement, relative scale, proportions and silhouettes. The final image reference is our approved blue app icon for PALETTE and fox identity only. Do not add its folder or background.
```

### Marks

```text
Use case: precise-object-edit. Production art for Stow’s mobile app. Image 1 is the edit target. Reproduce precisely this 6:5 landscape TRANSPARENT 2x2 asset sheet for a mobile app. Exactly FOUR isolated illustrations with wide fully transparent gutters and margins: top left the mountain file folder in lake blue, dark blue pines and ivory snowcap, top right a much paler baby blue file folder with little cream moon and clouds, bottom left the orange sleeping fox alone exactly as in image 1, bottom right the sleeping fox with a light azure envelope and tiny paper plane flying off. The two top folder shapes must match each other in size. No backdrop or tinted halo behind individual assets. Flat color, clean lines and entirely transparent surrounding space. These are four independent illustrations, maintain the existing 2x2 configuration of image 1 exactly.
Recolor only. Target the original flat graphic style, restrained and airy with elegant precise curves. Tint all lavender, lilac or purple to calm sky blue, soft azure and powder blue with navy ink for the darkest details. Keep all the ivory paper, tangerine fur and warm golden details exactly as they are. No violet, purple, cyan or teal. No new elements, letters, text, outlines, UI, signatures, cast shadows, glow, 3D or cinematic lighting. Preserve exact geometry, placement, relative scale, proportions and silhouettes. The final image reference is our approved blue app icon for PALETTE and fox identity only. Do not add its folder or background.
```

### Empty

```text
Use case: precise-object-edit. Production art for Stow’s mobile app. Image 1 is the edit target. A production sprite atlas of SIX separate illustrations for Stow’s empty screens, transparent alpha channel png 1536x1024 in a 3-column x 2-row grid, same layout, positions, poses, sizes and generous transparent gutters around every item as in the first reference. Top left orange fox napping over an azure folder, top middle sitting fox touching a soft azure five-point star with its nose, top right origami paper plane with a visible dotted blue flight path. Bottom left open blue folder with cream page moon and two sparkles, bottom middle blue magnifier with pale blue glass and ivory glint, bottom right ivory blank notepad with a blue pencil. Replace the lavender areas with clear medium sky blue and darker blue accents. Keep a generous clear gap between all six. No background behind any object. Clean edges, no halos. The atmosphere should be soft and playful. No glows, shadows or vignettes.
Recolor only. Target the original flat graphic style, restrained and airy with elegant precise curves. Tint all lavender, lilac or purple to calm sky blue, soft azure and powder blue with navy ink for the darkest details. Keep all the ivory paper, tangerine fur and warm golden details exactly as they are. No violet, purple, cyan or teal. No new elements, letters, text, outlines, UI, signatures, cast shadows, glow, 3D or cinematic lighting. Preserve exact geometry, placement, relative scale, proportions and silhouettes. The final image reference is our approved blue app icon for PALETTE and fox identity only. Do not add its folder or background.
```

### Plus

```text
Use case: precise-object-edit. Production art for Stow’s mobile app. Images 1 to 4 are the edit targets. Assemble them into a SINGLE TRANSPARENT SPRITE SHEET on a square canvas. Two distinct rows with generous fully transparent space between all four objects. Do not connect any objects. Top row: Image 1, a wide illustration of the sleeping orange fox in a folder on a cloud, with a tiny paper plane and golden star. Restore the full outline of the cloud and the orbit, preserve the original 2:1 proportions, width approximately 88 percent canvas centered in the upper half, y=5 to 48 percent. Folder in medium sky blue #619FE1, cloud in very pale blue and ivory. Bottom row y=62% to 89%: THREE separate smaller icons of equal visual weight from images 2 through 4, in order evenly spaced: left the paper plane with two motion streaks, centered at x=17%; middle the azure shield with ivory checkmark and orange glint, centered at x=50%; right the stack of two photographs with the orange sun, centered at x=83%. Maximum width of each small symbol 25 percent of sheet. Lots of transparent gutters. All objects fully isolated against complete transparency. No glow and no shadow.
Recolor only. Target the original flat graphic style, restrained and airy with elegant precise curves. Tint all lavender, lilac or purple to calm sky blue, soft azure and powder blue with navy ink for the darkest details. Keep all the ivory paper, tangerine fur and warm golden details exactly as they are. No violet, purple, cyan or teal. No new elements, letters, text, outlines, UI, signatures, cast shadows, glow, 3D or cinematic lighting. Preserve exact geometry, placement, relative scale, proportions and silhouettes. The final image reference is our approved blue app icon for PALETTE and fox identity only. Do not add its folder or background.
```

### Types

```text
Use case: precise-object-edit. Production art for Stow’s mobile app. Image 1 is the edit target. Precise product asset palette edit. Identical 16:9 sprite sheet, four columns and two rows, 8 equally sized file icons on real transparency. Same positions and exact folded paper silhouettes as Image 1. In the top row change photo to baby blue with blue mountains and the existing orange sun, spreadsheet to deeper azure on lighter azure, document with three horizontal strokes to navy on soft sky blue, generic blank file to very light blue-gray. Bottom row keep the warm orange video, change the pink and purple music item to a dark marine note on mist blue paper, preserve original coral PDF and golden zipper. Retain the existing red PDF mark unchanged. No other text. No borders or shadows, entirely transparent outside all 8 independent assets.
Recolor only. Target the original flat graphic style, restrained and airy with elegant precise curves. Tint all lavender, lilac or purple to calm sky blue, soft azure and powder blue with navy ink for the darkest details. Keep all the ivory paper, tangerine fur and warm golden details exactly as they are. No violet, purple, cyan or teal. No new elements, letters, text, outlines, UI, signatures, cast shadows, glow, 3D or cinematic lighting. Preserve exact geometry, placement, relative scale, proportions and silhouettes. The final image reference is our approved blue app icon for PALETTE and fox identity only. Do not add its folder or background.
```
