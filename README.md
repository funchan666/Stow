# Stow · Flutter

[Flutter 入口](lib/main.dart) · [依赖](pubspec.yaml) · [iOS 工作区](ios/Runner.xcworkspace) · [生产配置](Config/Production.xcconfig) · [应用插画](assets/prints)

Stow 用于存放、交付和逐项审阅文件。Flutter 负责页面布局、导航、文件状态、队列及分享流程。工程只包含 iOS 宿主，当前 Runner 目标为 iOS 17 及以上的 iPhone，界面为英语。Flutter 3.44 和 Dart 3.12，版本 1.0.0 (1)。首次使用或清理缓存后，先在项目根目录用 Flutter 解析依赖并生成本机 iOS 配置和 Swift 包，再从 `ios/Runner.xcworkspace` 打开 `Runner` scheme。

[登录页](lib/ui/shell.dart)内嵌 [iOS 官方登录控件](ios/Runner/SignInButtons.swift)。Apple 使用 [ASAuthorizationAppleIDButton](https://developer.apple.com/documentation/authenticationservices/asauthorizationappleidbutton) 黑底款，Google 使用 [GIDSignInButton](https://developers.google.com/identity/sign-in/ios/reference/Classes/GIDSignInButton) 浅色款。两个按钮等宽，高 52 点，间距 12 点。下方的协议默认未勾选，点按登录时会提示先勾选。两个协议链接可独立打开。勾选后再次点按才发起授权，登录中同时禁用两个按钮。实际授权与会话恢复沿用 [SignIn](ios/Runner/SignIn.swift)。

**Debug、Profile 和 Release 都连接生产服务，Apple 购买与恢复仍限沙盒。** 业务 `packageName` 为 `io.velmori.stow`，发行配置 `name` 保持 `Stow`。打包 Bundle ID 见[生产配置](Config/Production.xcconfig)的 `PRODUCT_BUNDLE_IDENTIFIER`，安装可能覆盖同标识的测试应用。正式分发前须核对签名、Apple 登录与 Google iOS 客户端绑定，以及正式商品和支付环境。

业务主机为 `https://b1wyazh.stow.lol`，上传主机为 `https://up.stow.lol`。两者的网盘前缀均为 `/app-api/stow`。令牌刷新沿用 `/app-api/member/`，下单和验单沿用 `/app-api/flow/`，均走业务主机。凭证和账户目录按业务主机、包名和发行名隔离，原测试环境的登录态和本机记录不会自动带入。可在不提交的 `Config/Production.local.xcconfig` 中覆盖配置。

## 文件和审阅

- **Recents** 用大图展示上次打开的文件。导入、上传和转存只更新最近列表，不会改写上次打开的记录。没有打开记录时，用最近处理过的文件标注 Recent file。登录后可筛选本机或云盘文件，使用 Search files 或 Paste 收取外链。
- **Files** 中的湖蓝松林文件夹打开 My drive，浅蓝月亮文件夹打开 On this device。通过中间加号或云盘目录的 Upload videos，可从 Photos 或 Files 多选视频，导入到本机后上传到根目录或当前自建目录。其他类型文件可通过 Import to this device 导入，再从本机目录用 Select 多选并上传。成功入队后打开 Transfers。
- **下载** 在 My drive、已转存的分享列表或云盘预览页点 Download，文件会加入 Transfers。下载完成后点 Open 或从 Offline files 打开。普通视频优先下载原片并检查可播放性，可离线的 HLS 点播保存为本地清单和分片。旧副本播放失败时可点 Download again，重新核对云盘权限，下载成功后再替换。未转存或锁定的分享不能直接下载。
- **Starred** 按账户保留收藏标识。可以查找、排序、切换列表与网格，用 To review 筛出尚未审阅的文件。目录多选可同时包含文件和文件夹，Review 只打开其中的文件。
- **Account** 保留会员、存储、Reviews、File transfers、Settings、退出登录和版本号。Settings 按隐私与广告、播放、关于和账户分组。可从 Account 或 Files 进入审阅与文件传输。
- **预览** 下滑打开下一项，上滑返回上一项。长文档从左右边缘切换，视频底部保留进度条手势。也可点 Previous 和 Next。文件审阅支持 Keep、Revise 和 Hold。Save & review next 保存意见后跳到本组下一份可访问、未审阅的文件。Reviews 按当前筛选导出 CSV，选择 All 可导出全部。分享面板关闭后清理临时 CSV，分享原文件不会附带本机批注。
- **批量审阅与交付** 在文件夹里用 Select 选多份文件，或在 Starred 用 Review 开始。每个本机工作区保留一个有序批次，复用每份文件已有的决定和备注。从 Recents 或 Files 可以继续下一份，按选择顺序只导出本批已有意见的 CSV。标为 Keep 的文件全部可访问、属于同一云盘目录且符合数量限制时，可以送入分享页预选。用户检查并点 Create link 后才创建链接。结束或替换批次只清掉选择，原有批注保留。
- **修改清单** 在 Recents 用 Import to review 导入本机文件，或用 Start a review 按顺序选取最近文件。预览时选 Review file → Revise，填写修改要求并保存。可定位的音视频可附上当前时间点。回到 Change list 可点文字重看对应片段，勾选完成或在 Done 里重新打开。清单保存在当前工作区，不随上传或文件链接发送。分享时预览单个文件或当前批次的未完成要求，仅发送预览文字。普通备注仍随原有审阅 CSV 导出。
- **保存到相册** 本机导入的视频和有访问权限的普通云盘离线视频均可免费使用 Save to Photos。云盘离线副本在导出前重新核对原云盘节点。排除 HLS 播放列表，由 iOS 检查视频兼容性并且仅申请添加权限。

## App Store 评分

首次打开工作区满 24 小时后，完成整批文件审阅回到结果页，或在 Transfers 看到全部任务成功结束，停留 2 秒可请求系统评分。继续操作、离开页面或进入后台会取消本次等待。本机各账户共用频率限制，同一版本最多请求一次，换版本也至少间隔 180 天。系统决定是否展示，Stow 不读取评分结果。

正式商店安装且 StoreKit 能验证本应用的商店 ID 时，Account → Settings → Rate Stow 可直接打开 App Store 评论页。成功打开后也会抑制自动邀请。沙盒没有正式入口，TestFlight 不显示系统评分弹窗。

## 隐私与安全

- **分享来源** 登录后的 Recents 会按 `getV2.lcList.us` 返回的短码显示 Shared collections，并标明内容来自 Stow 推荐。Find a share 用于查询分享链接或短码。通过 Scheme 打开时优先承接该链接，没有 Scheme 时登录响应也可能自动打开分享。分享页和自动出现的单视频转存提示都标注实际入口。同一分享再次打开时更新来源。打开分享本身不会把文件加入 My drive。
- **保存与播放** 未转存的视频需要先保存，已保存且通过访问检查的视频支持在线播放。免费空间足够时，Continue and save 可直接继续，无需订阅。看广告获得的是临时云空间。File transfers 仅管理文件上传和下载。
- **网页** 官网和协议页只在应用内展示配置的 HTTPS 站点及官网根域名。用户主动点按的站外 HTTPS 链接交给系统打开，站外自动跳转会被拦截。该限制独立于网盘接口、文件播放和预签名上传。

- **共享内容** 首页合集与分享接收页提供 Block this share 和 Report and hide。操作成功后当前账户在本机隐藏对应分享及已知别名，已转存的副本保留。记录写入受保护、排除备份的账户目录。读取失败时暂停展示外部分享。保存举报后可点 Email report… 打开邮件草稿，也可在 Account → Settings → Privacy & safety → Hidden shares 重新发起邮件、分享记录或解除屏蔽。草稿包含分享名称、举报原因、日期和一个分享标识，由用户确认发送。分享标识可能授予访问权限。当前按分享屏蔽，接口未提供可靠的发布者标识。
- **搜索** Paste 只填入文本。提交或点击历史记录时，原文及用户 ID 送到 search-check。返回多条时优先匹配输入的短码及其别名，多个子项指向同一输入短链时打开该分享。没有精确匹配时按返回顺序取首条可见且有短码的结果，进入与 Scheme 相同的分享接收页。空结果、目标已屏蔽或请求失败时留在搜索页。搜索历史默认开启，按账户在本机保留最近 15 条非空白提交，包括粘贴后提交的完整链接，重复搜索置顶。Account → Settings → Privacy & safety 可关闭或清空历史，保留之前明确关闭的设置。清理活动并退出会清除本机搜索、最近打开记录和播放位置，保留账户、文件、审阅和屏蔽记录。Recents 仍可按文件日期展示文件。
- **账号注销** 在线账户从 Account → Settings → Delete account 进入，确认后以当前会员令牌请求 `POST /app-api/stow/auth/log-off`，无查询参数和请求体。仅在 HTTP 成功、业务码为 0 且 `data` 为布尔值 true 时结束会话、移除本机登录凭证并清理活动记录。失败不会自动重发。普通退出只结束会话。服务端逻辑删除账号，网盘文件、分享和订单保留。用户可先处理文件、停止分享或管理 App Store 订阅。本机文件和审阅保留。送审前仍需确认关联数据的处置及 Apple 登录令牌撤销。
- **广告** 启动时更新同意状态，仅在 UMP 的 `canRequestAds` 允许请求、账号确认为免费且有匹配广告位时启动广告 SDK。若更新或表单出错，仍由 UMP 判断之前的选择是否有效。请求普通受众的非个性化广告，关闭发布商第一方标识、SDK 自动崩溃上报和启动时的中介初始化。Account → Settings → Report an ad 可查看说明、复制本次会话最近一次展示的响应 ID（如有）并打开 Google 表单。广告关闭由 SDK 提供。正式隐私披露仍需确认服务端的日志保留与 SDK 实际行为。

清理活动并退出或注销会结束当前审阅批次。注销成功还会清除本机缓存的分享地址与待转存记录。账号服务保留的分享链接是否可用仍由服务端决定。

## 引导和弹窗

- **广告位来源** 三种构建均使用正式 AdMob App ID `ca-app-pub-4423220037289714~1780059799`。开屏、插页和激励只采用 `getV2.data.adList` 中与当前 App ID 和发布商匹配的 Google 广告位，缺失时跳过该类型，不回退到测试单元。
- **启动与开屏广告** 系统启动图静态显示休息的狐狸，Flutter 接续狐狸轻动和蓝色加载条。开启减少动态效果时显示静态提示。无会话时直接进入登录页，登录或恢复会话后只在启动页尝试一次开屏。免费账户须满足 UMP、SDK、开屏广告位及其独立展示间隔（`adType=1`）。工作区就绪后，准备阶段最多等待 4 秒，通过后广告加载另限 4 秒。超时、未填充、收到分享或退到后台时放弃尚未展示的开屏。已展示时等广告关闭再承接分享。回到前台或进入首页后不补弹。设备日志分类 `AppOpen` 记录展示或跳过原因。
- **插页广告** 免费账户转存到 My drive 成功、主动点开视频、视频实际播放后返回文件夹时，共用同一条展示间隔。Stow 读取 `getV2.data.adList` 里 `adType=3` 的 `displayInterval`，单位为分钟。正整数按后台值执行，未下发、无效或为零时默认 0 分钟。按当前环境和账户记录 SDK 实际曝光时间，曝光后预加载一条备用插页。未到间隔、广告未就绪或当前页面不适合展示时直接继续操作，不排队补弹。转存后自动开播不重复判断，暂停恢复和循环不触发。设备日志筛选 `Interstitial` 可核对广告位来源、间隔、预加载、触发和曝光。
- **Stow Plus** 从 Account 顶部插画进入[套餐页](lib/ui/plus.dart)。自动选中可购套餐，底部显示 Apple 本地价格和计费周期。缺价时只显示美国参考价，可重新查价、管理订阅或恢复购买。当前生效或已预约的套餐不重复下单。
- **购买** 点击后并行查询 StoreKit 2 商品、安装环境和发行配置，核对商品、当地价格、币种、周期与订阅组。Flow 的 buy 返回订单号后，先把订单、账号、商品与 UUID 存入钥匙串，再在当前窗口调用 Product.purchase，并将 UUID 作为 appAccountToken。历史交易补验和广告初始化都在购买路径之外。
- **验单** 仅回传经过 StoreKit 2 验签并匹配订单的交易。buySuccess 的 purchaseID 取自下单结果，transactionId 为本次 Apple 交易号，verificationData 原样发送这笔交易的 JWS。HTTP 2xx 且业务码为 0 时保存确认记录并结束交易。取消和失败分别回报 canceled 和 error，等待批准时保留订单。会员权益以账号接口为准。
- **切换套餐** Apple 已确认当前周订阅时，即使本机缺少周订阅的旧订单，仍可为可售的月订阅下新单。换档记录保存原订阅交易号和申请时间。缺少直接匹配时，只将同一订阅链、目标商品一致、申请后发生的签名交易与唯一匹配的换档记录关联。Apple 确认下次续订换档时显示生效时间。
- **冷启动** 应用启动时先扫描 Transaction.unfinished，不等待登录。仅限当前测试包中启动前产生、Apple 已验签且属于本包订阅商品的沙盒交易。有效旧交易先将 JWS 和匹配信息存到本机钥匙串，再执行 finish。保存失败时让 StoreKit 保留交易。已撤销或已被升级替代的旧交易仅结束，不发放权益。登录后按原订单补验，确认后清除暂存凭据。新购买仍在后端确认后执行 finish。
- **恢复购买** 登录后监听 Transaction.updates，回到前台时在后台补验。仅用户主动恢复时调用 AppStore.sync 并检查 Transaction.currentEntitlements。兼容旧版钥匙串订单，按账号和交易号去重。验单失败或未匹配的交易留待补验，按 2、6、15 秒的间隔重试。结束交易不会移除当前订阅。换机后缺少订单绑定且后端尚未记账时仍需服务端支持。
- **开屏跳过后的全屏引导** 开屏超时、未填充、未到展示间隔或展示失败时，已确认的免费账户可在启动页后直接进入引导，无需等云盘列表刷新。新用户首次展示免费容量与 Plus 权益对比，老用户每天首次符合条件时展示 Plus 提醒。两页均可免费跳过，同一账户同一天最多显示一张。已展示开屏的本次会话当天不再叠加引导。会员、权益未确认时不展示，分享链接优先。查看套餐只打开价格页。
- **新用户判断** 优先读取登录响应或用户资料中的 `isNewUser`、`newUser`、`isNew`。缺少标记时，注册时间与本机首次登录时间相差不足 60 秒视为新用户。两种依据都缺失时，仅对本机没有引导记录的账户显示一次欢迎页。引导记录按账户保存在本机。
- **文件袋手势** 有相邻文件时展示抽取方向。首次视频提示在真实播放后触发，之前看过图片或文档提示不影响视频提示。减弱动态效果时使用静态提示，辅助导航保留显式翻页按钮。
- **云空间不足** 上传和转存显示所需空间、可用空间与目标目录，上传还计入队列已占用的额度。免费账户可查看 Plus 方案，符合激励条件时也可看广告领取临时容量，弹窗显示奖励大小和 04:00 UTC 重置时间。返回后重新检查，容量够用时再确认继续。已锁定的云盘项目也提供同样的扩容入口。本机存储不足和单文件大小限制单独处理。
- **转存** 打开单视频分享、点开或滑到未转存的视频时，先展示文件和转存入口。免费用户点保存后，弹窗内检查空间，失败可重试。空间足够时可查看 Plus 或点 Continue and save 免费转存。转存确认并通过访问检查后才打开视频。
- **封面与锁定** 最近、根目录、文件操作菜单及传输页按节点和短链匹配视频封面。返回的封面线索只用于补图，不提供播放权限。锁定项可进入空间管理，对应的云盘节点可确认后删除。

## 上传和分享

以下业务接口相对 `/app-api/stow`。预签名、会话确认和建档（`s3/*` 与 `net-disk/createFile`）走上传主机，目录查询、分享及撤销走业务主机。S3 对象请求使用独立客户端，原样使用预签名地址，不转发业务凭证，不跟随重定向。

| 步骤 | 接口和处理 |
| --- | --- |
| 检查文件 | `GET s3/multipart/init/presign/get` 提交原文件名、流式计算的 MD5 和字节数。拒绝空文件。新上传仅在 `data.InstantUpload` 为布尔值 `true` 时复用会话和对象键直接建档。为 `false` 时即使只有一片也走完整流程，缺失或类型错误时停止。 |
| 初始化及分片 | 常规上传向 `initUrl` 发起二进制类型的 POST，从 XML 读取 S3 的 `UploadId`。`GET s3/multipart/part/presign/get` 使用 `fileKey`、`uploadId` 和 `partCount`。逐片 PUT，校验编号并收集 ETag。 |
| 合并与确认 | `GET s3/multipart/complete` 只签发地址。按分片编号升序 POST XML，检查合并结果，再登录调用 `POST s3/tvm/complete`。仅当响应对象键与上传对象匹配才继续。 |
| 建档 | `POST net-disk/createFile` 发送 `parentId`、上传会话 `sessionId`、`url` 对象键、`fileName` 和 `coverFile: false`。保留完整精度的 `ecloudId`，核对目录和字节数后刷新库存。成功后可在 Transfers 打开目录或发起分享。 |
| 创建分享 | `POST resource/share` 提交按选择顺序去重的 `ecloudIds` 和 `packageName`。选择同一父目录下 1 至 100 项。首选项决定频道名称。检查已知子树的锁定、64 层和 5000 节点限制，服务端负责最终权限与树校验。只接受服务端返回的完整 HTTPS 链接。 |
| 历史与撤销 | **Files → Shared by me** 以 `GET advertisement/page` 分页，识别 `type=6` 且 `sourceType=5` 的分享频道。按启用状态和过期时间显示。可多选停止分享，逐条用广告 `id` 请求 `DELETE advertisement/delete`，仅在返回 true 后清除对应记录。原文件保留。 |

各上传入口成功入队后打开 Transfers，按当前任务、排队、需要处理和已完成分组。计算摘要和传输分片时可以继续管理云盘。建档前重新核对目标目录、权益与剩余容量，建档与目录核对期间串行处理写入。传完字节后仍显示确认阶段，完成核对后才提供分享。

Transfers 的新完成记录显示 Instant upload 或实际上传的分片数，旧记录缺少该信息时不推断。Debug 日志可筛选 `StowUpload`，核对初始化结果、分片、合并、会话确认及建档。抓包时同时关注上传主机和预签名 URL 的存储域名。分片合并后若确认失败，重试复用原会话。

通过云盘访问检查后，预览可复用同一账户、同一节点的离线副本或已完成上传的本机原件。分享页也会用匹配的照片生成缩略图。清空已完成任务会移除依赖这些记录的关联，保留本机原件。分享成功后可展开所选清单、查看和复制链接或使用系统分享面板。历史接口只列短码时，优先使用当前账户保存的真实地址。若发行配置提供 `shareUrl`，按文档去除首尾空白后直接拼接短码。两者都缺失时仅支持复制短码和打开频道，不推断域名。

导入时先复制文件到本机，再校验账号、整批大小、排队占用与可用空间。云盘单文件缺少大小时，可用当前账号已核对的建档记录或同源文件的一致大小补齐。账号或剩余空间暂时未知时自动复查一次，仍未确认时可点 Try again 复用原文件和目标目录。Debug 日志中的 `StowUpload preflight` 表示上传前检查，`init InstantUpload` 才是初始化接口返回的秒传结果。

Transfers 为前台串行队列。中断任务等待手动重试，分片中断重新申请预签名。合并后保存会话检查点，建档已返回节点 ID 时只重查目录。取消会停止本机任务。文档未提供远端分片清理接口。若最后一次请求结果不明，先核对 My drive 或 Shared by me。

免费上传仍优先读取 `quotaConfig` 中的 `uploadBytesPerSecond`、`uploadMaxBytes`、`activeLinkLimit`。缺省沿用 37,500 B/s、单文件 100,000,000 字节和 3 条有效分享。新版文档未确认这三个字段及正式值。普通下载沿用 300 kb/s。

## 代码和原生能力

- [工作区](lib/data/desk.dart)、[文件与容量](lib/data/models.dart)、[传输](lib/data/transfers.dart)、[分片上传](lib/data/multipart.dart)、[转存与分享](lib/data/publishing.dart) 管理业务状态。iOS 使用[蓝色睡狐图标](ios/Runner/Assets.xcassets/AppIcon.appiconset/Stow.png)。[页面](lib/ui) 使用[雾蓝原创素材](assets/prints)。空态、请求失败、载入中和筛选无匹配分别展示。没有预置文件、收藏、审阅和用量。
- [原生请求层](ios/Runner/Gateway.swift) 省略查询参数和 JSON 各层对象的 `input` 字段。`release-package/getV2` 继续用系统首选语言作为 `lang`，缺失时回退到 `en`。预签名上传不改动签名地址或文件内容。
- [外链入口](ios/Runner/SceneDelegate.swift) 支持 `stow://open?link=<短码>`，未配置 Universal Links。冷启动、热启动和前台再次唤起均优先打开本次 Scheme，已在同一分享页时原地刷新。需要登录时保留待打开的分享。仅在没有有效分享 Scheme 时使用本次登录返回的 `shortLink` 或 `shortlink`。普通回前台不重放已展示的链接。
- [请求层](lib/data/gateway.dart) 保留 Search 的原始 query、游标与 feedId。分享子目录按 `landingPage` 打开，每层默认全选。转存先核对虚拟短链、容量和已有副本，再分批绑定。未保存的文件需要先完成转存和访问检查。
- [iOS 桥接](ios/Runner/StowBridge.swift) 和 [会话](ios/Runner/Session.swift) 负责 Apple / Google、钥匙串、带凭证的请求、系统选择器、系统分享、文件和媒体、StoreKit、广告同意与权益。沿用原来的账户隔离、收藏键、文件目录、审阅记录和 Transfers.json 日期基准。普通文件和部分未加密的点播 HLS 可离线保存。直播、加密、字节范围和外部轨道播放列表不在离线支持范围内。
- [支付](ios/Runner/Checkout.swift) 仅供沙盒，测试 SKU 为 `coins_1.99` 和 `conis_4.99`，对应 `usdPrice` 为 999 和 9999。切换商品时同步核对套餐名称、周期和美国参考价。
- Account → Settings → About Stow 提供[官网](https://www.stow.lol)、[隐私政策](https://www.stow.lol/privacy-policy/index.html)和[用户协议](https://www.stow.lol/terms-of-service/index.html)。登录页和订阅页共用同一组协议地址。
- 登录页和 Account → Settings → About Stow 提供 Contact support，可复制 `LingTippens27@outlook.com` 或打开邮件应用。普通咨询不会自动附带账户信息或文件。
- [容器适配](ios/Runner/SceneDelegate.swift) 传递宿主布局边距、分隔区、遮挡区和侧边偏好。Flutter 使用窗口和容器约束，处理不对称安全区、键盘、大字号和减弱动态效果。iOS 27.1 起可读取新的容器区域，早期系统沿用普通安全区。

## 测试用例

[引导与文件](test/library_test.dart) · [上传、分享与转存](test/publishing_test.dart) · [分享唤起](test/share_launch_test.dart) · [iOS 会话](ios/RunnerTests/RunnerTests.swift)
