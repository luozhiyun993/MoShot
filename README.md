# MoShot

像截图一样录屏的 macOS 菜单栏工具：按快捷键框选区域，录完得到一个 GIF 或 MP4，点一下复制或直接拖进聊天窗口。也能截图、标注，并把图片贴在屏幕上。

A macOS menu bar tool that records a region of the screen the way a screenshot tool captures one, and hands you a GIF or MP4 ready to drop into a chat. It also takes screenshots, annotates them, and pins pictures to the screen.

https://github.com/user-attachments/assets/c8626d36-2fd9-40f0-9f4c-ef578ea73195

## 功能

- `⌃⌘R` 唤起选区：拖拽框选、单击选窗口、空格选整块屏幕，方向键微调
- 倒计时后开始录制，再按一次 `⌃⌘R`、点控制条或点菜单栏图标停止
- 录制中磁盘剩余不足 500 MB 时自动停止，保留已录的内容；导出失败时，可以从结果卡片打开原始录制
- 每次录制保留一份母带，GIF 和 MP4 可以在结果卡片上随时切换，不用重录
- GIF 只编码发生变化的区域，静止画面不占体积；超出体积预算自动降一档
- 结果卡片：点「复制」只把文件引用放进剪贴板，或把预览图直接拖进聊天窗口
- 视频模式可录系统声音和麦克风
- 中英双语，所有内容本地处理

截图、标注和贴图（0.2.0 新增）：

- `⌃⌘S` 冻结画面后框选；还没拖动时，选择框自动贴合鼠标下的窗口、菜单或程序坞，滚轮在窗口和整块屏幕之间切换
- 放大镜显示坐标和颜色，按 `C` 复制色值
- 选区下方的工具栏：矩形和椭圆、箭头和直线、画笔、荧光笔、马赛克和模糊、文字、序号、橡皮擦，支持撤销和重做，画完的标注可以再选中修改
- 回车或双击复制，`⌘S` 保存，`⌘P` 把截图原位贴在屏幕上
- 贴图浮在所有窗口之上：拖动、滚轮缩放、`⌥` 加滚轮调透明度、双击关闭；`⌃⌘V` 把剪贴板里的图片贴到屏幕上
- 贴图会出现在 MoShot 自己的录屏里
- 全部快捷键都可以在「设置 → 快捷键」里修改

长截图和文字识别（0.3.0 新增）：

- 长截图：框选后点工具栏的「长截图」或按 `S`，画面恢复成实时的，在框内向下滚动，MoShot 边滚边拼；框旁的预览条显示已拼好的末端，滚得太快会提示往回滚一点
- 回车或再按一次 `⌃⌘S` 结束（复制，或按设置同时保存），也可以点框下方的「保存」「复制」，`Esc` 取消；固定在顶部和底部的栏只保留一份，最长 30000 像素
- 文字识别：`⌃⌘O` 框选一块区域（或单击选窗口），只识别其中的文字，不保存图片；截图工具栏里按 `X` 也能识别当前选区
- 识别结果出现在选区旁的面板里，可以修改、合并换行，回车复制；也可以在设置里改成识别后直接复制
- 识别用系统自带的文字识别，支持简体中文、繁体中文、日文、韩文和英文，不联网

反馈问题（0.3.1 新增）：

- MoShot 把自己在做什么记在本地日志里，只记操作和参数，不记屏幕内容、识别出的文字和窗口标题
- 「设置 → 关于」里的「导出诊断包」把日志、最近的崩溃报告和运行环境打成一个 zip，用户名和主目录路径会被替换掉
- 菜单栏菜单里的「反馈问题」生成诊断包，并打开一个已经填好版本、系统和崩溃摘要的 GitHub issue 页面，把 zip 拖进去就能提交
- 崩溃后再次启动，屏幕角落会提示一次，点一下就能反馈
- MoShot 自己不上传任何东西，诊断包只有你发出去才会离开这台 Mac；它只在检查和下载更新时联网（见下）

重新授权（0.3.2 新增）：

