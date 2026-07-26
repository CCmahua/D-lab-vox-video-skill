#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
SKILL_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
TTS_ROOT="$SKILL_ROOT/.runtime/qwen3-tts"
TTS_PREFIX="$TTS_ROOT/env"
MODEL_DIR="$TTS_ROOT/models/Qwen3-TTS-12Hz-0.6B-CustomVoice"
ENV_FILE="$SKILL_ROOT/environment-tts.yml"
CN_CONDARC="$SKILL_ROOT/condarc-cn.yml"
OFFICIAL_CONDARC="$SKILL_ROOT/condarc-official.yml"
CONDA_BIN=""

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

[ "$(uname -s)" = "Darwin" ] ||
  fail "Optional TTS setup supports macOS only."
case "$(uname -m)" in
  arm64|x86_64) ;;
  *) fail "Unsupported macOS architecture for optional TTS: $(uname -m)." ;;
esac

if [ "${1:-}" = "--conda" ] && [ -n "${2:-}" ]; then
  CONDA_BIN="$2"
else
  fail "Usage: setup-tts-macos.sh --conda <absolute-conda-path>"
fi
[ -x "$CONDA_BIN" ] || fail "Conda is not executable: $CONDA_BIN"

tts_environment_ready() {
  [ -d "$TTS_PREFIX/conda-meta" ] &&
    "$CONDA_BIN" run -p "$TTS_PREFIX" python -c \
      'import qwen_tts, torch, soundfile, modelscope, huggingface_hub' \
      >/dev/null 2>&1
}

tts_ready() {
  tts_environment_ready &&
    [ -f "$MODEL_DIR/config.json" ] &&
    find "$MODEL_DIR" -name '*.safetensors' -type f -print -quit 2>/dev/null | grep -q .
}

confirm_tts_install() {
  printf '\nOptional local narration is not installed.\n'
  printf 'Component: Qwen3-TTS 0.6B CustomVoice\n'
  printf 'Environment: %s\n' "$TTS_PREFIX"
  printf 'Model files: %s\n' "$MODEL_DIR"
  printf 'Planned actions:\n'
  printf '  1. Create a separate project-local Python 3.12 Conda prefix.\n'
  printf '  2. Install qwen-tts through TUNA first, official PyPI fallback.\n'
  printf '  3. Download the approximately 2.5 GB model through ModelScope first, Hugging Face fallback.\n'
  printf '  4. Keep the environment and model inside this skill .runtime folder.\n'
  printf '  5. Do not install FlashAttention, change PATH, or write shell/global environment settings.\n'
  printf 'WARNING: Reserve at least 8 GB free disk space. CPU inference can be very slow. The upstream project does not publish a complete Windows/macOS compatibility guarantee.\n' >&2

  if [ ! -t 0 ]; then
    printf 'TTS was skipped because interactive confirmation is unavailable.\n'
    return 1
  fi
  local reply=""
  read -r -p "Install optional local Qwen3-TTS narration now? [y/N] " reply
  case "$reply" in
    y|Y|yes|YES|Yes|是|确认) return 0 ;;
    *) return 1 ;;
  esac
}

run_conda_source() {
  local source="$1"
  shift
  local condarc pip_index
  if [ "$source" = "china" ]; then
    condarc="$CN_CONDARC"
    pip_index="https://pypi.tuna.tsinghua.edu.cn/simple"
  else
    condarc="$OFFICIAL_CONDARC"
    pip_index="https://pypi.org/simple"
  fi
  env \
    CONDARC="$condarc" \
    PIP_INDEX_URL="$pip_index" \
    PIP_EXTRA_INDEX_URL="" \
    PIP_CONFIG_FILE="/dev/null" \
    "$CONDA_BIN" "$@"
}

if tts_ready; then
  printf 'Optional Qwen3-TTS is already ready at %s.\n' "$TTS_ROOT"
  exit 0
fi
if ! confirm_tts_install; then
  printf 'Optional Qwen3-TTS installation skipped. Video generation remains available without narration.\n'
  exit 0
fi
[ -f "$ENV_FILE" ] || fail "Missing TTS environment definition: $ENV_FILE"
if [ -e "$TTS_PREFIX" ] && [ ! -d "$TTS_PREFIX/conda-meta" ]; then
  fail "$TTS_PREFIX exists but is not a valid Conda environment. It was not overwritten."
fi
mkdir -p "$TTS_ROOT"

if [ -d "$TTS_PREFIX/conda-meta" ]; then
  action=(env update --prefix "$TTS_PREFIX" -f "$ENV_FILE")
else
  action=(env create --prefix "$TTS_PREFIX" -f "$ENV_FILE")
fi
printf 'Installing the isolated TTS environment through TUNA...\n'
if ! run_conda_source china "${action[@]}"; then
  printf 'WARNING: TUNA installation failed; retrying through official sources.\n' >&2
  if [ -d "$TTS_PREFIX/conda-meta" ]; then
    action=(env update --prefix "$TTS_PREFIX" -f "$ENV_FILE")
  else
    action=(env create --prefix "$TTS_PREFIX" -f "$ENV_FILE")
  fi
  run_conda_source official "${action[@]}" ||
    fail "The optional Qwen3-TTS environment could not be installed. The base video environment was not changed."
fi
tts_environment_ready ||
  fail "The optional Qwen3-TTS environment did not pass its import check."

"$CONDA_BIN" run -p "$TTS_PREFIX" python "$SCRIPT_DIR/download_qwen_model.py" \
  --output "$MODEL_DIR" --source auto ||
  fail "The local model download failed. Partial files were kept so setup can resume safely."
tts_ready || fail "Qwen3-TTS installation finished but validation failed."

printf 'Optional Qwen3-TTS is ready.\n'
printf 'No system Python, PATH, shell profile, or global environment variable was changed.\n'
