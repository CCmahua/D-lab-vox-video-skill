[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$ScriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
$SkillRoot = Split-Path -Parent $ScriptDirectory
$EnvFile = Join-Path $SkillRoot ".env"
$TempFile = Join-Path $SkillRoot (".env.tmp." + [Guid]::NewGuid().ToString("N"))
$PlainKey = $null
$Bstr = [IntPtr]::Zero

try {
    Write-Host "GEMINI_API_KEY will be stored only in:"
    Write-Host "  $EnvFile"
    Write-Host "It will not be added to the registry, system environment, PowerShell profile, or PATH."

    $SecureKey = Read-Host "Paste the key (input is hidden)" -AsSecureString
    $Bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureKey)
    $PlainKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($Bstr)

    if ([string]::IsNullOrWhiteSpace($PlainKey)) {
        throw "The key was empty; no file was changed."
    }
    if ($PlainKey.Contains("`r") -or $PlainKey.Contains("`n")) {
        throw "The key cannot contain a newline; no file was changed."
    }

    $Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($TempFile, "GEMINI_API_KEY=$PlainKey`n", $Utf8NoBom)
    Move-Item -LiteralPath $TempFile -Destination $EnvFile -Force
    Write-Host "Saved project-local key. The key value was not displayed."
}
catch {
    [Console]::Error.WriteLine("ERROR: " + $_.Exception.Message)
    exit 1
}
finally {
    if ($Bstr -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($Bstr)
    }
    $PlainKey = $null
    if (Test-Path -LiteralPath $TempFile -PathType Leaf) {
        Remove-Item -LiteralPath $TempFile -Force -ErrorAction SilentlyContinue
    }
}
