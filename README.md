# D-lab-vox-video-skill

一个根据文案生成短篇拼贴风格vox的视频制作工作流。

它可以把一段口播或文字整理成完整的视频生产流程：

- 根据文案生成画面方案
- 正式渲染前确认视觉风格
- 生成竖屏vox视频
- 可选生成本地配音
- 整理成片与交付文件
- 统计生成用量并估算费用

## 功能

- **文案转分镜**
  - 分析口播内容，并给出场景、物件、配色和动作建议。
- **风格预览**
  - 生成正式视频前先确认画面方向。
  - 避免因风格不合适而浪费 API 调用。
- **拼贴风格视频生成**
  - 生成 editorial paper collage 风格动画。
  - 默认输出：
    - 9:16 竖屏视频
    - 720×1280 分辨率
    - 24fps
- **可选本地配音**
  - 支持使用 Qwen3-TTS 在本地生成语音。
  - Windows 检测到 NVIDIA 时自动安装 CUDA 版 PyTorch，支持 RTX 50 / Blackwell；无 NVIDIA 时才明确回退 CPU。
  - 可分别输出有声和无声视频。
- **项目整理**
  - 自动整理：
    - 生成的视频
    - 音频文件
    - QA 检查报告
    - 交付清单
    - 费用估算
- **环境管理**
  - 支持 macOS 和 Windows。
  - 使用独立 Conda 环境。
  - 不修改系统 Python，也不永久修改系统级环境配置。

## 工作流程

```text
文案
  ↓
画面规划
  ↓
风格预览
  ↓
视频生成
  ↓
质量检查
  ↓
整理交付
```

## 支持平台

| 平台 | 状态 |
| --- | --- |
| macOS Apple Silicon | 支持 |
| macOS Intel | 支持 |
| Windows 10/11 x64 | 支持 |

## 安装

把仓库克隆到 Codex skills 目录。

### macOS

```bash
git clone https://github.com/CCmahua/D-lab-vox-video-skill.git "$HOME/.codex/skills/d-lab-vox-video-skill"
cd "$HOME/.codex/skills/d-lab-vox-video-skill"
bash scripts/setup-macos.sh
```

### Windows

```powershell
git clone https://github.com/CCmahua/D-lab-vox-video-skill.git "$env:USERPROFILE\.codex\skills\d-lab-vox-video-skill"
Set-Location "$env:USERPROFILE\.codex\skills\d-lab-vox-video-skill"
powershell -ExecutionPolicy Bypass -File ".\scripts\setup-windows.ps1"
```

安装脚本会自动检查 Conda 和项目依赖。找不到 Conda 时，会先征得用户确认，再安装 Miniconda。

Qwen3-TTS 是可选功能。安装过程中会单独询问是否需要安装；选择跳过不会影响无声视频生成功能。Windows NVIDIA 用户会安装匹配的 CUDA PyTorch（新驱动优先 CUDA 13.0，兼容路径使用 CUDA 12.8）；RTX 50 系需要 CUDA 12.8 或更新构建。

中国大陆网络会优先使用国内镜像，并在失败时回退官方源。镜像配置只对安装过程生效，不会修改用户的全局 Conda 或 pip 配置。

## 配置

配置 Gemini API key：

### macOS

```bash
bash scripts/configure-api-key.sh
```

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File ".\scripts\configure-api-key.ps1"
```

API key 只保存在当前项目的 `.env` 文件中，不会提交到代码仓库，也不需要写入系统全局环境变量。

## 使用

安装完成后，在 Codex 中输入：

```text
根据下面的文案生成一条拼贴风格 B-roll：
“在这里填写你的口播文案”
```

工作流会依次完成：

1. 画面规划
2. 风格确认
3. 视频生成
4. 成品整理

## 输出

生成项目包含：

```text
project/
├── deliverables/
│   ├── with-audio/          # 启用配音时生成
│   ├── without-audio/
│   ├── audio/               # 启用配音时生成
│   └── delivery-manifest.json
├── cost-estimate.json
├── cost-estimate.md
├── gate2-qa.md
└── gate3-qa.md
```

## 卸载

只删除本项目的 Conda 环境：

```text
<CONDA> env remove -n d-lab-vox-video -y
```

然后删除 skill 目录即可同时移除项目内 `.env`、可选 Qwen3-TTS 环境和本地模型。不要自动删除 Miniconda，因为它可能被其他 Conda 环境共用。

## 许可

本项目使用 MIT License 发布。

## 致谢

感谢原始项目 [gbro-collage-broll](https://github.com/pyang5166/gbro-collage-broll) 为拼贴视频工作流提供基础。

D-Lab 在此基础上增加了跨平台环境安装、国内镜像、本地密钥管理、费用估算、可选 Qwen3-TTS 配音和交付文件整理等功能。
