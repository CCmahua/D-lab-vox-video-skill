[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$EnvironmentName = "d-lab-vox-video"
$ScriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
$SkillRoot = Split-Path -Parent $ScriptDirectory
$EnvironmentFile = Join-Path $SkillRoot "environment.yml"
$ChinaCondarc = Join-Path $SkillRoot "condarc-cn.yml"
$OfficialCondarc = Join-Path $SkillRoot "condarc-official.yml"
$ChinaPipIndex = "https://pypi.tuna.tsinghua.edu.cn/simple"
$OfficialPipIndex = "https://pypi.org/simple"
$MinicondaPrefix = Join-Path $env:USERPROFILE "miniconda3"
$InstallerName = "Miniconda3-py311_26.5.3-1-Windows-x86_64.exe"
$ChinaInstallerUrl = "https://mirrors.tuna.tsinghua.edu.cn/anaconda/miniconda/$InstallerName"
$OfficialInstallerUrl = "https://repo.anaconda.com/miniconda/$InstallerName"
$InstallerSha256 = "1b19bc888b60099ae3352d7dad0c680726657f1990262a3adc9585eb5fc2bd3d"
$InstallerPath = $null
$InstalledMiniconda = $false
$ExternalChangesConfirmed = $false
$DownloadSourceUsed = ""
$DependencySourceUsed = ""

function Fail([string]$Message) {
    throw $Message
}

function Test-CondaExecutable([string]$Candidate) {
    if ([string]::IsNullOrWhiteSpace($Candidate) -or -not (Test-Path -LiteralPath $Candidate -PathType Leaf)) {
        return $false
    }
    try {
        $null = & $Candidate --version 2>&1
        return $LASTEXITCODE -eq 0
    }
    catch {
        return $false
    }
}

function Get-CondaFromBase([string]$BasePath) {
    if ([string]::IsNullOrWhiteSpace($BasePath)) {
        return $null
    }
    $candidate = Join-Path $BasePath "Scripts\conda.exe"
    if (Test-CondaExecutable $candidate) {
        return (Resolve-Path -LiteralPath $candidate).Path
    }
    return $null
}

function Find-Conda {
    $command = Get-Command conda -ErrorAction SilentlyContinue
    if ($null -ne $command) {
        $pathProperty = $command.PSObject.Properties["Path"]
        if ($null -ne $pathProperty -and $pathProperty.Value) {
            $path = [string]$pathProperty.Value
            if ($path.EndsWith(".bat", [StringComparison]::OrdinalIgnoreCase) -or
                $path.EndsWith(".cmd", [StringComparison]::OrdinalIgnoreCase)) {
                $path = Get-CondaFromBase (Split-Path -Parent (Split-Path -Parent $path))
            }
            if (Test-CondaExecutable $path) {
                return (Resolve-Path -LiteralPath $path).Path
            }
        }
        try {
            $base = (& conda info --base 2>$null | Select-Object -Last 1).Trim()
            $path = Get-CondaFromBase $base
            if ($path) {
                return $path
            }
        }
        catch {
            # Continue to user-local locations.
        }
    }

    foreach ($base in @(
        (Join-Path $env:USERPROFILE "miniconda3"),
        (Join-Path $env:USERPROFILE "anaconda3")
    )) {
        $path = Get-CondaFromBase $base
        if ($path) {
            return $path
        }
    }
    return $null
}

function Confirm-MinicondaInstall {
    Write-Host ""
    Write-Host "No usable Conda installation was found."
    Write-Host "Install directory: $MinicondaPrefix"
    Write-Host "Planned actions:"
    Write-Host "  1. Download from the TUNA mirror first: $ChinaInstallerUrl"
    Write-Host "     If that fails, retry the official source: $OfficialInstallerUrl"
    Write-Host "  2. Verify its SHA-256 checksum"
    Write-Host "  3. Silently install for the current user with RegisterPython=0 and AddToPath=0"
    Write-Host "  4. Do not activate base or change the system PATH"
    Write-Host "  5. Install Conda/PyPI dependencies through TUNA mirrors first, with official-source fallback"
    Write-Host "  6. Keep all mirror settings process-local; do not modify .condarc or pip.ini"

    if ([Console]::IsInputRedirected -or -not [Environment]::UserInteractive) {
        Fail "External download/install requires confirmation in an interactive PowerShell window. Re-run this script manually."
    }

    $reply = Read-Host "Continue with the Miniconda download and installation? [y/N]"
    if ($reply -notmatch "^(?i:y|yes)$") {
        Write-Host "Cancelled. No external program was downloaded or installed."
        exit 2
    }
    $script:ExternalChangesConfirmed = $true
}

function Get-VerifiedInstaller {
    $sources = @(
        @{ Label = "TUNA China mirror"; Url = $ChinaInstallerUrl },
        @{ Label = "official Anaconda source"; Url = $OfficialInstallerUrl }
    )

    foreach ($source in $sources) {
        if (Test-Path -LiteralPath $script:InstallerPath -PathType Leaf) {
            Remove-Item -LiteralPath $script:InstallerPath -Force
        }

        Write-Host "Downloading Miniconda from $($source.Label)..."
        try {
            Invoke-WebRequest -Uri $source.Url -OutFile $script:InstallerPath -UseBasicParsing -TimeoutSec 300
            $actualHash = (Get-FileHash -LiteralPath $script:InstallerPath -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actualHash -eq $InstallerSha256) {
                $script:DownloadSourceUsed = $source.Label
                return $true
            }
            Write-Warning "SHA-256 verification failed for $($source.Label); that file will not be executed."
        }
        catch {
            Write-Warning "Download from $($source.Label) failed: $($_.Exception.Message)"
        }
    }

    return $false
}

function Install-Miniconda {
    if (Test-Path -LiteralPath $MinicondaPrefix) {
        Fail "$MinicondaPrefix already exists but does not contain a usable Conda. It was not overwritten; repair or move it, then retry."
    }

    Confirm-MinicondaInstall
    $script:InstallerPath = Join-Path ([IO.Path]::GetTempPath()) ("d-lab-vox-miniconda-" + [Guid]::NewGuid().ToString("N") + ".exe")
    $oldProgressPreference = $ProgressPreference
    $ProgressPreference = "SilentlyContinue"
    try {
        if (-not (Get-VerifiedInstaller)) {
            Fail "Miniconda download or checksum verification failed for both the TUNA mirror and official source; nothing was installed."
        }
    }
    finally {
        $ProgressPreference = $oldProgressPreference
    }

    Write-Host "Verified installer source: $DownloadSourceUsed"
    Write-Host "Installing Miniconda into $MinicondaPrefix..."
    $installerArguments = @(
        "/InstallationType=JustMe",
        "/RegisterPython=0",
        "/AddToPath=0",
        "/S",
        "/D=$MinicondaPrefix"
    )
    & $script:InstallerPath @installerArguments | Out-Host
    if ($LASTEXITCODE -ne 0) {
        Fail "Miniconda installation failed with exit code $LASTEXITCODE. Check directory permissions and available disk space, then retry."
    }

    $conda = Join-Path $MinicondaPrefix "Scripts\conda.exe"
    if (-not (Test-CondaExecutable $conda)) {
        Fail "Installation finished, but the new Conda executable is not usable."
    }
    $script:InstalledMiniconda = $true
    return (Resolve-Path -LiteralPath $conda).Path
}

function Confirm-EnvironmentChange([string]$Action) {
    if ($ExternalChangesConfirmed) {
        return
    }

    Write-Host ""
    Write-Host "Conda is available, but the $EnvironmentName environment needs changes."
    Write-Host "Planned action: $Action"
    Write-Host "Environment definition: $EnvironmentFile"
    Write-Host "The operation may download and install Python, ffmpeg, google-genai, httpx, and their dependencies."
    Write-Host "TUNA Conda/PyPI mirrors will be tried first; official sources are fallback only."
    Write-Host "Mirror settings are limited to this setup process and will not modify .condarc or pip.ini."
    Write-Host "It will not delete the existing environment or modify system Python/PATH."

    if ([Console]::IsInputRedirected -or -not [Environment]::UserInteractive) {
        Fail "External package download/install requires confirmation in an interactive PowerShell window. Re-run this script manually."
    }

    $reply = Read-Host "Continue with the Conda environment change? [y/N]"
    if ($reply -notmatch "^(?i:y|yes)$") {
        Write-Host "Cancelled. The Conda environment was not changed."
        exit 2
    }
    $script:ExternalChangesConfirmed = $true
}

function Get-CondaEnvironmentPaths([string]$CondaExecutable) {
    $json = (& $CondaExecutable env list --json 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) {
        Fail "Unable to list Conda environments. $json"
    }
    try {
        $jsonStart = $json.IndexOf("{")
        $jsonEnd = $json.LastIndexOf("}")
        if ($jsonStart -lt 0 -or $jsonEnd -lt $jsonStart) {
            Fail "Conda did not return a JSON environment list."
        }
        $cleanJson = $json.Substring($jsonStart, $jsonEnd - $jsonStart + 1)
        return @(($cleanJson | ConvertFrom-Json).envs)
    }
    catch {
        Fail "Conda returned an unreadable environment list. $($_.Exception.Message)"
    }
}

function Test-EnvironmentExists([string]$CondaExecutable) {
    foreach ($path in (Get-CondaEnvironmentPaths $CondaExecutable)) {
        $trimmed = $path.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
        if ((Split-Path -Leaf $trimmed) -eq $EnvironmentName) {
            return $true
        }
    }
    return $false
}

function Test-EnvironmentRequirements([string]$CondaExecutable) {
    $pythonCheck = @(
        "run", "-n", $EnvironmentName, "python", "-c",
        "import sys; assert sys.version_info >= (3, 10); from google import genai; import httpx, socksio; parts=tuple(int(x) for x in genai.__version__.split('.')[:3]); assert parts >= (2, 10, 0)"
    )
    $null = & $CondaExecutable @pythonCheck 2>&1
    if ($LASTEXITCODE -ne 0) {
        return $false
    }
    $null = & $CondaExecutable run -n $EnvironmentName cmd.exe /d /s /c "ffmpeg -version" 2>&1
    if ($LASTEXITCODE -ne 0) {
        return $false
    }
    $null = & $CondaExecutable run -n $EnvironmentName cmd.exe /d /s /c "ffprobe -version" 2>&1
    return $LASTEXITCODE -eq 0
}

function Invoke-CondaWithSource(
    [string]$CondaExecutable,
    [ValidateSet("China", "Official")][string]$Source,
    [string[]]$Arguments
) {
    if ($Source -eq "China") {
        $condarc = $ChinaCondarc
        $pipIndex = $ChinaPipIndex
    }
    else {
        $condarc = $OfficialCondarc
        $pipIndex = $OfficialPipIndex
    }

    if (-not (Test-Path -LiteralPath $condarc -PathType Leaf)) {
        Fail "Conda source configuration is missing at $condarc."
    }

    $oldCondarc = $env:CONDARC
    $oldPipIndex = $env:PIP_INDEX_URL
    $oldPipExtraIndex = $env:PIP_EXTRA_INDEX_URL
    $oldPipConfigFile = $env:PIP_CONFIG_FILE
    $oldPipVersionCheck = $env:PIP_DISABLE_PIP_VERSION_CHECK
    $oldPipTimeout = $env:PIP_DEFAULT_TIMEOUT
    try {
        $env:CONDARC = $condarc
        $env:PIP_INDEX_URL = $pipIndex
        $env:PIP_EXTRA_INDEX_URL = ""
        $env:PIP_CONFIG_FILE = "NUL"
        $env:PIP_DISABLE_PIP_VERSION_CHECK = "1"
        $env:PIP_DEFAULT_TIMEOUT = "60"
        & $CondaExecutable @Arguments 2>&1 | Out-Host
        return $LASTEXITCODE
    }
    finally {
        if ($null -eq $oldCondarc) { Remove-Item Env:CONDARC -ErrorAction SilentlyContinue } else { $env:CONDARC = $oldCondarc }
        if ($null -eq $oldPipIndex) { Remove-Item Env:PIP_INDEX_URL -ErrorAction SilentlyContinue } else { $env:PIP_INDEX_URL = $oldPipIndex }
        if ($null -eq $oldPipExtraIndex) { Remove-Item Env:PIP_EXTRA_INDEX_URL -ErrorAction SilentlyContinue } else { $env:PIP_EXTRA_INDEX_URL = $oldPipExtraIndex }
        if ($null -eq $oldPipConfigFile) { Remove-Item Env:PIP_CONFIG_FILE -ErrorAction SilentlyContinue } else { $env:PIP_CONFIG_FILE = $oldPipConfigFile }
        if ($null -eq $oldPipVersionCheck) { Remove-Item Env:PIP_DISABLE_PIP_VERSION_CHECK -ErrorAction SilentlyContinue } else { $env:PIP_DISABLE_PIP_VERSION_CHECK = $oldPipVersionCheck }
        if ($null -eq $oldPipTimeout) { Remove-Item Env:PIP_DEFAULT_TIMEOUT -ErrorAction SilentlyContinue } else { $env:PIP_DEFAULT_TIMEOUT = $oldPipTimeout }
    }
}

function Invoke-EnvironmentChange([string]$CondaExecutable, [ValidateSet("Create", "Update")][string]$Action) {
    if ($Action -eq "Update") {
        $primaryArguments = @("env", "update", "-n", $EnvironmentName, "-f", $EnvironmentFile)
    }
    else {
        $primaryArguments = @("env", "create", "-f", $EnvironmentFile)
    }

    Write-Host "Using TUNA mirrors for Conda and PyPI dependencies..."
    $exitCode = Invoke-CondaWithSource $CondaExecutable "China" $primaryArguments
    if ($exitCode -eq 0) {
        $script:DependencySourceUsed = "TUNA China mirrors"
        return $true
    }

    Write-Warning "TUNA dependency installation failed; retrying with official sources."
    if (Test-EnvironmentExists $CondaExecutable) {
        $fallbackArguments = @("env", "update", "-n", $EnvironmentName, "-f", $EnvironmentFile)
    }
    else {
        $fallbackArguments = @("env", "create", "-f", $EnvironmentFile)
    }

    $exitCode = Invoke-CondaWithSource $CondaExecutable "Official" $fallbackArguments
    if ($exitCode -eq 0) {
        $script:DependencySourceUsed = "official Conda/PyPI sources (fallback)"
        return $true
    }

    return $false
}

function Create-OrUpdateEnvironment([string]$CondaExecutable) {
    if (-not (Test-Path -LiteralPath $EnvironmentFile -PathType Leaf)) {
        Fail "environment.yml is missing at $EnvironmentFile."
    }
    if (-not (Test-Path -LiteralPath $ChinaCondarc -PathType Leaf)) {
        Fail "China mirror configuration is missing at $ChinaCondarc."
    }
    if (-not (Test-Path -LiteralPath $OfficialCondarc -PathType Leaf)) {
        Fail "Official source configuration is missing at $OfficialCondarc."
    }

    if (Test-EnvironmentExists $CondaExecutable) {
        if (Test-EnvironmentRequirements $CondaExecutable) {
            Write-Host "Existing $EnvironmentName environment already satisfies all dependencies; leaving it unchanged."
            return
        }
        Write-Host "Existing $EnvironmentName environment is missing or has outdated dependencies."
        Confirm-EnvironmentChange "Update $EnvironmentName in place; keep the environment and install only required dependency changes"
        Write-Host "Updating $EnvironmentName in place..."
        if (-not (Invoke-EnvironmentChange $CondaExecutable "Update")) {
            Fail "Conda could not update $EnvironmentName through either the TUNA mirrors or official sources. The existing environment was not deleted."
        }
    }
    else {
        Write-Host "The isolated $EnvironmentName environment does not exist yet."
        Confirm-EnvironmentChange "Create the new $EnvironmentName environment from environment.yml"
        Write-Host "Creating the isolated $EnvironmentName environment..."
        if (-not (Invoke-EnvironmentChange $CondaExecutable "Create")) {
            Fail "Conda could not create $EnvironmentName through either the TUNA mirrors or official sources. Review the network, disk-space, and permission errors above."
        }
    }
}

try {
    if ($env:OS -ne "Windows_NT") {
        Fail "This installer only supports Windows 10/11. On macOS, run scripts/setup-macos.sh."
    }

    try {
        $caption = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).Caption
    }
    catch {
        Fail "Unable to identify the Windows version safely. No installer was selected."
    }
    if ($caption -notmatch "Windows (10|11)") {
        Fail "Unsupported Windows version: $caption. This script supports Windows 10/11 only."
    }

    $architecture = if ($env:PROCESSOR_ARCHITEW6432) {
        $env:PROCESSOR_ARCHITEW6432
    }
    else {
        $env:PROCESSOR_ARCHITECTURE
    }
    if ($architecture -notmatch "^(?i:AMD64|x86_64)$") {
        Fail "Unsupported Windows architecture: $architecture. This script supports x64 only; no installer was selected."
    }
    Write-Host "Detected system: $caption / x64"

    $CondaExecutable = Find-Conda
    if ($CondaExecutable) {
        Write-Host "Reusing Conda: $CondaExecutable"
    }
    else {
        $CondaExecutable = Install-Miniconda
    }

    Create-OrUpdateEnvironment $CondaExecutable

    Write-Host ""
    Write-Host "Running post-install verification..."
    & $CondaExecutable run -n $EnvironmentName python (Join-Path $ScriptDirectory "check_setup.py") --conda $CondaExecutable
    $checkStatus = $LASTEXITCODE
    if ($checkStatus -eq 1) {
        Fail "Post-install verification failed. The environment was kept so the setup can be rerun safely."
    }
    elseif ($checkStatus -eq 2) {
        Write-Host "Setup is complete; configure the project-local API key with:"
        Write-Host "  powershell -ExecutionPolicy Bypass -File `"$ScriptDirectory\configure-api-key.ps1`""
    }

    Write-Host ""
    $PowerShellExecutable = Join-Path $PSHOME "powershell.exe"
    & $PowerShellExecutable -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ScriptDirectory "setup-tts-windows.ps1") -CondaExecutable $CondaExecutable
    if ($LASTEXITCODE -ne 0) {
        Fail "Optional Qwen3-TTS setup failed. The base video environment remains installed and usable."
    }

    Write-Host ""
    Write-Host "Setup changes made:"
    if ($InstalledMiniconda) {
        Write-Host "  Added user-local Miniconda at $MinicondaPrefix."
    }
    else {
        Write-Host "  Reused the existing Conda installation; no Miniconda was installed."
    }
    Write-Host "  Created or updated only the $EnvironmentName environment when needed."
    if ($DownloadSourceUsed) {
        Write-Host "  Miniconda installer source: $DownloadSourceUsed."
    }
    if ($DependencySourceUsed) {
        Write-Host "  Dependency source: $DependencySourceUsed."
    }
    Write-Host "  Mirror settings were process-local; user Conda and pip configuration files were not changed."
    Write-Host "  Did not modify system Python, system PATH, PowerShell profiles, or base auto-activation."
    Write-Host "  GEMINI_API_KEY is not written to the registry or system environment; the configure script stores it only in this skill directory."
    Write-Host "  Optional Qwen3-TTS is installed only after separate confirmation and stays under the skill-local .runtime folder."
}
catch {
    [Console]::Error.WriteLine("ERROR: Setup stopped safely: " + $_.Exception.Message)
    exit 1
}
finally {
    if ($InstallerPath -and (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
        Remove-Item -LiteralPath $InstallerPath -Force -ErrorAction SilentlyContinue
    }
}