- 升级后屏幕录制权限失效时，引导窗口会说明原因，主按钮变成「重新授权」：清掉系统里对不上新版本的旧授权记录，再重新申请
- 「设置 → 关于 → 权限」里的按钮同样会变成「重新授权」；普通的引导窗口里也留了一个入口，给已经打开开关却仍被要求授权的情况

应用内更新（0.3.4 新增）：

- 「设置 → 关于」里的「检查更新」会去 GitHub 看有没有新版本。有的话点「更新」，MoShot 自己下载、核对校验值、替换并重新启动
- 「设置 → 通用」里的「自动检查更新」默认关闭。打开后每天查一次，发现新版本时菜单栏菜单里会多一项「更新到…」；不打开的话，只有点「检查更新」时才联网
- 检查更新只是向 GitHub 发一个带 MoShot 版本号的请求，不发送设备信息和使用数据
- 安装前 MoShot 会核对：下载的文件和 GitHub 公布的 SHA-256 一致、是同一个应用、签名完整。0.3.5 起还要求安装包由 MoShot 的发布证书签名，换成别的签名就拒绝安装
- 正在录制、截图，或者结果卡片还开着时不会更新；更新重启后屏幕上的贴图会关闭
- 从 0.3.4 或更早的版本更新后，macOS 会要求重新授权屏幕录制，引导窗口里点「重新授权」即可；麦克风开关开着时，下次录视频前会重新询问麦克风权限。0.3.5 起换成固定的证书签名，之后的更新会保留这些授权
- 用自己的证书签名的本地构建不会被自动替换，只提示有新版本并打开下载页

## 安装

```sh
brew install --cask luozhiyun993/tap/moshot
xattr -dr com.apple.quarantine /Applications/MoShot.app
```

Homebrew 7 及以上只加载受信任的第三方 tap，如果上面的命令被拒绝，先执行 `brew trust luozhiyun993/tap`。

