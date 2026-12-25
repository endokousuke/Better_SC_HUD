# SC Better HUD

Windows 平台的《星际公民》遥测仪表。使用游戏提供的本机遥测服务，不读取游戏内存、不注入游戏，也不发送游戏操作。

## 准备

1. 在游戏的 **Options → Comms, FOIP, VR & Head Tracking** 中将 **Game Telemetry** 设置为 **Yes**，复制同页的 **Game Telemetry Passphrase**。不需要启用 Game Telemetry Actions。
2. 安装 Flutter 和支持 Windows 桌面开发的 Visual Studio C++ 工具链，在项目根目录执行 `flutter pub get` 和 `flutter run -d windows`；发布构建使用 `flutter build windows`。
3. 在软件普通窗口中粘贴通行短语并连接。服务固定连接本机 `127.0.0.1:2942`。收到首个有效遥测帧后，短语以 **UTF-8 明文**保存到可执行文件所在目录的 `telemetry_passphrase.txt`；每次启动自动读取并尝试连接。可以编辑此文件或在输入框输入新短语；只有连接成功才会替换已保存内容。读取或保存失败会在界面提示，请确保程序目录可写。
4. 连接成功后，默认 **F5** 切换普通窗口和 Overlay，**F6** 切换战斗精简模式，**F8** 切换个人状态和飞行仪表。四个快捷键可分别设为不同的 F1–F12，旧配置冲突时会为新增快捷键选择未占用键。在普通窗口通过拖拽示意图、滑块或输入百分比调整 HUD 位置，默认位于右中，0% 和 100% 对应 HUD 可移动范围的两端。高度单位、快捷键、犯罪等级选项、位置和声音告警设置会保存。

通行短语文件未加密，能访问该目录的其他用户或程序可能读取它；请勿分享此文件，注意目录权限，并在不再需要时手动删除。开发模式下该文件位于构建出的 Windows 可执行程序目录，不一定是源代码项目根目录。首次连接失败会停止重试并保留输入框内容，供用户编辑或重新连接；已成功连接后若断线，则自动重连。

普通窗口的最小外框宽度为 430 逻辑像素，最小高度为 500 逻辑像素；独立 Overlay 不受该限制。

