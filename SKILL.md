---
name: d-lab-vox-video-skill
description: 将约 5 秒口播文稿、观点句或抽象概念做成高级 editorial halftone paper-collage / 半调纸拼贴 B-roll。用户说“D-Lab Vox Video”“D-Lab 视频 skill”“collage b-roll”“纸拼贴 b-roll”“半调拼贴”“拼贴风格配画面”或“用这段文稿做拼贴动画”时，必须使用此 skill。强制采用三阶段审批：先只提画面方案，用户确认后才生成彩色拼贴静帧，静帧再次确认后才默认调用 Gemini Omni Flash。生成后自动估算 token/美元费用、整理有声与无声交付目录；只有安装时用户明确选择可选 Qwen3-TTS，才生成本地配音。默认视频模型固定为 gemini-omni-flash-preview，只有用户明确指定其他模型时才切换。
---

# D-Lab Vox Video

把一句约 5 秒口播压成一个 sharp visual idea，再做成高级编辑风纸拼贴组装动画。

严格执行：

1. Gate 1：只设计视觉隐喻，等待确认
2. Gate 2：只生成最终静帧，等待确认
3. Gate 3：生成视频、QA、费用报告；可选生成配音
4. 整理 `with-audio`、`without-audio`，启用配音时再整理 `audio`

不要跳过两个确认闸门。不要因配音或整理失败重跑已经成功的付费视频。

## 环境入口

支持 macOS arm64、macOS x86_64、Windows 10/11 x64。基础视频依赖位于独立 `d-lab-vox-video` Conda 环境；项目密钥位于 skill 根目录 `.env`。不依赖系统 Python、系统 FFmpeg、环境激活或系统级密钥。

首次使用时读取 [references/setup.md](references/setup.md)，并运行对应 setup：

```text
macOS:  bash "scripts/setup-macos.sh"
Windows: powershell -ExecutionPolicy Bypass -File ".\scripts\setup-windows.ps1"
```

setup 必须先完成基础视频环境，再单独询问是否安装可选 Qwen3-TTS。用户选择“不安装”时，保持纯视频流程，不下载 TTS 包或模型。用户选择安装时，把 Python 3.12 环境和模型全部放在 `<skill>/.runtime/qwen3-tts`，不修改 PATH、注册表、shell profile 或全局环境变量。Windows 检测到 NVIDIA 时必须安装并验证 CUDA PyTorch；RTX 50 / Blackwell 使用 CUDA 12.8 或更新构建，不得把 CPU 版误报为成功。

每次进入 Gate 1 前运行：

```text
<CONDA> run -n d-lab-vox-video python <skill>/scripts/check_setup.py --conda <CONDA>
```

未安装 Qwen3-TTS 不算基础检查失败。环境或 API key 失败时先修复，不开始 Gate 1。

## Gate 1：隐喻确认

收到文稿后，只输出每条的：

- 核心意思
- 情绪
- 一句话视觉命题
- 3–6 个关键物件
- 建议底色与局部点色
- 组装顺序

不要生成图片、视频、音频，不调用付费模型。输出后明确停下，等待“可以”“通过”“全部通过”或逐条修改意见。批量时只让已确认条目进入 Gate 2。

示例：

```text
1. 核心意思：经验每次都在重复消耗
   视觉隐喻：剪辑师围着巨大的胶片时钟逐帧裁切，走完一圈却只得到一小段成片
   关键物件：胶片时钟、剪辑师、剪刀、短胶片
   色彩：焦橙底，奶油白与浅青点色
   组装顺序：时钟 → 人物与剪刀 → 胶片 → 最终短输出
```

## Gate 2：静帧确认

隐喻确认后，写 `visual-spec.json` 和 imagegen prompt，再用 Codex `imagegen` 生成静帧。

### 视觉签名

- 平坦强色场，可按语意使用焦橙、芥末黄、墨绿、深紫、青绿等
- 黑白 halftone photographic cut-outs 为主体
- 彩色 cardstock 只服务信息层级
- 清晰裁切边、暖奶油色 keyline、柔和纸张阴影、细纸纤维
- 9:16 锁定海报构图，主体集中在中间 70%
- 只保留 3–6 个清晰大组，留出足够空色场
- 无文字、假字、数字、logo、水印、UI、字幕、光泽 3D

### Visual spec

```json
{
  "script_meaning": "",
  "visual_metaphor": "",
  "style_signature": "flat bold color field, black-and-white halftone cut-outs, selective colored cardstock, cream keylines, paper shadows",
  "aspect_ratio": "9:16",
  "color_field": {
    "background_hex": "",
    "accent_colors": []
  },
  "elements": [
    {
      "what": "",
      "role": "",
      "motion": "",
      "placement": ""
    }
  ],
  "motion_plan": "structure first, subject or cards second, action and result last",
  "avoid": "typography, readable letters, numerals, logos, watermark, UI, subtitles, glossy 3D"
}
```

### Imagegen prompt