MoShot 用的是自签名证书，没有经过苹果公证，所以 macOS 会拦截首次启动，第二条命令用来放行。也可以从 [Releases](https://github.com/luozhiyun993/MoShot/releases) 下载 zip，解压后拖进「应用程序」。

第一次按下快捷键时，MoShot 会引导你在「系统设置 → 隐私与安全性 → 录屏与系统录音」里授权，授权后需要重启一次应用。以后升级会保留这项授权，只有从 0.3.4 或更早的版本（临时签名）升上来时要重新给一次：这时系统设置里的开关还开着，但已经不起作用，来回拨开关也没用。点引导窗口里的「重新授权」，MoShot 会清掉旧的授权记录并重新申请。

## 反馈问题

遇到崩溃、卡死或者行为不对，在菜单栏菜单里点「反馈问题…」（「设置 → 关于」里也有）。MoShot 会做两件事：

1. 生成诊断包 `MoShot-Diagnostics-<时间>.zip`，并在访达里选中它。
2. 打开 GitHub 的新建 issue 页面，版本、系统和最近一次崩溃的摘要已经填好。

把 zip 拖进 issue 的附件框，写一句当时在做什么，提交即可。没有 GitHub 账号的话，用「导出诊断包…」拿到 zip，通过别的方式发过来。

诊断包里有 MoShot 的运行日志、最近 30 天内的崩溃报告（最多 5 份），以及机型、系统版本、显示器配置、权限状态和 MoShot 的设置。它不含屏幕内容、识别出的文字、剪贴板内容和窗口标题，主目录路径、用户名和电脑名会被替换掉。它是普通的 zip，发之前可以解开看。

如果 MoShot 根本打不开，可以手动取这两处的文件：

```sh
open ~/Library/Logs/MoShot                 # 运行日志 moshot.log
open ~/Library/Logs/DiagnosticReports      # 系统的崩溃报告，名字以 MoShot 开头的 .ips 文件
```

## 从源码构建

需要：

- macOS 15 或更高
- Xcode 16 或更高（开发时使用 Xcode 27）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`

```sh
xcodegen generate
xcodebuild -project MoShot.xcodeproj -scheme MoShot -configuration Release -derivedDataPath build build
open build/Build/Products/Release/MoShot.app
```

也可以在 `xcodegen generate` 之后用 Xcode 打开 `MoShot.xcodeproj` 直接运行。

### 签名

从源码构建默认使用临时签名（ad-hoc），任何 Mac 都能构建。但 macOS 的屏幕录制授权与签名绑定，临时签名每次构建都会变，授权也就要重新给。想让授权保持，在 `Config/Local.xcconfig`（已被 git 忽略）里填上自己的签名身份：

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = 你的团队 ID
```

### 打包

```sh
scripts/build-app.sh
```

生成通用二进制（arm64 和 x86_64）的 `dist/MoShot-<版本>.zip`，并打印它的 SHA-256。版本号取自 `project.yml` 里的 `MARKETING_VERSION`。

发布版用自签名证书「MoShot Signing」签名，私钥只在维护者的钥匙串里，证书的指纹写在 `MoShot/Update/CodeSigner.swift`。没有这张证书时脚本会停下来；要给自己打一个临时签名的包，用 `SIGN_IDENTITY=- scripts/build-app.sh`，产物的名字带 `-local`，不能当发布版用。

同时生成 `dist/MoShot-<版本>.dSYM.zip`：应用本体不带调试符号，崩溃报告里 MoShot 自己的调用栈只有地址，要靠这份 dSYM 还原成函数名和行号。它只对同一次构建出来的应用有效，每个 Release 都附带一份。

```sh
scripts/symbolicate.sh MoShot-2026-12-07-153002.ips   # 诊断包里的崩溃报告
scripts/symbolicate.sh summary.txt                    # 或 issue 里贴的崩溃摘要
```

默认使用 `dist/` 里与报告版本对应的 dSYM，也可以在后面跟一个 dSYM 或它的 zip。

## 测试

```sh
xcodebuild -project MoShot.xcodeproj -scheme MoShot -derivedDataPath build test
```

单元测试覆盖会话状态机、尺寸与布局计算、GIF 编码器（用系统解码器逐像素核对）、导出管线、录制的收尾（系统编码器卡住或出错的情况用模拟的编码器测，不要让真的编码器卡住：强杀后整台 Mac 可能重启），以及截图部分的标注模型与撤销、出图、快捷键表、窗口识别、贴图吸附、长截图的拼接（用合成的长页面逐行核对）和识别结果的排版，以及日志的轮转、诊断包的脱敏、崩溃报告摘要的解析和 issue 链接的拼接，以及更新的版本比较、发布信息的解析、下载校验、发布证书的核对和应用的替换与还原。

调试版的 bundle ID 是 `io.github.luozhiyun993.moshot.debug`，在系统设置里叫「MoShot Debug」。它的屏幕录制权限和正式版分开记录，运行调试版不会让已安装的正式版失去权限。

调试版另有几个不经过界面的检查入口，需要从一个已有屏幕录制权限的终端里直接运行二进制：

```sh
APP=build/Build/Products/Debug/MoShot.app/Contents/MacOS/MoShot
$APP --self-test            # 录 3 秒屏幕，导出 GIF 和 MP4，打印结果
$APP --self-test --audio    # 同上，并录系统声音
$APP --self-test --ocr      # 画一张中英混排的图，识别后和原文比对
$APP --self-test --scroll   # 打开一个自动滚动的长页面，拼成长截图后和整页逐行比对；加 --window 只采集这个窗口
$APP --self-test --diagnostics  # 用本机真实的日志和崩溃报告生成诊断包，列出内容，检查里面没有用户名和主目录路径
$APP --ui-demo              # 自动走一遍 框选 → 倒计时 → 录制 → 结果卡片；加 --ui-low-disk 模拟录制两秒后磁盘快满，
                            # 加 --ui-writer-fails 模拟录制两秒后写不进文件
$APP --ui-trace             # 正常运行，并把界面事件打印到标准输出
$APP --ui-shot annotate     # 打开截图遮罩并停在某一步：hover、select、annotate、pin、pinrec、
                            # ocr、ocrpanel、ocrtool、scrollidle、scroll、scrollsave、
                            # crashnotice（意外退出后的卡片）、diagexport（导出诊断包）、
                            # diagreport（反馈问题，会打开浏览器）
$APP --debug-crash          # 启动两秒后故意崩溃，让系统生成一份真实的崩溃报告；
                            # 再启动一次，应当出现「上次意外退出了」的卡片
$APP --ui-settings 5        # 直接打开设置的某一页
$APP --self-test --update   # 在临时目录里走一遍更新：把自己打成 zip，再下载、校验、解压、验签、替换、还原；不联网，不重启
$APP --ui-settings 4 --ui-update available   # 关于页的更新一行停在某个状态：checking、uptodate、available、
                            # ownsignature、nopackage、downloading、installing、failed、offline、busy
$APP --update-feed file:///路径/latest.json --update-now   # 从本地文件读发布信息，有新版本就直接更新并重启；
                            # 不带 --update-feed 时查的是 GitHub
```

`--ui-settings` 后面加 `--ui-language en`（或 `zh-Hans`、`system`）会在窗口打开后切换界面语言，用来确认界面当场跟着变；它改的是真实的设置，测完要切回去。

`--ui-shot` 和 `--ui-settings` 可以再加几个参数：`--ui-region x,y,宽,高` 指定选区；`--ui-dump <目录> --ui-dump-after <秒>` 把 MoShot 自己的每个窗口各存成一张图（屏幕锁定时也能用）；`--ui-isolated` 让长截图的几步只采集测试窗口。

## 代码结构

| 目录 | 内容 |
| --- | --- |
| `MoShot/App` | 入口、应用代理、自检 |
| `MoShot/Core` | 数据模型、设置、会话状态机、总协调器、文案、运行日志、带兜底的系统字体 |
| `MoShot/Diagnostics` | 查找和解析系统的崩溃报告、诊断包的汇总与脱敏、issue 链接、意外退出的检测 |
| `MoShot/Capture` | ScreenCaptureKit 采集与母带写入、长截图的逐帧采集 |
| `MoShot/Screenshot` | 抓取静帧、识别鼠标下的窗口、放大镜取样、长截图拼接、文字识别 |
| `MoShot/Annotation` | 标注模型与撤销、渲染器、图片导出 |
| `MoShot/Export` | GIF 编码器（量化、LZW、帧差分）、视频转码、导出管线 |
| `MoShot/Share` | 剪贴板、保存、文件位置 |
| `MoShot/System` | 全局快捷键、权限、开机启动 |
| `MoShot/Update` | 应用内更新：读取 GitHub 上的最新发布、比较版本、下载与校验、替换应用并重启；判断应用是谁签名的 |
| `MoShot/UI` | 选区遮罩、录制控制条、结果卡片、截图遮罩与标注工具栏、长截图的框和预览条、识别结果面板、贴图、设置、菜单栏、意外退出后的提示卡片 |
| `MoShotTests` | 单元测试 |
| `scripts` | 打包脚本 `build-app.sh`、崩溃报告的符号还原 `symbolicate.sh` |
| `promo` | 介绍视频的源码：动画、配乐和渲染脚本。`promo/build.sh` 生成录屏介绍，`promo/build.sh shot` 生成截图介绍，`promo/build.sh full` 生成两者合一的完整介绍，`promo/build.sh long` 生成长截图和文字识别的介绍；`node promo/slides.mjs` 生成一组 3:4 的介绍图（加 `long` 生成长截图和文字识别那一组），`node promo/cover.mjs` 生成封面 |

录制的界面之间不直接通信，都只向 `RecordingCoordinator` 发指令；它按 `SessionStateMachine` 的状态转移表执行。截图由平级的 `ScreenshotCoordinator` 负责，两者同一时刻只有一个在工作。

## 许可证

[MIT](LICENSE)

## 状态

当前版本是 0.3.6：磁盘快满时自动停止录制并保留已录的内容；录制中写不进文件时马上停止并说明原因；系统的视频编码器没有响应时，导出和录制都不再一直等下去；导出失败时可以从结果卡片打开原始录制。录屏的暂停与继续、裁剪与调速、历史记录、点击高亮，以及截图的界面元素识别等在后续版本。
