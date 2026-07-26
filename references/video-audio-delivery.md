# 视频费用、配音与交付整理

## 目录

- Omni 费用估算
- 视频批量生成
- 可选 Qwen3-TTS
- 有声与无声交付目录
- QA 与失败处理

## Omni 费用估算

价格快照位于根目录 `pricing.json`。截至 2026-07-26，Google 官方标准付费层对 `gemini-omni-flash-preview` 的公开价格为：

- 输入：$1.50 / 1,000,000 token
- 视频输出：$17.50 / 1,000,000 token
- 720p 视频输出：5,792 token / 秒
- 有效视频输出价格：约 $0.10 / 秒

官方价格页：<https://ai.google.dev/gemini-api/docs/pricing>

`generate_video.py` 优先读取 Interactions API 返回的 `interaction.usage`。若 API 没有返回视频输出 token，则用实际视频时长（ffprobe）或请求时长乘以 5,792 估算。API 没有返回输入 token 时，报告必须明确注明“输入费用未计入”，不得把输出费用冒充完整账单。

每次成功生成后自动写：

- `cost-estimate.json`：机器可读明细
- `cost-estimate.md`：逐条 token、费用和批次合计

报告是估算，不是账单；Google 实际账单与最新价格优先。预览模型价格变化时，先更新 `pricing.json` 的日期、费率和来源。

报告只覆盖本脚本发起的 Gemini Omni Flash 视频请求。Codex `imagegen`、网络流量、电费和本地 Qwen3-TTS 计算成本不计入。

## 视频批量生成

每个 `omni-jobs.json` job 推荐同时包含稳定的 `id`：

```json
{
  "id": "01-经验消耗",
  "prompt": "<Omni prompt>",
  "image": [
    "<item>/frames/first-frame.png",
    "<item>/frames/last-frame.png"
  ],
  "output": "<item>/omni/run-v01/final-5s.mp4",
  "aspect_ratio": "9:16",
  "duration": 5
}
```

执行：

```text
<CONDA> run -n d-lab-vox-video python <skill>/scripts/run_with_local_env.py --batch <project>/omni-jobs.json --concurrency 3 --cost-report <project>/cost-estimate.json
```

默认模型仍是 `gemini-omni-flash-preview`。只有用户明确指定其他模型才覆盖。

## 可选 Qwen3-TTS

只有 setup 时用户确认安装且 `check_setup.py` 报告 Qwen3-TTS 可用，才生成配音。否则跳过整个音频步骤，不临时下载包或模型。

创建 `<project>/tts-jobs.json`：

```json
[
  {
    "id": "01-经验消耗",
    "text": "每次重复劳动，都在消耗本可以沉淀下来的经验。",
    "language": "Chinese",
    "speaker": "Vivian",
    "instruct": "",
    "video": "<item>/omni/run-v01/final-5s.mp4"
  }
]
```

默认使用 0.6B CustomVoice 与中文声线 `Vivian`。用户可在 manifest 中切换 `Serena`、`Uncle_Fu`、`Dylan`、`Eric` 等官方声线。0.6B CustomVoice 不保证执行风格指令；需要强指令控制时必须明确告知用户 1.7B 模型更大且未由默认安装器下载。

执行：

```text
<CONDA> run -p <skill>/.runtime/qwen3-tts/env python <skill>/scripts/generate_tts.py --batch <project>/tts-jobs.json --output-dir <project>/deliverables/audio
```

脚本只加载项目内模型，不允许运行时偷偷从网络补模型。结果写入 `deliverables/audio/tts-results.json`。

## 有声与无声交付目录

无论是否启用 TTS，最终执行：

```text
<CONDA> run -n d-lab-vox-video python <skill>/scripts/organize_outputs.py --project <project> --video-jobs <project>/omni-jobs.json
```

启用 TTS 时增加：

```text
--tts-results <project>/deliverables/audio/tts-results.json
```

生成：

```text
<project>/deliverables/
├── with-audio/          # 成功配音并封装 AAC 的最终 MP4
├── without-audio/       # 强制移除音轨的最终 MP4
├── audio/               # 启用 TTS 时的逐条 WAV 与 tts-results.json
└── delivery-manifest.json
```

`with-audio` 使用无声视频作为画面，WAV 转 AAC；音频短于画面时补静音，长于画面时截到视频长度。不得覆盖条目原始 `omni/run-v01/final-5s.mp4`。

## QA 与失败处理

- 费用报告必须包含成功条目数、token、已知费用、价格日期和“估算”声明。
- 无声目录里的文件必须没有音轨。
- 有声目录里的文件必须同时包含视频流和音频流。
- `audio` 中 WAV 名称要与视频稳定 `id` 一致。
- 单条 TTS 失败时保留其他成功 WAV，并在 `tts-results.json` 标记失败。
- TTS 失败不得触发付费视频重跑。
- 整理失败不得删除原始视频或音频。
