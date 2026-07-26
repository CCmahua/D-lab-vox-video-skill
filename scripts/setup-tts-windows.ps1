[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$CondaExecutable
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ScriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
$SkillRoot = Split-Path -Parent $ScriptDirectory
$TtsRoot = Join-Path $SkillRoot ".runtime\qwen3-tts"
$TtsPrefix = Join-Path $TtsRoot "env"
$ModelDirectory = Join-Path $TtsRoot "models\Qwen3-TTS-12Hz-0.6B-CustomVoice"
$EnvironmentFile = Join-Path $SkillRoot "environment-tts.yml"
$ChinaCondarc = Join-Path $SkillRoot "condarc-cn.yml"
$OfficialCondarc = Join-Path $SkillRoot "condarc-official.yml"
$PytorchVersion = "2.11.0"
$PytorchChinaMirror = "https://mirrors.aliyun.com/pytorch-wheels"
$PytorchOfficialMirror = "https://download.pytorch.org/whl"
$script:NvidiaInfo = $null

function Fail([string]$Message) {
    throw $Message
}

function Test-TtsEnvironment {
    if (-not (Test-Path -LiteralPath (Join-Path $TtsPrefix "conda-meta") -PathType Container)) {
        return $false
    }
    # qwen_tts may emit an optional SoX warning on stderr even when imports
    # succeed. Read readiness from the process exit code, not warning text.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $null = & $CondaExecutable run -p $TtsPrefix python -c "import qwen_tts, torch, soundfile, modelscope, huggingface_hub" 2>$null
        $status = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    return $status -eq 0
}

function Test-TtsCuda {
    if ($null -eq $script:NvidiaInfo) {
        return $true
    }
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $null = & $CondaExecutable run -p $TtsPrefix python -c "import torch; assert torch.cuda.is_available(), 'CUDA is unavailable'; assert torch.version.cuda; print(torch.cuda.get_device_name(0))" 2>$null
        $status = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    return $status -eq 0
}

function Test-TtsReady {
    return (Test-TtsEnvironment) -and
        (Test-TtsCuda) -and
        (Test-Path -LiteralPath (Join-Path $ModelDirectory "config.json") -PathType Leaf) -and
        ($null -ne (Get-ChildItem -LiteralPath $ModelDirectory -Recurse -Filter "*.safetensors" -File -ErrorAction SilentlyContinue | Select-Object -First 1))
}

function Get-NvidiaInfo {
    $nvidiaSmi = Get-Command "nvidia-smi.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $nvidiaSmi) {
        return $null
    }
    $lines = @(& $nvidiaSmi.Source --query-gpu=name,driver_version,compute_cap --format=csv,noheader,nounits 2>$null)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0) {
        Write-Warning "nvidia-smi exists but GPU information could not be read. TTS will use the CPU build unless CUDA is detected on a later rerun."
        return $null
    }
    $parts = @($lines[0].Split(",") | ForEach-Object { $_.Trim() })
    if ($parts.Count -lt 2) {
        return $null
    }
    return [pscustomobject]@{
        Name = $parts[0]
        Driver = $parts[1]
        ComputeCapability = if ($parts.Count -ge 3) { $parts[2] } else { "unknown" }
    }
}

function Select-PytorchCudaChannel {
    param([Parameter(Mandatory = $true)]$Nvidia)

    try {
        $driver = [version]($Nvidia.Driver -replace "[^0-9.]", "")
    }
    catch {
        Fail "NVIDIA driver version could not be parsed: $($Nvidia.Driver). Update the NVIDIA driver and rerun setup."
    }

    $isBlackwell = $Nvidia.Name -match "(?i)RTX\s*50" -or $Nvidia.ComputeCapability -match "^12(\.|$)"
    if ($isBlackwell -and $driver -lt [version]"570.0") {
        Fail "RTX 50 / Blackwell was detected, but NVIDIA driver $driver is too old. Install a current NVIDIA driver, then rerun setup. Blackwell requires a PyTorch wheel built with CUDA 12.8 or newer."
    }

    # CUDA 13.0 wheels require a newer Windows driver. CUDA 12.8 still supports
    # RTX 50 / Blackwell and is the compatibility fallback for older drivers.
    if ($driver -ge [version]"580.88") {
        return "cu130"
    }
    return "cu128"
}

