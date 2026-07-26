#!/usr/bin/env bash
# Idempotent macOS setup for D-Lab Vox Video.

set -Eeuo pipefail

ENV_NAME="d-lab-vox-video"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$SKILL_ROOT/environment.yml"
CN_CONDARC="$SKILL_ROOT/condarc-cn.yml"
OFFICIAL_CONDARC="$SKILL_ROOT/condarc-official.yml"
CN_PIP_INDEX="https://pypi.tuna.tsinghua.edu.cn/simple"
OFFICIAL_PIP_INDEX="https://pypi.org/simple"
MINICONDA_PREFIX="$HOME/miniconda3"
CONDA_BIN=""
INSTALLED_MINICONDA=0
EXTERNAL_CHANGES_CONFIRMED=0
DOWNLOAD_SOURCE_USED=""
DEPENDENCY_SOURCE_USED=""
TEMP_DIR=""

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

cleanup() {
  if [ -n "$TEMP_DIR" ] && [ -d "$TEMP_DIR" ]; then
    rm -f "$TEMP_DIR/Miniconda-installer.sh"
    rmdir "$TEMP_DIR" 2>/dev/null || true
  fi
}
trap cleanup EXIT

if [ "$(uname -s)" != "Darwin" ]; then
  fail "This installer only supports macOS. On Windows, run scripts/setup-windows.ps1."
fi

ARCH="$(uname -m)"
case "$ARCH" in
  arm64)
    INSTALLER_NAME="Miniconda3-py311_26.5.3-1-MacOSX-arm64.sh"
    INSTALLER_SHA256="721bccd83c53ff56e364faf883c5da9abfdf61daecb4863c533818851b33edc3"
    ;;
  x86_64)
    INSTALLER_NAME="Miniconda3-py311_25.7.0-2-MacOSX-x86_64.sh"
    INSTALLER_SHA256="c05bab0c09ed67ed536c827ae39600d16217d559dcdad8820a04f32473276963"
    printf '%s\n' \
      "WARNING: Intel Mac detected (x86_64)." \
      "Miniconda 25.7.x is the final Intel Mac release; newer Miniconda support is limited."
    ;;
  *)
    fail "Unsupported macOS architecture: $ARCH. Supported architectures are arm64 and x86_64; no installer was selected."
    ;;
esac

CN_INSTALLER_URL="https://mirrors.tuna.tsinghua.edu.cn/anaconda/miniconda/$INSTALLER_NAME"
OFFICIAL_INSTALLER_URL="https://repo.anaconda.com/miniconda/$INSTALLER_NAME"
printf 'Detected system: macOS / %s\n' "$ARCH"

usable_conda() {
  [ -x "$1" ] && "$1" --version >/dev/null 2>&1
}

find_conda() {
  local base_from_command=""
  if command -v conda >/dev/null 2>&1; then
    base_from_command="$(conda info --base 2>/dev/null || true)"
    if [ -n "$base_from_command" ] && usable_conda "$base_from_command/bin/conda"; then
      CONDA_BIN="$base_from_command/bin/conda"
      return 0
    fi
  fi

  if usable_conda "$HOME/miniconda3/bin/conda"; then
    CONDA_BIN="$HOME/miniconda3/bin/conda"
    return 0
  fi

  if usable_conda "$HOME/anaconda3/bin/conda"; then
    CONDA_BIN="$HOME/anaconda3/bin/conda"
    return 0
  fi

  return 1
}

confirm_miniconda_install() {
  printf '\nNo usable Conda installation was found.\n'
  printf 'Install directory: %s\n' "$MINICONDA_PREFIX"
  printf 'Planned actions:\n'
  printf '  1. Download from the TUNA mirror first: %s\n' "$CN_INSTALLER_URL"
  printf '     If that fails, retry the official source: %s\n' "$OFFICIAL_INSTALLER_URL"
  printf '  2. Verify its SHA-256 checksum\n'
  printf '  3. Silently install for the current user only\n'
  printf '  4. Do not initialize the shell, activate base, or modify system PATH\n'
  printf '  5. Install Conda/PyPI dependencies through TUNA mirrors first, with official-source fallback\n'
  printf '  6. Keep all mirror settings process-local; do not modify ~/.condarc or pip configuration\n'

  if [ ! -t 0 ]; then
    fail "External download/install requires confirmation in an interactive Terminal. Re-run this script manually."
  fi

  local reply=""
  read -r -p "Continue with the Miniconda download and installation? [y/N] " reply
  case "$reply" in
    y|Y|yes|YES|Yes|是|确认) EXTERNAL_CHANGES_CONFIRMED=1 ;;
    *)
      printf 'Cancelled. No external program was downloaded or installed.\n'
      exit 2
      ;;
  esac
}

