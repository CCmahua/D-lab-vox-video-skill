# 跨平台安装与可选 Qwen3-TTS

## 目录

- 基础环境
- macOS
- Windows
- 中国大陆镜像
- 可选本地配音
- 验证与卸载

## 基础环境

不要求用户预装 Python、FFmpeg 或 Miniconda，也不要求 `conda activate`。使用根目录 `environment.yml` 创建或更新命名环境 `d-lab-vox-video`。依次检查：

1. 当前命令中的 `conda`
2. 用户目录 `miniconda3`
3. 用户目录 `anaconda3`

只有完全找不到 Conda 时才安装 Miniconda。任何外部下载、环境创建或更新前，显示路径、下载来源和操作内容，并取得用户确认。已有环境先验证 Python、google-genai、httpx/SOCKS、ffmpeg、ffprobe，缺什么才原地更新，不删除或重建。

## macOS

从 skill 根目录运行：

```bash
bash "scripts/setup-macos.sh"
```

- `arm64`：选择 Apple Silicon 安装器
- `x86_64`：选择仍可获得的 Intel 安装器，并提示后续支持可能受限
- 其他架构：不猜安装命令，安全退出

没有 Conda 时静默安装到 `$HOME/miniconda3`。不使用 `sudo`，不运行 `conda init`，不修改 PATH 或 shell profile。

## Windows

从 skill 根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File ".\scripts\setup-windows.ps1"
```

只支持 Windows 10/11 x64。没有 Conda 时安装到 `$env:USERPROFILE\miniconda3`，使用当前用户静默参数 `RegisterPython=0`、`AddToPath=0`，不要求管理员权限。

路径示例只是示例；skill 可位于任意磁盘。始终从实际 skill 根目录运行相对命令。

## 中国大陆镜像

按以下顺序尝试：

1. Miniconda：清华 TUNA，失败后回退官方 Anaconda
2. Conda/conda-forge：`condarc-cn.yml`，失败后回退 `condarc-official.yml`
3. PyPI：TUNA，失败后回退官方 PyPI
4. Qwen 模型：ModelScope，失败后回退 Hugging Face

所有镜像变量只在 setup 子进程中有效。不写用户 `.condarc`、`pip.ini` 或全局 pip 配置。镜像不代理 Gemini API，也不安装 VPN。

## 可选本地配音

基础环境完成后，setup 单独询问是否安装 Qwen3-TTS。用户拒绝或无法交互确认时，跳过配音组件；视频功能继续可用。

确认安装后使用：

- 环境：`<skill>/.runtime/qwen3-tts/env`
- 模型：`<skill>/.runtime/qwen3-tts/models/Qwen3-TTS-12Hz-0.6B-CustomVoice`
- Python：3.12
- 包定义：`environment-tts.yml`
- 默认模型：0.6B CustomVoice，约 2.5 GB

环境和模型都位于 skill 内部，使用 `conda run -p <prefix>`，不激活、不注册系统 Python、不修改 PATH、不写全局变量。`.runtime/` 必须保持在 `.gitignore`。

安装前提示至少预留 10 GB 空间。默认不安装 FlashAttention。运行脚本自动选择 CUDA、Apple MPS 或 CPU。

Windows 会先用 `nvidia-smi` 检测 NVIDIA GPU、驱动和 compute capability：

- 检测到 NVIDIA：安装版本匹配的 `torch==2.11.0` 与 `torchaudio==2.11.0` CUDA wheel，并强制验证 `torch.cuda.is_available()` 和实际 GPU 名称；验证失败即报错，不静默退回 CPU。
- 驱动 `>= 580.88`：使用 CUDA 13.0 wheel。
- 较旧驱动：使用 CUDA 12.8 wheel；该构建支持 RTX 50 / Blackwell。若 RTX 50 驱动过旧，先提示更新驱动并安全退出。
- 未检测到 NVIDIA：明确提示使用 CPU PyTorch，功能可用但速度可能很慢。

CUDA wheel 优先从阿里云 PyTorch wheel 镜像下载，失败后回退 `download.pytorch.org` 官方源；镜像地址仅用于本次 pip 命令，不写入 `pip.ini` 或全局配置。PyTorch wheel 自带运行时，不要求用户预先安装 CUDA Toolkit。macOS 继续由 PyTorch 自动使用 Apple MPS（可用时）或 CPU。

## 验证与卸载

基础检查：

```text
<CONDA> run -n d-lab-vox-video python <skill>/scripts/check_setup.py --conda <CONDA>
```

检查器把 Qwen3-TTS 视为可选项：未安装不会导致基础检查失败；存在半成品或损坏环境时提示重新运行 setup。

只删除基础视频环境：

```text
<CONDA> env remove -n d-lab-vox-video -y
```

Qwen3-TTS 是项目内前缀环境，删除 `<skill>/.runtime/qwen3-tts` 即可移除。不要自动删除 Miniconda，因为它可能包含其他环境。

若要彻底清除本 skill：

1. 删除 `d-lab-vox-video` 命名环境
2. 删除整个 skill 目录（同时删除 `.env`、Qwen 环境和模型）
3. 按需删除用户自行创建的作品目录
