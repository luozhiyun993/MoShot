# MoShot

像截图一样录屏的 macOS 菜单栏工具：按快捷键框选区域，录完得到一个 GIF 或 MP4，点一下复制或直接拖进聊天窗口。

A macOS menu bar tool that records a region of the screen the way a screenshot tool captures one, and hands you a GIF or MP4 ready to drop into a chat.

https://github.com/user-attachments/assets/c8626d36-2fd9-40f0-9f4c-ef578ea73195

## 功能

- `⌃⌘R` 唤起选区：拖拽框选、单击选窗口、空格选整块屏幕，方向键微调
- 倒计时后开始录制，再按一次 `⌃⌘R`、点控制条或点菜单栏图标停止
- 每次录制保留一份母带，GIF 和 MP4 可以在结果卡片上随时切换，不用重录
- GIF 只编码发生变化的区域，静止画面不占体积；超出体积预算自动降一档
- 结果卡片：点「复制」只把文件引用放进剪贴板，或把预览图直接拖进聊天窗口
- 视频模式可录系统声音和麦克风
- 中英双语，所有内容本地处理

## 安装

```sh
brew install --cask luozhiyun993/tap/moshot
xattr -dr com.apple.quarantine /Applications/MoShot.app
```

Homebrew 7 及以上只加载受信任的第三方 tap，如果上面的命令被拒绝，先执行 `brew trust luozhiyun993/tap`。

MoShot 是临时签名、未经公证的应用，所以 macOS 会拦截首次启动，第二条命令用来放行。也可以从 [Releases](https://github.com/luozhiyun993/MoShot/releases) 下载 zip，解压后拖进「应用程序」。

第一次按下快捷键时，MoShot 会引导你在「系统设置 → 隐私与安全性 → 录屏与系统录音」里授权，授权后需要重启一次应用。因为是临时签名，每次升级后这项授权要重新给一次。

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

默认使用临时签名（ad-hoc），任何 Mac 都能构建。但 macOS 的屏幕录制授权与签名绑定，临时签名每次构建都会变，授权也就要重新给。想让授权保持，在 `Config/Local.xcconfig`（已被 git 忽略）里填上自己的签名身份：

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = 你的团队 ID
```

### 打包

```sh
scripts/build-app.sh
```

生成通用二进制（arm64 和 x86_64）、临时签名的 `dist/MoShot-<版本>.zip`，并打印它的 SHA-256。版本号取自 `project.yml` 里的 `MARKETING_VERSION`。

## 测试

```sh
xcodebuild -project MoShot.xcodeproj -scheme MoShot -derivedDataPath build test
```

单元测试覆盖会话状态机、尺寸与布局计算、GIF 编码器（用系统解码器逐像素核对）、导出管线。

调试版另有几个不经过界面的检查入口，需要从一个已有屏幕录制权限的终端里直接运行二进制：

```sh
APP=build/Build/Products/Debug/MoShot.app/Contents/MacOS/MoShot
$APP --self-test            # 录 3 秒屏幕，导出 GIF 和 MP4，打印结果
$APP --self-test --audio    # 同上，并录系统声音
$APP --ui-demo              # 自动走一遍 框选 → 倒计时 → 录制 → 结果卡片
$APP --ui-trace             # 正常运行，并把界面事件打印到标准输出
```

## 代码结构

| 目录 | 内容 |
| --- | --- |
| `MoShot/App` | 入口、应用代理、自检 |
| `MoShot/Core` | 数据模型、设置、会话状态机、总协调器、文案 |
| `MoShot/Capture` | ScreenCaptureKit 采集与母带写入 |
| `MoShot/Export` | GIF 编码器（量化、LZW、帧差分）、视频转码、导出管线 |
| `MoShot/Share` | 剪贴板、保存、文件位置 |
| `MoShot/System` | 全局快捷键、权限、开机启动 |
| `MoShot/UI` | 选区遮罩、录制控制条、结果卡片、设置、菜单栏 |
| `MoShotTests` | 单元测试 |
| `promo` | 介绍视频的源码：动画、配乐和渲染脚本，`promo/build.sh` 生成成片 |

界面之间不直接通信，都只向 `RecordingCoordinator` 发指令；它按 `SessionStateMachine` 的状态转移表执行。

## 许可证

[MIT](LICENSE)

## 状态

当前是 0.1.0，对应设计文档里的 MVP。暂停与继续、裁剪与调速、历史记录、点击高亮等在后续版本。