download_verified_installer() {
  local installer="$1"
  local url=""
  local label=""
  local actual_sha=""

  for url in "$CN_INSTALLER_URL" "$OFFICIAL_INSTALLER_URL"; do
    if [ "$url" = "$CN_INSTALLER_URL" ]; then
      label="TUNA China mirror"
    else
      label="official Anaconda source"
    fi

    printf 'Downloading Miniconda from %s...\n' "$label"
    rm -f "$installer"
    if curl --fail --location --retry 3 --connect-timeout 15 --output "$installer" "$url"; then
      actual_sha="$(shasum -a 256 "$installer" | awk '{print $1}')"
      if [ "$actual_sha" = "$INSTALLER_SHA256" ]; then
        DOWNLOAD_SOURCE_USED="$label"
        return 0
      fi
      printf 'WARNING: SHA-256 verification failed for %s; that file will not be executed.\n' "$label" >&2
    else
      printf 'WARNING: Download from %s failed.\n' "$label" >&2
    fi
  done

  return 1
}

install_miniconda() {
  [ ! -e "$MINICONDA_PREFIX" ] || fail \
    "$MINICONDA_PREFIX already exists but does not contain a usable Conda. It was not overwritten; repair or move it, then retry."
  command -v curl >/dev/null 2>&1 || fail "curl is required for the official download but is unavailable."
  command -v shasum >/dev/null 2>&1 || fail "shasum is required to verify the installer but is unavailable."

  confirm_miniconda_install
  TEMP_DIR="$(mktemp -d)" || fail "Could not create a temporary download directory."
  local installer="$TEMP_DIR/Miniconda-installer.sh"

  if ! download_verified_installer "$installer"; then
    fail "Miniconda download or checksum verification failed for both the TUNA mirror and official source; nothing was installed."
  fi

  printf 'Verified installer source: %s\n' "$DOWNLOAD_SOURCE_USED"
  printf 'Installing Miniconda into %s...\n' "$MINICONDA_PREFIX"
  if ! bash "$installer" -b -p "$MINICONDA_PREFIX"; then
    fail "Miniconda installation failed. Check directory permissions and available disk space, then retry."
  fi

  CONDA_BIN="$MINICONDA_PREFIX/bin/conda"
  usable_conda "$CONDA_BIN" || fail "Installation finished, but the new Conda executable is not usable."
  INSTALLED_MINICONDA=1
}

confirm_environment_change() {
  local action="$1"
  if [ "$EXTERNAL_CHANGES_CONFIRMED" -eq 1 ]; then
    return
  fi

  printf '\nConda is available, but the %s environment needs changes.\n' "$ENV_NAME"
  printf 'Planned action: %s\n' "$action"
  printf 'Environment definition: %s\n' "$ENV_FILE"
  printf 'The operation may download and install Python, ffmpeg, google-genai, httpx, and their dependencies.\n'
  printf 'TUNA Conda/PyPI mirrors will be tried first; official sources are fallback only.\n'
  printf 'Mirror settings are limited to this setup process and will not modify ~/.condarc or pip configuration.\n'
  printf 'It will not delete the existing environment or modify system Python/PATH.\n'

  if [ ! -t 0 ]; then
    fail "External package download/install requires confirmation in an interactive Terminal. Re-run this script manually."
  fi

  local reply=""
  read -r -p "Continue with the Conda environment change? [y/N] " reply
  case "$reply" in
    y|Y|yes|YES|Yes|是|确认) EXTERNAL_CHANGES_CONFIRMED=1 ;;
    *)
      printf 'Cancelled. The Conda environment was not changed.\n'
      exit 2
      ;;
  esac
}

environment_exists() {
  "$CONDA_BIN" env list 2>/dev/null | awk -v name="$ENV_NAME" '$1 == name { found=1 } END { exit(found ? 0 : 1) }'
}

environment_satisfies_requirements() {
  "$CONDA_BIN" run -n "$ENV_NAME" python -c \
    'import sys; assert sys.version_info >= (3, 10); from google import genai; import httpx, socksio; parts=tuple(int(x) for x in genai.__version__.split(".")[:3]); assert parts >= (2, 10, 0)' \
    >/dev/null 2>&1 &&
  "$CONDA_BIN" run -n "$ENV_NAME" ffmpeg -version >/dev/null 2>&1 &&
  "$CONDA_BIN" run -n "$ENV_NAME" ffprobe -version >/dev/null 2>&1
}

run_conda_with_source() {
  local source="$1"
  shift
  local condarc=""
  local pip_index=""

  case "$source" in
    china)
      condarc="$CN_CONDARC"
      pip_index="$CN_PIP_INDEX"
      ;;
    official)
      condarc="$OFFICIAL_CONDARC"
      pip_index="$OFFICIAL_PIP_INDEX"
      ;;
    *)
      fail "Internal error: unknown dependency source '$source'."
      ;;
  esac

  [ -f "$condarc" ] || fail "Conda source configuration is missing at $condarc."
  env \
    CONDARC="$condarc" \
    PIP_INDEX_URL="$pip_index" \
    PIP_EXTRA_INDEX_URL="" \
    PIP_CONFIG_FILE="/dev/null" \
    PIP_DISABLE_PIP_VERSION_CHECK="1" \
    PIP_DEFAULT_TIMEOUT="60" \
    "$CONDA_BIN" "$@"
}