官方 [Telemetry API 文档](https://developers.robertsspaceindustries.com/sc/sdk/5.0.0/telemetry/) 说明该服务默认关闭，其协议可能随游戏版本变化。目前对接 SDK `sc-5.0.4`；字段与许可注意事项见 [lib/telemetry/PROTOCOL.md](lib/telemetry/PROTOCOL.md)。不同版本并不保证兼容，当前不能自动检测所有不兼容情况。

## 显示规则

- 驾驶员（PILOT）和其他乘员（CREW）显示飞行 HUD；角色为 UNSPECIFIED 时改为显示个人生存状态，炮手及其他角色不显示飞行或生存面板。游戏不一定为每个乘员座位提供飞行数据，缺失数据以 `—` 显示。
- 食物与水分各自每秒采样，以最近一分钟的有效数据估算每分钟消耗百分比及降至 10% 的剩余时间；数据不足或没有下降时不预测。检测到某一数值上升时，该项标记为补给中并暂停预测，连续观察到两次下降后重新计算，不影响另一项。预测是假设近期消耗速度持续的估计，不保证实际游戏结果。
- 个人状态 Overlay 仅显示已有有效倒计时且未处于补给中的项目；名称、百分比和消耗率在第一行，倒计时在第二行。普通窗口在倒计时不可用时显示 `—`，补给期间仍显示“补给中”。
- 徒步或 EVA 时，食物与饮水信息上方显示环境可呼吸性、玩家所在位置的当前重力（G）、环境气压（atm 或 kPa）和外部温度（°C）。窗口模式横排显示，Overlay 逐行显示。不可呼吸、重力高于 1.2 G、温度低于 −1 °C 或高于 40 °C 时，对应项目显示红字。辐射读数大于 0 时，在食物与饮水信息下方以红字显示当前辐射值。Overlay 可在倒计时暂不可用时单独显示环境信息。
- 只要遥测连接有效且角色状态存在，食物和水分即使在飞行面板、战斗模式或 Overlay 下也继续采样；断线、角色状态缺失或相应数据无效时重置。
- 「显示设置」中的「环境气压单位」默认为 atm，可切换为 kPa。应用以遥测的 atm 值乘以 100 换算为 kPa，最多显示两位小数。窗口和 Overlay 共用这一设置。
- 默认 F8 临时在个人状态和飞行仪表之间切换，量子跃迁信息属于飞行仪表。窗口和 Overlay 共用临时选择，离座、入座、换座或角色与移动状态变化后恢复系统自动选择。显示设置可修改切换快捷键，也可用「惊喜快捷键开关」开关单独禁用 F7 演示。四个快捷键互不重复。
- 窗口模式始终以白色显示当前 UEC 余额。余额变化时显示增减金额 5 秒，增加为绿色，减少为红色。Overlay 在屏幕中央偏上固定显示余额模块，仅在余额变化的 5 秒内出现。位置由 [hud_overlay_renderer.dart](lib/hud/overlay/hud_overlay_renderer.dart) 中的 `overlayBalanceX` 和 `overlayBalanceY` 控制，取值范围为 0–1。连续变化以最近一次变化为准并重新计时。首次取得余额及断线后重连不会被误判为变动。
- “到账”声音开关默认开启，可独立关闭并保存；沿用声音总开关和音量滑块，音量修改立即影响正在播报的语音。有效连接期间 UEC 余额增加时按增加额顺序播报，首次获取、数据缺失及断线重连不播报。遥测仅提供余额，无法区分玩家转账与任务奖励等其他收入；快速连续收入可能被合并为一次余额增量。语音素材会说“支付宝到账……元”，仅用于模拟游戏内 UEC，不代表真实支付或支付宝官方；素材来源和使用限制见 [asset/audio/receipt/INTEGRATION.md](asset/audio/receipt/INTEGRATION.md)。
- UEC 面板在两种模式下都显示本次净收益和近 1 小时净收益。本次净收益为当前真实余额减去本次首次取得的余额。近 1 小时净收益统计最近 60 分钟内观测到的收入减去支出，不足 60 分钟时显示本次实际净收益。暂时断线或角色数据缺失期间保留基准，恢复时发现的余额差额按恢复时间计入。返回主菜单、手动断开或重新发起连接后重新统计。到账演示金额不计入收益。
- 普通窗口的独立通缉等级卡片和 Overlay 右上角的警星卡片默认使用游戏遥测的真实等级，也可在显示设置中选择 1–5 级。等级为 0 时，普通窗口显示五颗空心星，Overlay 隐藏卡片。等级不可用时两种模式均隐藏卡片。Overlay 警星位置和大小独立于 HUD 位置和缩放设置。
- 到账演示使用当前有效遥测余额模拟增加 90,000,000 并触发到账语音。演示语音只受音量滑块控制，声音总开关和到账语音开关只控制自动播报。增加提示显示 5 秒，第 7 秒显示减少 90,000,000 并恢复最新遥测余额，减少提示显示 5 秒。重复按键重新计时而不叠加，断线或余额不可用时取消。演示不会修改游戏余额，真实余额在演示期间仍持续更新，真实增额仍可触发语音。
- 显示当前位置和飞船总体健康百分比；飞行时还显示当前 G 值、飞行速度、垂直速度、雷达高度、矢量角、起落架状态、耦合或解耦模式及估算落地时间。健康、起落架或飞行模式数据缺失时显示 `—`，解耦模式显示红色。战斗精简模式隐藏当前位置、过载、起落架、飞行模式和估算落地时间，不影响声音告警和后台计算。高度可选米或英尺，换算后截断小数；垂直速度随高度单位显示 m/s 或 ft/s，飞行速度始终显示 m/s。G 值大于 10 或估算落地时间小于 10 秒时相应数值显示红色。
- PATH ANGLE 根据 `asin(垂直速度 / 总速度)` 估算并以度显示；总速度无效、为零或与垂直速度不一致时显示 `—`。此估算假设两种速度参考系一致且向上为正，官方协议未明确保证这些假设。
- 雷达高度无效时，包括观测到的 float32 最大有限值 `3.4028234663852886e+38`，隐藏高度、垂直速度、PATH ANGLE 和落地 ETA；当前 G 值仍可显示。该特殊值的含义尚未得到协议保证。
- 声音告警默认开启，普通窗口可通过总开关、过载／拉起／高度／导弹独立开关及 0%–100% 音量滑块控制；音量立即应用到正在播放和后续的四种声音。总开关关闭不改变各项选择，独立开关和音量均会保存。G 值严格大于 10 时播放 over-g；估算落地时间小于 10 秒、雷达高度小于 3000 m、垂直速度小于 -30 m/s 且飞行速度大于 100 m/s 时播放 pull-up；高度小于 5000 m 且垂直速度小于 -100 m/s 时播放 altitude。启用的 pull-up 条件成立或当前 pull-up 音频尚未播放完成时不启动 altitude；若 altitude 已在播放，仍让当前音频播放完成。关闭 pull-up 后，已有播放完成时不再阻止符合条件的 altitude。游戏报告来袭导弹警告时播放 rwr。
- 告警条件持续成立时完整播放后循环；条件解除、关闭告警、断线或数据过期时，当前音频播放完毕后不再循环。退出应用时可直接停止。各告警可同时播放，均要求驾驶员或乘员；高度和过载告警在量子航行中禁用。导弹告警依赖游戏提供的 `annunciators.misl` 状态，游戏内表现需要实测。这是基于遥测的辅助提示，不是可靠的飞行安全系统。
- Overlay 在 UEC 提示下方的固定位置以单行红字显示飞船子系统和威胁告警。轻度与重度的闪烁和常亮状态都会显示，UEC 提示消失时告警位置不变。
- 游戏遥测报告角色死亡事件 `GAME_EVENT_TYPE_ACTOR_DEAD` 时，播放一次 `die_voice.mp3`。普通窗口可单独开关“死亡语音”，默认开启，并沿用声音总开关和音量滑块。倒地和重生事件不会触发播报。
- 落地时间按照当前高度和恒定下降速度估算，不考虑地形变化或加速度，不是碰撞预测；没有有效下降速度时显示 `—`。
- 驾驶员在常规飞行中持续减速满 2 秒后，飞行仪表显示预计停止时间（s）和制动距离（m）。减速度由最近 1 秒的速度样本线性回归得到，预测假设该减速度保持不变。Overlay 将这两项放在最下方的绿色横线下面。重新加速、恢复匀速、进入量子航行、离座、速度无效或遥测中断时清除预测。退出量子航行后从新样本开始统计。
- 普通窗口和 Overlay 仅在量子引擎处于 `TRAVELING` 时显示量子目的地和预计抵达时间，缺失值显示 `—`。结束航行后恢复飞行仪表。
- 当前位置来自 `actor.state.location.hierarchy`，按外到内顺序展示；位置可能为空。协议不提供层级类型，不能依据索引确定某项是行星还是卫星。
- 断线、认证失败或遥测数据过期时清除旧数据，避免显示过时读数。认证失败后需要重新输入短语。

## Overlay 注意事项

Overlay 使用独立 Win32 layered window，通过 `UpdateLayeredWindow` 逐像素 alpha 合成：背景透明，仅显示 HUD 内容。窗口跟随游戏所在显示器；找不到游戏、游戏最小化或未处于前台时隐藏，按快捷键仍可返回普通窗口。鼠标点击设计为穿透；全局快捷键不拦截原按键，如果游戏也绑定了相同按键，将同时触发游戏操作。

普通窗口的“Overlay 大小”可在 50%–200% 之间调节，默认 100%（对应原始字体尺寸的 1.1 倍），设置会保存。画面过大时会自动缩小以适应目标显示器。

## 设置文件

高度单位、快捷键、HUD 位置、声音开关和音量及 Overlay 大小保存在可执行文件同目录的 `hud_settings.json`，与通行短语文件分开。首次运行新版本时，如该文件不存在，程序会尝试从旧版用户配置目录迁移设置并创建文件；不会删除旧配置。开发模式使用构建出的可执行文件目录，而非源代码根目录。

可以先退出程序，再使用 UTF-8 文本编辑器修改 JSON，重启后生效。缺少的字段使用默认值；格式错误时程序会提示并使用默认值，不会覆盖损坏的文件。保存失败时请检查目录写入权限。设置示例：

```json
{
	"audio_enabled": true,
	"audio_volume": 1.0,
	"audio_over_g_enabled": true,
	"audio_pull_up_enabled": true,
	"audio_altitude_enabled": true,
	"audio_rwr_enabled": true,
	"audio_death_enabled": true,
	"audio_receipt_enabled": true,
	"altitude_feet": false,
	"pressure_kpa": false,
	"hotkey": 116,
	"combat_hotkey": 117,
	"script_hotkey": 118,
	"script_enabled": true,
	"panel_hotkey": 119,
	"crime_override": 0,
	"hud_position_x": 1.0,
	"hud_position_y": 0.5,
	"overlay_scale_percent": 100
}
```

`audio_enabled` 是兼容旧版的总开关。六个独立音频开关和 `script_enabled` 缺失时均默认开启，`audio_volume` 缺失或无效时默认为 1.0，范围为 0–1。四个快捷键为互不相同的 Windows 虚拟键码，F1–F12 对应 112–123。`crime_override` 为 0 时使用真实等级，1–5 为手动等级。位置为 0–1。Overlay 大小为 50–200 的整数，步长为 10。超出范围或类型不符的值会使用默认值或被限制在有效范围内。不要将通行短语写进此文件。

Flutter 将透明 HUD 离屏绘制后提交给原生窗口，位置设置用于确定画面在显示器上的具体位置。优先使用游戏的窗口化或无边框窗口模式。独占全屏、不同权限级别、反作弊软件、多个显示器和显卡驱动可能影响置顶、透明合成或快捷键；透明、穿透和真实游戏兼容性尚需在目标机器实测，不能保证所有环境生效。

本项目为非官方工具。使用时请遵守 [Star Citizen 开发者条款](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/LICENSE)和游戏规则；本工具不自动执行游戏操作。

## 开源许可证

本项目有权授权的原创代码采用 GNU 通用公共许可证第 3 版（`GPL-3.0-only`）。分发受 GPL 覆盖的程序时，请按许可证条款保留许可声明并提供对应源码。 [许可证全文](LICENSE)

第三方代码、音频和图像素材各自适用原有许可。CIG SDK 和遥测接口的使用遵循其开发者条款。 [第三方到账语音说明](asset/audio/receipt/INTEGRATION.md) · [遥测协议与许可说明](lib/telemetry/PROTOCOL.md)

## 项目架构

项目分为 Flutter 界面和业务层、遥测数据层、Windows 平台层及测试层。数据和窗口控制分别通过以下路径流转：

```text
游戏遥测服务（本机 gRPC）
	→ GrpcTelemetrySession 接收数据
	→ decodeTelemetry 解码 Protobuf，生成 TelemetryFrame
	→ TelemetryService 管理连接、最新数据和过期状态
	→ HudScreen 转换为 HudData
	→ HudPanel 显示飞行仪表或量子航行信息

用户操作 / 全局快捷键
	↔ Dart HudWindowController
	↔ MethodChannel: sc_better_hud/window
	↔ Windows HudWindowController
	→ 独立分层窗口、鼠标穿透、快捷键及显示器定位
```

普通模式中的高度单位、快捷键、声音开关、Overlay 大小和 HUD 百分比位置保存到可执行程序目录的 JSON 文件；旧版 `shared_preferences` 设置仅用于首次迁移。通行短语在连接成功后单独明文保存于可执行程序目录。接收到的遥测数据先经过角色、连接状态和数值有效性检查，再用于显示和告警。Windows 窗口层和 Flutter 界面通过平台通道交换窗口操作、事件、显示器信息和 HUD 透明图像帧。

### 根目录与项目配置

| 文件 | 用途 |
| --- | --- |
| [README.md](README.md) | 项目介绍、使用方法、限制和架构说明。 |
| [pubspec.yaml](pubspec.yaml) | Flutter 项目清单，声明 SDK 版本、依赖、Material 图标及音频资源。 |
| [asset/audio/over-g.wav](asset/audio/over-g.wav)、[asset/audio/altitude.wav](asset/audio/altitude.wav)、[asset/audio/pull-up.wav](asset/audio/pull-up.wav)、[asset/audio/rwr.wav](asset/audio/rwr.wav) | 过载、两级下降高度及来袭导弹声音告警。 |
| [pubspec.lock](pubspec.lock) | 依赖解析后的具体版本锁定文件，由 Dart / Flutter 工具维护。 |
| [analysis_options.yaml](analysis_options.yaml) | Dart 静态分析配置，启用项目使用的 lint 规则。 |
| [.gitignore](.gitignore) | 指定 Git 应忽略的本地文件和生成产物。 |
| [.metadata](.metadata) | Flutter 工具维护的项目元数据，用于项目识别和迁移。 |
| [.flutter-plugins-dependencies](.flutter-plugins-dependencies) | Flutter 工具生成的插件依赖及平台信息，不应手动修改。 |
| [sc_better_hud.iml](sc_better_hud.iml) | IntelliJ / Android Studio 项目模块配置，不参与应用运行逻辑。 |

### Flutter 应用与 HUD

| 文件 | 用途 |
| --- | --- |
| [lib/main.dart](lib/main.dart) | Dart 应用入口，使用 window_manager 设置 Windows 普通窗口最小宽度并启动应用。 |
| [lib/hud/hud_app.dart](lib/hud/hud_app.dart) | 应用入口和主界面，协调遥测连接、窗口模式和设置。 |
| [lib/hud/widgets/](lib/hud/widgets/) | 飞行、个人状态和余额面板，连接卡片、设置、HUD 位置编辑器、通缉警星及共用颜色和卡片样式。 |
| [lib/hud/state/](lib/hud/state/) | HUD 展示数据、有效值检查、飞行指标计算、个人状态采样、UEC 收益和 F7 演示状态。 |
| [lib/hud/audio/](lib/hud/audio/) | 告警、死亡和到账播报的触发与播放控制。 |
| [lib/hud/overlay/](lib/hud/overlay/) | Overlay 离屏绘制、合并刷新及向 Windows 提交图像帧。 |

### 遥测层

| 文件 | 用途 |
| --- | --- |
| [lib/telemetry/telemetry_source.dart](lib/telemetry/telemetry_source.dart) | 定义可替换的遥测会话接口；实际实现通过 gRPC 连接本机游戏服务，并在请求元数据中传递通行短语。 |
| [lib/telemetry/protocol.dart](lib/telemetry/protocol.dart) | 根据目标 SDK 的 Protobuf 字段编号选择性解码遥测帧，提取角色、位置层级、飞行仪表、量子状态及帧序列号。当前不是由官方 `.proto` 生成的类型。 |
| [lib/telemetry/telemetry_frame.dart](lib/telemetry/telemetry_frame.dart) | 定义单帧遥测与位置层级模型，并验证雷达高度。 |
| [lib/telemetry/telemetry_service.dart](lib/telemetry/telemetry_service.dart) | 管理连接和最新帧，通知界面更新；处理认证失败、断线退避重连、序列号冻结、数据过期与资源释放。 |
| [lib/telemetry/passphrase_store.dart](lib/telemetry/passphrase_store.dart) | 从可执行程序目录读取或写入可编辑的通行短语文件。 |
| [lib/telemetry/PROTOCOL.md](lib/telemetry/PROTOCOL.md) | 记录当前目标 SDK 版本、协议字段映射、许可和兼容性注意事项。 |

### Windows 平台通道

| 文件 | 用途 |
| --- | --- |
| [lib/platform/window_controller.dart](lib/platform/window_controller.dart) | Dart 侧窗口控制接口，通过 `MethodChannel` 调用 Windows 实现，提供显示器信息与透明图像帧接口，并接收快捷键、状态和错误事件。 |
| [lib/platform/portable_preferences.dart](lib/platform/portable_preferences.dart) | 读取和保存程序目录中的 JSON 设置，并迁移旧版设置。 |
| [lib/platform/window_controller_test.dart](lib/platform/window_controller_test.dart) | 模拟平台通道的测试，验证初始化、模式和热键参数、事件转发以及释放失败后的重试。该测试位于 `lib/platform`，不是 `test` 目录。 |

### Windows 宿主与构建

| 文件 | 用途 |
| --- | --- |
| [windows/CMakeLists.txt](windows/CMakeLists.txt) | Windows 项目级 CMake 配置，组织 Flutter、插件和应用程序目标。 |
| [windows/.gitignore](windows/.gitignore) | 忽略 Windows 平台生成或临时文件。 |
| [windows/flutter/CMakeLists.txt](windows/flutter/CMakeLists.txt) | Flutter 管理的 Windows 构建配置，连接 Flutter 引擎和 C++ 包装库；不要手动修改。 |
| [windows/flutter/generated_plugin_registrant.h](windows/flutter/generated_plugin_registrant.h) | Flutter 生成的插件注册函数声明；不要手动修改。 |
| [windows/flutter/generated_plugin_registrant.cc](windows/flutter/generated_plugin_registrant.cc) | Flutter 生成的插件注册实现；不要手动修改。 |
| [windows/flutter/generated_plugins.cmake](windows/flutter/generated_plugins.cmake) | Flutter 生成的插件构建清单；不要手动修改。 |
| [windows/runner/CMakeLists.txt](windows/runner/CMakeLists.txt) | 定义 Windows 可执行程序的源文件、Flutter 依赖及 Windows 库链接。添加原生源文件时需要同步更新。 |
| [windows/runner/main.cpp](windows/runner/main.cpp) | Windows 程序入口：初始化运行环境、创建窗口并运行系统消息循环。 |
| [windows/runner/flutter_window.h](windows/runner/flutter_window.h) | 声明承载 Flutter 引擎及原生 HUD 控制器的窗口类。 |
| [windows/runner/flutter_window.cpp](windows/runner/flutter_window.cpp) | 创建 Flutter 视图和 HUD 控制器，注册插件，并将窗口消息转交给对应处理器。 |
| [windows/runner/hud_window_controller.h](windows/runner/hud_window_controller.h) | 声明 Windows HUD 窗口控制器、窗口状态和快捷键处理接口。 |
| [windows/runner/hud_window_controller.cpp](windows/runner/hud_window_controller.cpp) | 实现平台通道、全局低级键盘监听、独立分层 Overlay、逐像素 alpha 合成、鼠标穿透、游戏窗口查找及显示器定位。 |
| [windows/runner/win32_window.h](windows/runner/win32_window.h) | 声明基础 Win32 窗口封装和窗口生命周期接口。 |
| [windows/runner/win32_window.cpp](windows/runner/win32_window.cpp) | 实现窗口创建、系统消息处理、DPI 变化及 Flutter 子窗口尺寸管理。 |
| [windows/runner/utils.h](windows/runner/utils.h) | 声明控制台、命令行参数和字符串编码转换工具函数。 |
| [windows/runner/utils.cpp](windows/runner/utils.cpp) | 实现调试控制台创建、命令行参数读取及 UTF-16 到 UTF-8 的转换。 |
| [windows/runner/resource.h](windows/runner/resource.h) | 定义 Windows 资源脚本使用的资源标识。 |
| [windows/runner/Runner.rc](windows/runner/Runner.rc) | Windows 资源脚本，包含应用图标和版本信息等资源。 |
| [windows/runner/runner.exe.manifest](windows/runner/runner.exe.manifest) | Windows 应用清单，声明 DPI 感知和系统兼容性。 |
| [windows/runner/resources/app_icon.ico](windows/runner/resources/app_icon.ico) | Windows 可执行程序使用的应用图标。 |

### 测试

| 文件 | 用途 |
| --- | --- |
| [test/hud_data_test.dart](test/hud_data_test.dart) | 验证角色过滤、数值有效性、G 值告警、ETA 和格式化等业务规则。 |
| [test/hud_panel_test.dart](test/hud_panel_test.dart) | 验证飞行 / 量子面板、单位和警告状态的组件渲染。 |
| [test/hud_app_test.dart](test/hud_app_test.dart) | 验证主界面连接流程、模式切换、设置持久化、异常处理和布局。 |
| [test/alert_audio_test.dart](test/alert_audio_test.dart) | 验证声音阈值、状态切换、并发、异常和音频资源。 |
| [test/telemetry/telemetry_test.dart](test/telemetry/telemetry_test.dart) | 验证协议解码、模拟 gRPC 连接与认证、断线、超时重连及资源释放。 |

常规测试使用 `flutter test`；位于 `lib/platform` 的平台通道测试可单独使用 `flutter test lib/platform/window_controller_test.dart` 运行。

### 本地生成目录

- `.dart_tool/`：Dart 和 Flutter 工具使用的依赖解析与缓存数据。
- `build/`：编译、测试或运行时生成的构建产物。
- `windows/flutter/ephemeral/`：Flutter Windows 构建所需的临时生成文件。
- `.idea/`：本地 JetBrains IDE 工作区配置。

这些目录会随本机环境、依赖和构建操作变化，一般无需逐个编辑或将其中临时产物作为业务源码维护。
