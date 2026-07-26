#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
SKILL_ROOT="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$SKILL_ROOT/.env"
TEMP_FILE="$SKILL_ROOT/.env.tmp.$$"

cleanup() {
  rm -f -- "$TEMP_FILE"
}
trap cleanup EXIT HUP INT TERM

printf 'GEMINI_API_KEY will be stored only in:\n  %s\n' "$ENV_FILE"
printf 'It will not be added to your shell profile, system environment, or PATH.\n'
printf 'Paste the key (input is hidden): '
IFS= read -r -s API_KEY
printf '\n'

if [ -z "$API_KEY" ]; then
  printf 'ERROR: The key was empty; no file was changed.\n' >&2
  exit 1
fi
case "$API_KEY" in
  *$'\n'*|*$'\r'*)
    printf 'ERROR: The key cannot contain a newline; no file was changed.\n' >&2
    exit 1
    ;;
esac

umask 077
printf 'GEMINI_API_KEY=%s\n' "$API_KEY" > "$TEMP_FILE"
mv -f -- "$TEMP_FILE" "$ENV_FILE"
chmod 600 "$ENV_FILE" 2>/dev/null || true
printf 'Saved project-local key. The key value was not displayed.\n'
