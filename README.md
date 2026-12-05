# CC Desk for iOS

[cc-desk-tunnel](https://github.com/sun168567/cc-desk-tunnel) 的 iPhone 客户端。服务端仍然跑在你自己的 Linux 服务器上，
Claude Code 也还在那里；这台手机只是一块能看、能批、能发消息的屏幕 —— 和项目里「手机上的浏览器」同一个角色，
但用的是原生界面，并且把证书固定、断线重连、审批卡片这些事做在客户端里。

- 目标系统：iOS 17 及以上（SwiftUI，无第三方依赖）
- 对应服务端协议：`PROTOCOL_VERSION = 32`（服务端 0.3.25 一代）。协议版本运行时从服务端 `/health` 读取，
  服务端升级到新协议后不需要改客户端，只要 `/health` 报出的数字是客户端认识的形状即可
- 与桌面客户端共用的东西：同一个服务端、同一批会话、同一份历史

## 目录

```text
Sources/CCDesk/
  App/        入口与主界面骨架
  Net/        地址解析、证书固定、HTTP 登录、WebSocket 收发
  Wire/       JSON 取值、phrase 渲染、协议模型
  Store/      连接状态、会话数据、命令
  Model/      事件 → 条目 → 回合（移植自桌面端 transcript.ts / conversation()）
  UI/         登录、会话列表、对话、审批卡、计划卡、提问、设置
  Resources/  phrases.json（中文词条，由 tools/make-phrases.mjs 生成）
tools/make-phrases.mjs   从 cc-desk-tunnel 仓库重新生成 phrases.json
scripts/build-ipa.sh     Mac 上编译并打出未签名 ipa
.github/workflows/build-ipa.yml   GitHub Actions 里出未签名 ipa
project.yml              XcodeGen 工程描述
```

## 构建

这个工程**需要 macOS 才能编译**（iOS 的 SDK 与链接器只有 Xcode 提供，Windows 上无法生成 ipa）。
两条路，选一条：

### A. GitHub Actions（Windows 用户走这条）

1. 把 `ccdesk-ios` 这个目录推到一个 GitHub 仓库（公开或私有都行）。
2. 仓库的 Actions 会跑 `Build unsigned IPA`。第一次需要点一下允许 workflow。
3. 跑完在 Actions 页面下载产物 `CCDesk-unsigned-ipa`，里面是 `CCDesk-unsigned.ipa`（未签名）。

### B. 自己的 Mac

```bash
brew install xcodegen
bash scripts/build-ipa.sh          # 产出 out/CCDesk-unsigned.ipa
```

或者在 Xcode 里：`xcodegen generate` → 打开 `CCDesk.xcodeproj` → 选自己的开发者账号 → Run 到手机上。

## 自己签名

未签名的 ipa 装不进 iPhone，用你自己的 Apple ID 签：

1. Windows 或 Mac 上装 [Sideloadly](https://sideloadly.io/)（或 AltStore / SideStore）。
2. 把 `CCDesk-unsigned.ipa` 拖进去，填 Apple ID，开始。
3. 手机上「设置 → 通用 → VPN 与设备管理」里信任这个开发者证书。

免费 Apple ID 的限制是：**签名 7 天有效**，最多 3 个 App，需要每 7 天重新签一次（AltStore 可以自动续）。
付费开发者账号（$99/年）签一次可用一年。

如果 Sideloadly 报 bundle id 冲突，把 `project.yml` 里的 `PRODUCT_BUNDLE_IDENTIFIER`（默认 `com.ccdesk.remote`）
改成你自己的，重新构建即可；Sideloadly 界面上也能直接改。

## 第一次连接

在登录页填三样东西：

| 项 | 说明 |
| --- | --- |
| 连接方式 | 见下面两种 |
| 服务器地址 | 形如 `https://desk.example.com:8787`。桌面客户端里显示的服务地址直接粘过来即可；如果你在「浏览器访问」里设过访问路径（比如 `desk`），写成 `https://域名:8787/desk` |
| 服务凭据 | 安装服务端时打印的那串随机凭据。它等同于完全控制权，别外传 |

两种连接方式：

- **服务凭据直连**（默认，推荐）：直接连 `/ws`。不需要开启「浏览器访问」，也不吃浏览器登录的空闲超时。
  代价是服务端会把这台手机记成一台设备（名字默认取手机名，可在设置里改），它不开执行通道，会话仍然在服务端或其他电脑上执行。
- **浏览器访问**：先用凭据（和两步验证码）在 `{prefix}/api/login` 换成 Cookie，再连 `{prefix}/api/ws`。
  需要先在桌面客户端「设置 → 浏览器访问」里开启。适合你已经在用浏览器工作台、想共用同一套登录策略的情况。

**证书**：自签部署时，在「高级 → 证书指纹」里填安装汇总打印的 SHA-256 指纹（冒号可有可无）。
留空则按系统信任链校验；如果第一次连不通，App 会把服务器当前的指纹摆出来让你核对后决定是否信任（只在你点「信任并记住」时才保存）。

**Origin 头**：「浏览器访问」方式下，服务端要求 `Origin` 与它由 `Host` 算出的来源一字不差。
经反向代理、端口映射或只填 IP 时，自动推算的值可能不对，在「高级 → Origin 头」里手填真实来源即可；
不想管也没关系 —— 握手失败会自动改用服务凭据直连（同一份凭据，功能相同），界面会提示一句。

## 能做什么

- 会话列表按「设备 → 项目」分组，每台电脑在线/离线、能不能执行都标出来；有会话在等你审批时单独顶到「等你处理」
- 打开会话读历史（含向上翻页加载更早记录），流式看回复、思考摘要、工具调用与输出
- 发消息；运行中追加消息；停止；上一轮被停下时「接着继续」
- 审批：允许 / 拒绝 / 继续等（停倒计时）；Claude 的计划卡（选执行模式、改计划、退回继续规划）；提问卡（单选/多选/自己写）
- 改审批模式 / 模型 / 推理强度，压缩上下文，重命名、免打扰、删除会话
- 新建会话：在服务端容器里，或在某台在线电脑已有的项目里
- 分叉会话、把会话移到别的项目（需要直连模式）
- 导出 Markdown（只有问答 / 连过程一起），走系统分享面板
- 看 5 小时与每周额度、上下文占用、单轮用量与会话累计用量
- 外观：字号、折叠中间过程、显示思考摘要、展开工具入参

## 逐字选择与保存

- 正文、代码块、工具输出都是 `UITextView`，可以拖手柄逐字选择，系统菜单里有拷贝/全选/查询
- 工具行、终端输出可长按或从菜单「保存为文件」，走系统分享面板存进「文件」App
- 工具行右键菜单：保存输出为文件 / 拷贝输出 / 拷贝入参

## 终端（直连模式，实验）

会话没有运行时，对话页右上角菜单里有「终端（取文件用）」：那是会话所在电脑上的 PTY，
可以 `ls` / `cat` / `base64 -w0 文件`，输出可逐字选择，也可以整段保存为文件带走。
它不是完整终端：颜色和光标位置会被去掉，只显示文本。

## 实时同步

这台手机和你在用的桌面客户端连的是同一个服务端，状态是推过来的，不用轮询：

- 任何一台电脑上会话开始运行、等你审批、跑完，`session.updated` 会立刻到这里：列表上看得到状态，等你的会话会顶到最前面
- 你打开的这条会话，服务端把它的每一条事件都推给这里（`session.subscribe`）——**别的电脑在同一个会话里操作，手机上同步显示**
- 有会话等你处理时发本地通知，锁屏可见（可在设置里关）
- 设备上下线、执行通道就绪：`devices` 帧推送，设置里的设备列表实时更新
- 断线自动重连（指数退避），回到前台自动补连；重连后按 `afterSequence` 续订，不漏事件

## 文件面板（直连模式）

会话列表右上角的文件夹图标打开它：服务端的文件，以及每台在线电脑上的文件，都能列目录、进子目录、点开下载再发给别人。

实现走的是服务端给桌面客户端的那条路，没有另开接口：

```text
auth{tunnel:true}          → tunnel.offer{connectionId, secret}
ready.files                → 服务端数据目录、home、有没有 sftp-server、有没有 Landlock
第二条 WSS → files.attach{connectionId, secret}
  └─ 这条连接上跑 SSH 客户端（curve25519-sha256 + aes128-gcm@openssh.com，`none` 登录）
       session → env CC_DESK_TUNNEL_FILES=server|<设备ID> → subsystem sftp
         └─ SFTP v3：REALPATH / OPENDIR / READDIR / OPEN / READ / CLOSE
```

下载到临时目录后走系统分享面板存进「文件」App。`ready.files.server` 为 false（0.3.17 前的镜像没有 sftp-server）时，
服务端自己的文件看不到了，但其他电脑的文件照旧。

## 做不到（因为手机不是执行端，也因为服务端的浏览器权限就是这样）



- 终端（`terminal.open` 属于桌面/ccdt 的能力，浏览器连接会被断开）
- 文件面板（走 SFTP，需要执行通道）
- 项目增删、定时任务、客户端升级、账号登录管理

直连模式下 `session.fork` / `session.move` / `project.*` 这些桌面命令是可用的，所以分叉和移动做了；浏览器访问模式下服务端会拒（`web_forbidden`），界面上就不显示这两项。

## 协议实现要点（给改代码的人）

- 一帧一个 JSON 文本消息，入站上限 256 KiB；`auth`/`web.auth` 必须在 5 秒内发出
- 服务端每 15 秒 ping 一次，两次没 pong 就断开（URLSession 自动回 pong）
- `session.event` 是落库事件（带 `sequence`）；`session.fragment` 是流式片段（不落库、无 sequence）。
  同一运行里任何一条落库事件到达，就丢掉当前片段缓冲区
- 大历史会走 `session.history.part`：`data` 是消息数组 JSON 的**文本切片**，每收一块回一次
  `session.history.next`，拼完再解析
- `ready.sessions` 只是目录；真正的历史要 `session.subscribe`，回来的可能是 `session.snapshot`（replace/append）
- `ready` 之后服务凭据直连还要发一帧 `device`（`id` 要稳定），否则 `message.send` 会得到 `device_unknown`
- 浏览器连接的 `session.create` 必须带 `deviceId`（某台在线电脑），服务端会话用 `server.session.create`

## 排错

| 现象 | 多半是 |
| --- | --- |
| 浏览器访问连不上、自动改成直连 | `Origin` 与地址对不上（代理/端口映射/只填 IP）。手填 Origin，或就用直连 |
| 提示证书不一致 | 服务端重装或换了证书，用设置里「服务器当前的指纹」更新 |
| 连接后立刻断，日志码 4002 | 协议版本不一致：服务端太旧（本客户端按 v32），升级服务端 |
| 发消息得到 `device_offline` / `execution_offline` | 会话所在的那台电脑不在线，或它的执行通道还没就绪 |
| 审批按钮没出现 | 另一台设备已经答过了（`approval_answered`），或者运行已经结束 |
| 历史只显示一部分 | 向上翻页；或服务端历史被压缩过（`native.compact`） |

## 许可

与上游一致，Apache License 2.0。这是第三方客户端，与 Anthropic 及 cc-desk-tunnel 作者无隶属关系；
「Claude」「Claude Code」是 Anthropic 的商标。
