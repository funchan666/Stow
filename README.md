# Stow · 沙盒交接

[打开 Stow.xcodeproj](Stow.xcodeproj) · [工程定义](project.yml) · [沙盒配置](Config/Sandbox.xcconfig) · [新版六屏图](Design/Overview/Stow-Empty.png) · [空状态与插画](Design/Woodcut/Quiet/Art.md) · [底栏图标](Design/Runtime/Dock-Small.png) · [原创素材索引](Design/Runtime/Index.png)

这是面向文件交付与审阅的原生 SwiftUI 客户端。用户可以把照片、影片和文档组成一组，按顺序审阅，记录要保留、修改或搁置的文件，再导出审阅单。审阅决定、备注和进度保存在本机，分享云端文件不会带上这些记录。

## 底栏与收藏

底栏的四个页面是 **Recents、Files、Starred、Account**。中间的加号保留当前页面，登录后可选上传到 My drive 根目录、导入本机或在根目录新建文件夹。本机模式直接打开文件选择器。上传到子文件夹时，先进入目标目录，再点 **Upload files**。

**Recents** 顶部显示最近记录中的文件，点 **Open file** 回到预览。首次打开且没有内容时，**Add files** 和底栏加号共用同一入口。登录后可用 **All / Drive / Device** 筛选当前的最近记录。右上角的 **Plus** 打开会员页面。**Files** 集中显示可用位置，松林文件夹打开云盘，飞鸟文件夹打开本机。**Account → Plan details** 展开容量和套餐限制。

**Starred** 为空时，点 **Browse files** 就能回到文件页。收藏第一份文件后，网格、搜索和审阅操作随内容出现。收藏和目录都能切到列表，目录进入多选时自动改用列表。大字号时将主操作和文件名优先排在可读位置。网格中的星标和更多菜单分开操作。

在文件菜单选择 **Add to Starred**，或在预览时点星标。收藏支持本机文件、云端文件与文件夹、已下载的离线副本。只在本机按环境和账户记录标识，不复制文件或同步收藏。现有文件列表加载后才显示对应收藏。

**Recents** 和 **Starred** 可以按先后顺序、名称或大小排列。在 **Starred** 中按文件名查找，点 **To review** 只看尚未记录审阅决定的文件。底部的 **Review** 按当前筛选和排序打开这一组文件，跳过文件夹。文件访问与预览权限沿用原逻辑。

## 核心操作

1. 无需登录的路径可以从 **Use local files → Files → On this device → Import files** 开始。选两份以上支持预览的文件，点 **Select**，勾选后点 **Review**。本机独立空间与各个登录账户分开保存。
2. 下滑打开下一份，上滑返回上一份。第一次有相邻文件可翻时，落日印花文件夹会从对应边缘展开，露出相邻文件名和小图。可以直接接着拖动。越过切换距离时触发一次选择反馈，松手打开，退回阈值以内松手则取消。照片从本机按显示尺寸解码，云视频使用封面。引导不启动相邻文件的播放器或原件下载。
3. 图片和文档在预览就绪后提示，影音等实际播放后才提示。长文档从左右边缘滑动换文件，正文仍可滚动。视频下方留给进度条。开启减弱动态效果时提供静态指示，VoiceOver 可用 **Previous** 和 **Next**。单文件不展示教学。
4. 点铅笔或底部的 **Review file**，选 **Keep / Revise / Hold**，填备注并保存。从 **Files → Reviews** 或 **Account → Reviews** 过滤、回看，点 **Export all reviews (.csv)** 导出全部决定。此路径用来说明交付物的用途，未在设备上执行。
5. 云端功能需要测试账户。**My drive → Upload files** 支持系统文件选择器多选。文件先复制到本机，整批校验单件大小、排队占用和剩余空间。可在 **Transfers** 查看进度、取消或重试。当前为前台串行队列，中断后保留任务，上传重试前应核对云端结果。
6. 从云端文件菜单点 **Share**，或进入 **Files → Shared by me**，可查看分享记录、选择云端文件或文件夹、创建后复制链接或调起系统分享。勾选记录后点 **Stop sharing** 批量撤销，保留原文件。四个交互状态见 [LT 对接 UI 的分享画板](https://www.figma.com/design/LbCyJ0BI2CUGKzjw5fBTgD/LT-%E5%AF%B9%E6%8E%A5-UI?node-id=741-1295)。创建前刷新有效链接和库存，含锁定子项的父目录也不能发出。
7. 收到他人文件的入口是首页 **Search files / Paste** 或 `stow://open?link=<短码>`。每层目录默认全选，预检容量，匹配已有副本，分批转存。没保存的文件先提示保存，保存后再校验副本权限。没有配置 Universal Links。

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

- [空状态六屏图](Design/Overview/Stow-Empty.png) 是设计稿。前两屏为会话恢复和登录，第三至第五屏展示登录后的空账户，第六屏为本机模式。登录协议默认为未勾选。系统启动屏使用居中的狐狸，会话恢复时显示 Stow 字标。保留 [16B 桌面图标](Stow/Assets.xcassets/AppIcon.appiconset/Stow.png)。
- 米白底色配灰松绿控件，狐狸和选中星标用少量赤陶色。文件夹通过松林与飞鸟区分。文件类型图标和横幅在原生视图中降低饱和度，真实照片和视频封面保留原色。
- [空状态与插画](Design/Woodcut/Quiet/Art.md) 包含本版的 6 张空状态图和 5 张更新的插画。无示例文件、预置审阅或收藏。空目录、筛选无匹配、加载中和请求失败分别呈现。云盘核实为空后收起进度条，实际容量仍可在 **Plan details** 查看。在线共享集合和传输队列照常显示真实内容。
- Claude Design、Redesign 和 Garden GPT Image 2 用于布局重构、图形与配色。UI Design Reference、UI Taste、Impeccable、Design Mobile Apps 和 iOS 27 Design 用于界面层级和交互。底栏由 SwiftUI 实现，选中背景随位置切换，跟随系统减弱动态效果设置。通过 Duo 和 SwiftUI Expert 核对容器宽度、字号变化、安全区和折叠遮挡。
- 网盘包、Dev God 和 Dev Expert 指导接口核对和模块边界。`Desk` 管理账户工作区，`Storage` 统一处理权限和容量，`TransferQueue` 串行传输，`LinkShelf` 管理链接，`Checkout` 跟进订单。离线支持普通文件与部分未加密的点播 HLS。直播、加密、字节范围或含外部轨道的播放列表不保证可离线。
- 已静态查看源码、工程引用、配置、资源与 Git 变更。未编译、运行测试、启动模拟器、安装真机、验证 Duo 折叠或发起服务联调。登录、播放、广告、支付、上传和分享都未通过运行验证。
- 本包以跨媒体逐项审阅、分类回看和可导出的交付单区分基础网盘用途。正式分发前仍要核对独立身份、隐私声明、商品、账户删除、举报与屏蔽服务，以及与同类应用的重复度。当前未接账号删除和举报屏蔽接口，不能据此判断审核结果。