```text
Use case: ads-marketing
Asset type: final still frame for a 9:16 image-to-video B-roll clip
Primary request: Create a finished editorial paper-collage image expressing [视觉命题].
Scene/backdrop: perfectly flat [颜色] paper field [hex] with subtle uncoated paper fiber.
Style/medium: premium editorial stop-motion paper collage; black-and-white halftone photographic cut-outs with selective [点色] cardstock.
Composition/framing: locked vertical poster; central subject within the middle 70 percent; generous negative space; 3–6 separable paper groups.
Materials/textures: crisp cut edges, warm-cream keylines, soft physical shadows.
Avoid: no typography, letters, numerals, logos, watermark, UI, subtitles, glossy 3D, photoreal environment, clutter.
```

生成原图和带编号 contact sheet。检查隐喻、主体、假字、空色场、元素数量和批次一致性。把结论写进 `gate2-qa.md`，展示后停下等待 Gate 2 确认。重生时使用递增文件名，不覆盖旧 contact sheet。

## Gate 3：视频、费用与可选配音

静帧确认后，默认使用 `gemini-omni-flash-preview`。不要询问模型，不要自动切 Veo。读取并严格执行 [references/video-audio-delivery.md](references/video-audio-delivery.md)。

### 首尾帧

使用 `conda run -n d-lab-vox-video ffmpeg` 把确认静帧裁成 1080×1920 尾帧，并用相同背景色生成纯色空首帧。不要调用系统 FFmpeg。

### 动画要求

使用锁定机位、逐件 slide in / snap into place：

```text
基础结构 → 人物或卡片 → 连接件 → 动作 → 最终结果
```

明确 Image 1 是空首帧，Image 2 是确认过的精确尾帧。保持色场、纸纹、halftone、keyline、裁切边和柔和阴影。禁止切镜、移动镜头、zoom、morph、新物件、文字、logo、UI 和声音。

### 批量生成与费用

为每个 `omni-jobs.json` job 添加稳定 `id`，然后运行：

```text
<CONDA> run -n d-lab-vox-video python <skill>/scripts/run_with_local_env.py --batch <project>/omni-jobs.json --concurrency 3 --cost-report <project>/cost-estimate.json
```

必须交付 `cost-estimate.json` 和 `cost-estimate.md`。优先使用 API usage；API 未返回输出 token 时按实际/请求时长 × 5,792 token/秒估算。输入 token 未返回时明确说明输入费用未计入。不得把估算称为 Google 账单。

只统计 Gemini Omni Flash 视频请求；不要把 Codex imagegen、本地 TTS、电费或网络成本混进报告。

### 可选配音

只有自检确认 Qwen3-TTS 已安装时，才根据每条原文创建 `tts-jobs.json`，再运行项目内前缀环境：

```text
<CONDA> run -p <skill>/.runtime/qwen3-tts/env python <skill>/scripts/generate_tts.py --batch <project>/tts-jobs.json --output-dir <project>/deliverables/audio
```

默认使用本地 0.6B CustomVoice、Chinese、Vivian。若没有安装、用户曾选择跳过或当前硬件失败，明确说明并继续无声交付，不临时下载，不重跑视频。

### 整理交付

始终运行：

```text
<CONDA> run -n d-lab-vox-video python <skill>/scripts/organize_outputs.py --project <project> --video-jobs <project>/omni-jobs.json
```

若生成了 TTS，增加：

```text
--tts-results <project>/deliverables/audio/tts-results.json
```

最终结构：

```text
<project>/
├── cost-estimate.json
├── cost-estimate.md
├── gate2-qa.md
├── gate3-qa.md
├── omni-jobs.json
├── tts-jobs.json                 # 仅启用 TTS
├── deliverables/
│   ├── with-audio/               # 有配音的最终 MP4
│   ├── without-audio/            # 强制零音轨的最终 MP4
│   ├── audio/                    # 仅启用 TTS：WAV + tts-results.json
│   └── delivery-manifest.json
└── 01-概念名/
    ├── frames/
    └── omni/run-v01/
```

## QA

逐条检查：

- 首帧接近纯色空场，中段有逐件组装，尾帧接近确认静帧
- 无切镜、zoom、3D 漂移、假字、logo、水印或 UI
- 视频为 720×1280、24fps、约 5 秒
- `without-audio` 没有音轨
- `with-audio` 同时包含视频流与音频流
- WAV 与视频使用相同稳定 `id`
- 费用报告含 token、美元估算、价格日期和免责声明

生成逐秒 contact sheet、首帧总览、尾帧对照，并把逐条结论写入 `gate3-qa.md`。轻微姿态漂移不影响隐喻时可带瑕疵通过；只重跑失败条目。

## 卸载

只删除基础视频环境：

```text
<CONDA> env remove -n d-lab-vox-video -y
```

可选 TTS 全部位于 `<skill>/.runtime/qwen3-tts`。删除整个 skill 目录时，`.env`、TTS 环境和模型一起删除。不要自动删除 Miniconda。若用户要彻底清理，再提醒删除对应作品目录。

## 默认交付

交付：

- `deliverables/without-audio/` 全部无声 MP4
- 启用 TTS 时交付 `deliverables/with-audio/` 和 `deliverables/audio/`
- `delivery-manifest.json`
- `cost-estimate.md` 和 `cost-estimate.json`
- contact sheet、首帧总览、尾帧对照、`gate3-qa.md`
- 每条文稿到视觉隐喻的一句话说明

旧 `scripts/generate_veo_first_last.py` 只做兼容。只有用户明确要求 Veo 时才使用。