function Install-CudaPytorch {
    param(
        [Parameter(Mandatory = $true)]$Nvidia,
        [Parameter(Mandatory = $true)][string]$CudaChannel
    )

    $pythonTag = "cp312"
    $platformTag = "win_amd64"
    $encodedBuild = "%2B$CudaChannel"
    $torchWheel = "torch-$PytorchVersion$encodedBuild-$pythonTag-$pythonTag-$platformTag.whl"
    $audioWheel = "torchaudio-$PytorchVersion$encodedBuild-$pythonTag-$pythonTag-$platformTag.whl"
    $chinaUrls = @(
        "$PytorchChinaMirror/$CudaChannel/$torchWheel",
        "$PytorchChinaMirror/$CudaChannel/$audioWheel"
    )

    Write-Host ""
    Write-Host "NVIDIA GPU detected: $($Nvidia.Name)"
    Write-Host "NVIDIA driver: $($Nvidia.Driver); compute capability: $($Nvidia.ComputeCapability)"
    Write-Host "Installing matched CUDA PyTorch packages: torch $PytorchVersion + torchaudio $PytorchVersion ($CudaChannel)"
    Write-Host "Trying the Aliyun PyTorch wheel mirror first..."
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        & $CondaExecutable run -p $TtsPrefix python -m pip install --upgrade --force-reinstall --no-deps @chinaUrls 2>&1 | Out-Host
        $status = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    if ($status -ne 0) {
        Write-Warning "Aliyun CUDA wheel installation failed; retrying through the official PyTorch wheel index."
        $previousPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            & $CondaExecutable run -p $TtsPrefix python -m pip install --upgrade --force-reinstall --no-deps `
                "torch==$PytorchVersion+$CudaChannel" "torchaudio==$PytorchVersion+$CudaChannel" `
                --index-url "$PytorchOfficialMirror/$CudaChannel" 2>&1 | Out-Host
            $status = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousPreference
        }
    }
    if ($status -ne 0) {
        Fail "CUDA PyTorch installation failed. The CPU build was not accepted as a successful NVIDIA setup. Check network access, free disk space, and the NVIDIA driver, then rerun setup."
    }
    if (-not (Test-TtsCuda)) {
        Fail "CUDA PyTorch was installed, but torch.cuda.is_available() is false. Update the NVIDIA driver and rerun setup; the installer will not silently fall back to CPU on an NVIDIA machine."
    }
}

function Confirm-TtsInstall {
    Write-Host ""
    Write-Host "Optional local narration is not installed."
    Write-Host "Component: Qwen3-TTS 0.6B CustomVoice"
    Write-Host "Environment: $TtsPrefix"
    Write-Host "Model files: $ModelDirectory"
    Write-Host "Planned actions:"
    Write-Host "  1. Create a separate project-local Python 3.12 Conda prefix."
    Write-Host "  2. Install qwen-tts and dependencies through TUNA first, official PyPI fallback."
    Write-Host "  3. On Windows with NVIDIA, install matching CUDA PyTorch wheels (Aliyun first, PyTorch official fallback)."
    Write-Host "  4. Download the approximately 2.5 GB model through ModelScope first, Hugging Face fallback."
    Write-Host "  5. Keep the environment, model cache, and generated settings inside this skill's .runtime folder."
    Write-Host "  6. Do not install FlashAttention, change PATH, or write system/user environment variables."
    Write-Warning "Reserve at least 10 GB free disk space. CUDA wheels are large. Without an NVIDIA GPU, Windows uses a clearly reported CPU fallback."

    if ([Console]::IsInputRedirected -or -not [Environment]::UserInteractive) {
        Write-Host "TTS was skipped because interactive confirmation is unavailable."
        return $false
    }
    $reply = Read-Host "Install optional local Qwen3-TTS narration now? [y/N]"
    return $reply -match "^(?i:y|yes)$"
}

function Invoke-CondaSource(
    [ValidateSet("China", "Official")][string]$Source,
    [string[]]$Arguments
) {
    if ($Source -eq "China") {
        $condarc = $ChinaCondarc
        $pipIndex = "https://pypi.tuna.tsinghua.edu.cn/simple"
    }
    else {
        $condarc = $OfficialCondarc
        $pipIndex = "https://pypi.org/simple"
    }
    $oldCondarc = $env:CONDARC
    $oldPipIndex = $env:PIP_INDEX_URL
    $oldPipExtra = $env:PIP_EXTRA_INDEX_URL
    $oldPipConfig = $env:PIP_CONFIG_FILE
    try {
        $env:CONDARC = $condarc
        $env:PIP_INDEX_URL = $pipIndex
        $env:PIP_EXTRA_INDEX_URL = ""
        $env:PIP_CONFIG_FILE = "NUL"
        & $CondaExecutable @Arguments 2>&1 | Out-Host
        return $LASTEXITCODE
    }
    finally {
        if ($null -eq $oldCondarc) { Remove-Item Env:CONDARC -ErrorAction SilentlyContinue } else { $env:CONDARC = $oldCondarc }
        if ($null -eq $oldPipIndex) { Remove-Item Env:PIP_INDEX_URL -ErrorAction SilentlyContinue } else { $env:PIP_INDEX_URL = $oldPipIndex }
        if ($null -eq $oldPipExtra) { Remove-Item Env:PIP_EXTRA_INDEX_URL -ErrorAction SilentlyContinue } else { $env:PIP_EXTRA_INDEX_URL = $oldPipExtra }
        if ($null -eq $oldPipConfig) { Remove-Item Env:PIP_CONFIG_FILE -ErrorAction SilentlyContinue } else { $env:PIP_CONFIG_FILE = $oldPipConfig }
    }
}

