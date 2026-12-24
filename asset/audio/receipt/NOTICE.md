# 语音素材来源与许可说明

本项目的 `assets/alipay/` 包含 18 个单声道 24 kHz、16 位 PCM WAV 片段，全部用于
“支付宝到账 + 金额”的本地拼接播报。

## 来源

1. **dsh-cost-voice 1.2.0**（MIT）
   - 仓库：https://github.com/gongfpp/dsh-cost-voice
   - 包：`dsh-cost-voice@1.2.0`
   - 使用的素材：`assets/voices/alipay-zh/` 里的数字、十/百/千/万、点、
     `prefix-account`，以及上游 XVoice 的 `亿` 片段。
   - 该项目注明其支付宝播报片段来自
     [Reathin/XVoice](https://github.com/Reathin/XVoice)，仅供娱乐。
   - MIT 许可全文见 `assets/alipay/LICENSE-dsh-cost-voice.txt`。

2. **XVoice**
   - 仓库：https://github.com/Reathin/XVoice
   - 上游：https://github.com/Rairmmd/XVoice
   - 用于补齐 `亿` 的发音片段（`tts_ten_million.mp3`）。原项目 README
     写明“仅供娱乐和装X”。

## 本项目的处理

- `d0.wav` ~ `d9.wav`、`u10.wav`、`u100.wav`、`u1000.wav`、`u10000.wav`、
  `dian.wav`、`yuan.wav`：从上述 MP3 解码后的统一响度 WAV 片段。
- `prefix_daozhang.wav`：`prefix-account.mp3` 的完整片段（原生提示音 +
  “支付宝到账”），统一响度后使用。
- `u100000000.wav`：XVoice 的 `tts_ten_million.mp3`，裁剪静音、统一响度后
  从 44.1 kHz 重采样到 24 kHz。
- 本项目没有使用“支付宝收款”片段；句尾使用 `yuan.wav` 读出“元”。

## 使用范围

这些语音素材的声音和措辞可能涉及第三方权益。本项目仅用于个人学习、演示和娱乐，
不代表支付宝官方，也不是支付宝官方 SDK 或产品。若要公开分发、商业使用或用于
实际收款提示，请先取得相关素材权利人的许可，并遵守当地法律法规。
