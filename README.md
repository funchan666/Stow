# Stow · 沙盒交接

[打开 Stow.xcodeproj](Stow.xcodeproj) · [工程定义](project.yml) · [沙盒配置](Config/Sandbox.xcconfig) · [新版静态稿](Design/UI/Archive/Home-Links-Light.png) · [原创素材索引](Design/Runtime/Index.png)

这是面向文件交付与审阅的原生 SwiftUI 客户端。用户可以把照片、影片和文档组成一组，按顺序审阅，记录要保留、修改或搁置的文件，再导出审阅单。审阅决定、备注和进度保存在本机，分享云端文件不会带上这些记录。

## 核心操作

1. 无需登录的路径可以从 **Open local files → Files → On this device → Import to this device** 开始。选两份以上支持预览的文件，点 **Select**，勾选后点 **Review**。本机独立空间与各个登录账户分开保存。
2. 下滑打开下一份，上滑返回上一份。第一次有相邻文件可翻时，橙色文件袋会从对应边缘展开，露出相邻文件名和小图。可以直接接着拖动。越过切换距离时触发一次选择反馈，松手打开，退回阈值以内松手则取消。照片从本机按显示尺寸解码，云视频使用封面。引导不启动相邻文件的播放器或原件下载。
3. 图片和文档在预览就绪后提示，影音等实际播放后才提示。长文档从左右边缘滑动换文件，正文仍可滚动。视频下方留给进度条。开启减弱动态效果时提供静态指示，VoiceOver 可用 **Previous** 和 **Next**。单文件不展示教学。
4. 点铅笔选 **Keep / Revise / Hold**，填备注并保存。从 **Files → Review sheet** 过滤、回看，或 **Export all reviews as CSV** 导出全部决定。此路径用来说明交付物的用途，未在设备上执行。
5. 云端功能需要测试账户。**My drive → Upload files** 支持系统文件选择器多选。文件先复制到本机，整批校验单件大小、排队占用和剩余空间。可在 **Transfers** 查看进度、取消或重试。当前为前台串行队列，中断后保留任务，上传重试前应核对云端结果。
6. **Links** 对应 [LT 对接 UI 的分享画板](https://www.figma.com/design/LbCyJ0BI2CUGKzjw5fBTgD/LT-%E5%AF%B9%E6%8E%A5-UI?node-id=741-1295) 的四个状态。可查看历史、勾选并批量撤销、进入云端目录选文件或文件夹、创建后复制链接或调起系统分享。撤销链接保留原文件。创建前刷新有效链接和库存，含锁定子项的父目录也不能发出。
7. 收到他人文件的入口是首页 **Search / Paste** 或 `stow://open?link=<短码>`。每层目录默认全选，预检容量，匹配已有副本，分批转存。没保存的文件先提示保存，保存后再校验副本权限。没有配置 Universal Links。

## 工程和环境

| 项目 | 当前取值与边界 |
| --- | --- |
| 工程 | Scheme 为 `Stow`。iOS 17 起，原生 SwiftUI，iPhone 与 iPad，英文界面。目标版本 1.0.0 (1)，1.4.0 指此次纳入的网盘需求版本。 |
| 构建配置 | Debug 和 Release 均引用 `Config/Sandbox.xcconfig`。本地可用同目录下忽略提交的 `Sandbox.local.xcconfig` 覆盖。未配置签名团队。 |
| 服务 | 共用测试主机 `https://devapi.io-jp.com/app-api/ecloud`。发行配置参数 `name` 暂用 `Stow`，后台注册未确认。 |
| 包身份 | Bundle ID 与业务 packageName 均为 `im.seex.lobo`。同一设备若已有这个标识的其他测试 App，安装可能覆盖原包。不要分发此构建。 |
| 登录 | Apple 授权和续登、Google 测试客户端与回调见配置文件。账户、任务、Keychain 和文件目录按环境与用户隔离。未配置 Stow 独立的签名、OAuth 后台或域名关联。 |
| 商品 | 沿用测试标识 `coins_1.99` 和 `conis_4.99`，第二个沿用原拼写。测试订单 `usdPrice` 分别为 `999` 和 `9999`。展示价与周期从 StoreKit 自动续期商品读取，缺价时不允许支付。下单前要求沙盒环境。订单确认、恢复和服务端权益均未联调。 |
| 广告 | Google 测试 App ID 为 `ca-app-pub-3940256099942544~1458002511`。开屏、插页、激励还需要同意状态、账户权益和远端匹配的测试广告位。 |
| 政策 | `TERMS_URL`、`PRIVACY_URL`、`SITE_URL` 均为空。条款与隐私入口展示本地测试说明，官网入口隐藏。 |
| 工具链 | 按本机 iPhoneOS 27.2 SDK 源接口接入。用 `STOW_SDK_27_1` 和运行时版本检查区分容器边距、折叠分隔与遮挡区域。旧系统使用常规边距，浮层和底栏均为纯色。 |

## 接口依据与待联调项

本机 ecloud-api.md 和网盘包参考覆盖登录、用户与发行配置、搜索和外链详情、云端目录管理、预检与批量绑定。登录后单独读取 `user/get` 与 `release-package/getV2`。订单走 Flow 路径，Apple 刷新使用会员路径。请求不会携带旧的 `input` 字段。

**现有接口文档未包含 1.4 上传、发链接口或正式额度。** 下表是客户端为沙盒暂定的协议，集中在 [Publishing.swift](Stow/Drive/Publishing.swift) 和配置文件。不能据此认定测试服务器已部署。缺少合法响应时显示失败或待确认，不生成本地假链接。

| 操作 | 暂定相对路径 | 依赖的请求与返回 |
| --- | --- | --- |
| 上传 | `POST resource/upload` | multipart 提交 `parentId` 和 `file`，同一任务沿用 `Idempotency-Key`。确认 `id`、`parentId`、`fileSize` 后重读目录。 |
| 历史 | `GET resource/share/page` | 从 `pageNo=1`、`pageSize=100` 开始，返回 `list` 和 `total`。 |
| 创建 | `POST resource/share` | 提交 `resourceIds` 和 `requestId`。链接需含 `id` 和 HTTPS `shareUrl` 或 `url`，可带 `name`、`fileCount`、`createTime`、`expireTime`、`active`。 |
| 撤销 | `DELETE resource/share?id=…` | 按链接逐条撤销，失败时保留尚未确认的项目。 |

普通用户临时回退值为上传 **37,500 B/s**、单文件 **100,000,000 字节**、同时 **3 条有效链接**。优先使用发行配置 `quotaConfig` 下的 `uploadBytesPerSecond`、`uploadMaxBytes`、`activeLinkLimit`。字段名和数值待后端确认。既有普通下载预算独立为 300 kb/s。服务端还需校验文件归属、锁定、上传大小、速率、重复请求与多设备同时创建链接的配额。

## 设计、实现和核对范围

- 保留 [16B 黑樱桃桌面图标](Stow/Assets.xcassets/AppIcon.appiconset/Stow.png)。应用界面固定为暖白浅色。移除各页的导航标题，首行用于搜索、筛选和选择。路径、文件名、底部标签和操作确认文案保留。[首页和链接页](Design/UI/Archive/Home-Links-Light.png) 展示静态设计方向，图中示例数据不进应用。旧版 [16 号选型稿](Design/UI/16/README.md) 仅保留设计过程。
- Brandkit、Claude Design 和 Garden 的 GPT Image 2 用于定色与制作原创标记，Minimalist 用于控制图形、留白和层级。云盘与本机使用云和手机镂空剪影，普通目录以波浪开口区分。列表和手势提示共用文件缩略图规则。本机图片使用文件本身，云视频仅展示服务返回的实际封面，缺图或其他格式显示扩展名。没有可用格式名时用单色纸张标记。没有预置影视海报、场记板或风景样图。
- UI Design Reference、UI Taste、Impeccable、Design Mobile Apps 和 iOS 27 Design 用于文件名层级、列表密度和操作区。SwiftUI Expert 与 SwiftUI Animation 用于状态、手势和转场。Duo 用于容器宽度、安全区、遮挡和键盘适配，切换窗口时保留导航、已选文件和播放器实例。
- 网盘包、Dev God 和 Dev Expert 指导接口核对和模块边界。`Desk` 管理账户工作区，`Storage` 统一处理权限和容量，`TransferQueue` 串行传输，`LinkShelf` 管理链接，`Checkout` 跟进订单。离线支持普通文件与部分未加密的点播 HLS。直播、加密、字节范围或含外部轨道的播放列表不保证可离线。
- 已静态查看源码、工程引用、配置、资源与 Git 变更。未编译、运行测试、启动模拟器、安装真机、验证 Duo 折叠或发起服务联调。登录、播放、广告、支付、上传和分享都未通过运行验证。
- 本包以跨媒体逐项审阅、分类回看和可导出的交付单区分基础网盘用途。正式分发前仍要核对独立身份、隐私声明、商品、账户删除、举报与屏蔽服务，以及与同类应用的重复度。当前未接账号删除和举报屏蔽接口，不能据此判断审核结果。