try {
    if ($env:OS -ne "Windows_NT") {
        Fail "Optional TTS setup supports Windows 10/11 x64 only."
    }
    $Architecture = if ($env:PROCESSOR_ARCHITEW6432) {
        $env:PROCESSOR_ARCHITEW6432
    }
    else {
        $env:PROCESSOR_ARCHITECTURE
    }
    if ($Architecture -notmatch "^(?i:AMD64|x86_64)$") {
        Fail "Unsupported Windows architecture for optional TTS: $Architecture."
    }
    if (-not (Test-Path -LiteralPath $CondaExecutable -PathType Leaf)) {
        Fail "Conda executable was not found: $CondaExecutable"
    }
    $null = & $CondaExecutable --version 2>&1
    if ($LASTEXITCODE -ne 0) {
        Fail "Conda executable is not usable: $CondaExecutable"
    }
    $script:NvidiaInfo = Get-NvidiaInfo

    if (Test-TtsReady) {
        Write-Host "Optional Qwen3-TTS is already ready at $TtsRoot."
        if ($null -ne $script:NvidiaInfo) {
            & $CondaExecutable run -p $TtsPrefix python -c "import torch; print('CUDA PyTorch:', torch.__version__); print('CUDA runtime:', torch.version.cuda); print('GPU:', torch.cuda.get_device_name(0))"
        }
        exit 0
    }
    if (-not (Confirm-TtsInstall)) {
        Write-Host "Optional Qwen3-TTS installation skipped. Video generation remains available without narration."
        exit 0
    }
    if (-not (Test-Path -LiteralPath $EnvironmentFile -PathType Leaf)) {
        Fail "Missing TTS environment definition: $EnvironmentFile"
    }
    if ((Test-Path -LiteralPath $TtsPrefix) -and
        -not (Test-Path -LiteralPath (Join-Path $TtsPrefix "conda-meta") -PathType Container)) {
        Fail "$TtsPrefix exists but is not a valid Conda environment. It was not overwritten."
    }

    New-Item -ItemType Directory -Path $TtsRoot -Force | Out-Null
    $action = if (Test-Path -LiteralPath (Join-Path $TtsPrefix "conda-meta") -PathType Container) { "update" } else { "create" }
    $arguments = if ($action -eq "update") {
        @("env", "update", "--prefix", $TtsPrefix, "-f", $EnvironmentFile)
    }
    else {
        @("env", "create", "--prefix", $TtsPrefix, "-f", $EnvironmentFile)
    }

    Write-Host "Installing the isolated TTS environment through TUNA..."
    $status = Invoke-CondaSource "China" $arguments
    if ($status -ne 0) {
        Write-Warning "TUNA installation failed; retrying through official sources."
        $fallback = if (Test-Path -LiteralPath (Join-Path $TtsPrefix "conda-meta") -PathType Container) {
            @("env", "update", "--prefix", $TtsPrefix, "-f", $EnvironmentFile)
        }
        else {
            @("env", "create", "--prefix", $TtsPrefix, "-f", $EnvironmentFile)
        }
        $status = Invoke-CondaSource "Official" $fallback
    }
    if ($status -ne 0 -or -not (Test-TtsEnvironment)) {
        Fail "The optional Qwen3-TTS environment could not be installed. The base video environment was not changed."
    }
    if ($null -ne $script:NvidiaInfo) {
        $cudaChannel = Select-PytorchCudaChannel -Nvidia $script:NvidiaInfo
        Install-CudaPytorch -Nvidia $script:NvidiaInfo -CudaChannel $cudaChannel
    }
    else {
        Write-Warning "No usable NVIDIA GPU was detected. Qwen3-TTS will keep the CPU PyTorch build and may be slow."
    }

    & $CondaExecutable run -p $TtsPrefix python (Join-Path $ScriptDirectory "download_qwen_model.py") --output $ModelDirectory --source auto
    if ($LASTEXITCODE -ne 0 -or -not (Test-TtsReady)) {
        Fail "Qwen3-TTS dependencies were installed, but the local model download or validation failed. Rerun setup to resume."
    }
    Write-Host "Optional Qwen3-TTS is ready."
    if ($null -ne $script:NvidiaInfo) {
        & $CondaExecutable run -p $TtsPrefix python -c "import torch; print('PyTorch:', torch.__version__); print('CUDA runtime:', torch.version.cuda); print('GPU:', torch.cuda.get_device_name(0)); print('Compute capability:', '.'.join(map(str, torch.cuda.get_device_capability(0))))"
    }
    Write-Host "No system Python, PATH, registry, PowerShell profile, or global environment variable was changed."
    exit 0
}
catch {
    [Console]::Error.WriteLine("ERROR: Optional Qwen3-TTS setup stopped safely: " + $_.Exception.Message)
    exit 1
}
