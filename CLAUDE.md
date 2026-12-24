# MoShot

macOS 15+ 菜单栏工具：截图、标注、贴图，以及把屏幕区域录成 GIF 或 MP4。Swift 6，AppKit + SwiftUI，工程文件由 XcodeGen 从 `project.yml` 生成（`MoShot.xcodeproj` 不入库）。

功能、构建、测试入口和代码结构见 `README.md`，开工前先读它。

## 设计文档

设计文档不在仓库里，是两份 Claude Docs 文档（录屏一份，截图/标注/贴图一份），链接记在 Claude Code 的项目记忆里。

- 改功能或交互前先读文档的当前内容，用户会直接在文档里改动或用评论拍板。
- 实现和文档不一致时，两边一起改。截图那份的「实现状态」一节记录了已验证项、与文档的差异和尚未验证的项。
- 新功能先更新设计文档，等用户确认后再写代码。

## 常用命令

```sh
xcodegen generate --quiet
xcodebuild -project MoShot.xcodeproj -scheme MoShot -derivedDataPath build build   # Debug
xcodebuild -project MoShot.xcodeproj -scheme MoShot -derivedDataPath build test
```

新增或删除源文件后要重新执行 `xcodegen generate`。

## 约定

- 界面文案中英双语：`MoShot/Core/L10n.swift` 里的键要和 `MoShot/Resources/Localizable.xcstrings` 一一对应，不留没人用的字符串。
- 录制结果默认不自动复制到剪贴板（用户定的产品决策）。
- 所有快捷键都要能在设置里修改，新快捷键加进 `MoShot/Core/Shortcuts.swift` 的表里。
- 录屏流程只通过 `RecordingCoordinator` 和 `SessionStateMachine` 的状态表推进；截图走 `ScreenshotCoordinator`。
- `Config/Local.xcconfig` 是个人签名配置，已被忽略，永远不要提交。
- 只有用户明确要求时才提交、推送或发布。
- 运行日志（`Log`，写到 `~/Library/Logs/MoShot`）会随诊断包公开贴进 issue：只记操作、参数和错误，不记屏幕内容、识别出的文字、剪贴板内容、窗口标题和应用名。MoShot 不上传任何东西，只在检查更新和下载更新时访问 GitHub；自动检查更新默认关闭（都是用户定的产品决策）。

## 验证

屏幕采集和界面没法只靠单元测试。改动采集、导出或界面后，用 README「测试」一节里的调试入口实测（`--self-test`、`--ui-demo`、`--ui-shot <步骤>`、`--ui-settings <页>`），并截图确认。

- 优先用这些调试入口，少用模拟鼠标键盘：用户可能正在用这台电脑，模拟输入会落到别的窗口里。
- 实测会把屏幕内容写进 `~/Movies/MoShot` 和 `~/Library/Application Support/MoShot/Masters`，测完删除这些产物和临时截图。`--debug-crash` 留下的崩溃报告（`~/Library/Logs/DiagnosticReports/MoShot-*.ips`）和导出的诊断包（`~/Library/Application Support/MoShot/Diagnostics`）也要删。
- 汇报时分开写「实测过的」和「没验证的」。

## 发布

1. 改 `project.yml` 里的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`，同步 README 的功能列表和状态。
2. `scripts/build-app.sh`：生成 `dist/MoShot-<版本>.zip`（通用二进制、用发布证书签名）并打印 SHA-256，同时生成 `dist/MoShot-<版本>.dSYM.zip`。脚本会检查 dSYM 里有没有本机路径，只有它报「fine to publish」时才上传 dSYM；`signed:` 一行也必须是「fine to publish」才能发布这个 zip。脚本按版本号写文件，会覆盖 `dist/` 里同版本的旧包：试打包先改版本号，或在仓库的副本里打。
3. 提交，打标签 `v<版本>`，`gh release create --prerelease` 上传 zip 和 dSYM 的 zip。dSYM 只对这一次构建有效：上传之后不要重新构建再替换 zip。
4. 匿名下载 Release 里的 zip，确认哈希一致，再 `gh release edit v<版本> --prerelease=false --latest` 转成正式发布。应用内更新读的是「最新的正式发布」，所以一转正式，开着自动检查的用户就会看到它；zip 的文件名必须是 `MoShot-<版本>.zip`，版本号写满三段（`0.4.0`，不写 `0.4`），应用靠这个名字和 GitHub 给的 SHA-256 找到并校验安装包。
5. 更新 Homebrew tap（`luozhiyun993/homebrew-tap`）里 `Casks/moshot.rb` 的 `version` 和 `sha256`，`brew style` 检查后提交到 main。cask 里要有 `auto_updates true`（应用会自己更新）。

发布证书：

- 发布版用自签名证书「MoShot Signing」签名，这样用户升级后屏幕录制授权不会丢（用户 2026-12-24 定的）。私钥只在用户的登录钥匙串里，加密备份由用户保管，永远不要提交、上传或打印出来。第一次用它签名时系统会弹框要登录密码，由用户自己输入。
- 证书指纹写在 `MoShot/Update/CodeSigner.swift`，打包脚本也从那里读。0.3.5 起已安装的版本只接受这张证书签名的更新包，所以不能直接换证书（包括以后改用 Developer ID）：要先发一个同时认新旧两张、仍用旧证书签名的过渡版本。

用户发来崩溃报告时，用 `scripts/symbolicate.sh <报告.ips 或崩溃摘要>` 还原调用栈，它用 `dist/` 里对应版本的 dSYM（没有就先从 Release 下载到 `dist/`）。

本机安装给用户自己用时，用默认签名做 Release 构建（会读取 `Config/Local.xcconfig`），这样屏幕录制授权不会每次失效。

## 推广素材（`promo/`）

视频是 HTML 页面加一条暂停的 GSAP 时间线，`render.mjs` 用无头 Chrome 逐帧截图，`music.py` 按页面给出的提示点合成配乐，`build.sh` 合成成片。产物在 `promo/out/`（不入库）。

- `./build.sh`、`./build.sh shot`、`./build.sh full`：录屏介绍、截图介绍、两者合一的完整介绍。
- `./build.sh long`：长截图和文字识别的介绍（`long.html`，演示在 `part-long.js`）。
- `node slides.mjs`：一组 3:4 的介绍图，画面取自 `full.html` 的指定时刻。`node slides.mjs long` 是长截图和文字识别那一组（取自 `long.html`，产物在 `out/slides-long/`）。
- `node cover.mjs`、`node cover.mjs long`：4:3 和 3:4 的封面。后者用 `slides.mjs long` 截下的画面，要先跑它。
- 两段演示是可复用的模块（`part-rec.js`、`part-shot.js`，公共部分在 `lib.js`）。改它们之后，要确认三支视频都没被改坏：改动前后各渲染一批静帧逐字节比对（`node render.mjs --stills <时刻列表>`，用 `PAGE` 和 `OUT` 环境变量选页面和输出目录）。
- 图上和文案里的功能说明要对照 README 核对，不写应用里没有的东西。
- 小红书会给推荐站外平台的笔记限流：发小红书的标题、正文和图片上都不能出现 GitHub 等平台名、网址或仓库地址。图用 `node slides.mjs [long] --xhs` 生成（去掉仓库地址，产物在 `out/slides-xhs/`、`out/slides-long-xhs/`）。整套流程（出图、写文案、检查、存草稿不发布）在 `.claude/skills/xhs-draft/` 这个 skill 里；它只放在本机，不入库。