apply_environment_change() {
  local requested_action="$1"
  local -a china_args
  local -a fallback_args

  if [ "$requested_action" = "update" ]; then
    china_args=(env update -n "$ENV_NAME" -f "$ENV_FILE")
  else
    china_args=(env create -f "$ENV_FILE")
  fi

  printf 'Using TUNA mirrors for Conda and PyPI dependencies...\n'
  if run_conda_with_source china "${china_args[@]}"; then
    DEPENDENCY_SOURCE_USED="TUNA China mirrors"
    return 0
  fi

  printf 'WARNING: TUNA dependency installation failed; retrying with official sources.\n' >&2
  if environment_exists; then
    fallback_args=(env update -n "$ENV_NAME" -f "$ENV_FILE")
  else
    fallback_args=(env create -f "$ENV_FILE")
  fi

  if run_conda_with_source official "${fallback_args[@]}"; then
    DEPENDENCY_SOURCE_USED="official Conda/PyPI sources (fallback)"
    return 0
  fi

  return 1
}

create_or_update_environment() {
  [ -f "$ENV_FILE" ] || fail "environment.yml is missing at $ENV_FILE."
  [ -f "$CN_CONDARC" ] || fail "China mirror configuration is missing at $CN_CONDARC."
  [ -f "$OFFICIAL_CONDARC" ] || fail "Official source configuration is missing at $OFFICIAL_CONDARC."

  if environment_exists; then
    if environment_satisfies_requirements; then
      printf 'Existing %s environment already satisfies all dependencies; leaving it unchanged.\n' "$ENV_NAME"
      return
    fi
    printf 'Existing %s environment is missing or has outdated dependencies.\n' "$ENV_NAME"
    confirm_environment_change "Update $ENV_NAME in place; keep the environment and install only required dependency changes"
    printf 'Updating %s in place...\n' "$ENV_NAME"
    if ! apply_environment_change update; then
      fail "Conda could not update $ENV_NAME through either the TUNA mirrors or official sources. The existing environment was not deleted."
    fi
  else
    printf 'The isolated %s environment does not exist yet.\n' "$ENV_NAME"
    confirm_environment_change "Create the new $ENV_NAME environment from environment.yml"
    printf 'Creating the isolated %s environment...\n' "$ENV_NAME"
    if ! apply_environment_change create; then
      fail "Conda could not create $ENV_NAME through either the TUNA mirrors or official sources. Review the network, disk-space, and permission errors above."
    fi
  fi
}

if find_conda; then
  printf 'Reusing Conda: %s\n' "$CONDA_BIN"
else
  install_miniconda
fi

create_or_update_environment

printf '\nRunning post-install verification...\n'
set +e
"$CONDA_BIN" run -n "$ENV_NAME" python "$SCRIPT_DIR/check_setup.py" --conda "$CONDA_BIN"
CHECK_STATUS=$?
set -e

if [ "$CHECK_STATUS" -eq 1 ]; then
  fail "Post-install verification failed. The environment was kept so the setup can be rerun safely."
elif [ "$CHECK_STATUS" -eq 2 ]; then
  printf 'Setup is complete; configure the project-local API key with:\n'
  printf '  bash "%s/configure-api-key.sh"\n' "$SCRIPT_DIR"
fi

printf '\n'
bash "$SCRIPT_DIR/setup-tts-macos.sh" --conda "$CONDA_BIN" ||
  fail "Optional Qwen3-TTS setup failed. The base video environment remains installed and usable."

printf '\nSetup changes made:\n'
if [ "$INSTALLED_MINICONDA" -eq 1 ]; then
  printf '  Added user-local Miniconda at %s.\n' "$MINICONDA_PREFIX"
else
  printf '  Reused the existing Conda installation; no Miniconda was installed.\n'
fi
printf '  Created or updated only the %s environment when needed.\n' "$ENV_NAME"
if [ -n "$DOWNLOAD_SOURCE_USED" ]; then
  printf '  Miniconda installer source: %s.\n' "$DOWNLOAD_SOURCE_USED"
fi
if [ -n "$DEPENDENCY_SOURCE_USED" ]; then
  printf '  Dependency source: %s.\n' "$DEPENDENCY_SOURCE_USED"
fi
printf '  Mirror settings were process-local; user Conda and pip configuration files were not changed.\n'
printf '  Did not modify system Python, system PATH, shell startup files, or base auto-activation.\n'
printf '  GEMINI_API_KEY is not written to the system environment; the configure script stores it only in this skill directory.\n'
printf '  Optional Qwen3-TTS is installed only after separate confirmation and stays under the skill-local .runtime folder.\n'
