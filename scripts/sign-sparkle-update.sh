#!/bin/bash
set -euo pipefail

sign_update="$1"
zip_path="$2"
: "${SPARKLE_PRIVATE_ED_KEY:?Missing required secret: SPARKLE_PRIVATE_ED_KEY}"
: "${RUNNER_TEMP:?RUNNER_TEMP must be outside build artifacts}"
: "${GITHUB_OUTPUT:?Missing GITHUB_OUTPUT}"
[[ -x "$sign_update" ]] || { echo 'Missing Sparkle sign_update tool' >&2; exit 1; }

umask 077
private_key_file="$(mktemp "$RUNNER_TEMP/rcmm-sparkle-key.XXXXXXXX")"
trap 'rm -f "$private_key_file"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf '%s' "$SPARKLE_PRIVATE_ED_KEY" > "$private_key_file"
# Do not include signer output in failure logs: a failing tool may echo its inputs.
signature_output="$("$sign_update" --ed-key-file "$private_key_file" "$zip_path" 2>/dev/null)" || {
  echo 'Sparkle signing failed' >&2
  exit 1
}
signature="$(printf '%s\n' "$signature_output" | sed -n 's/.*sparkle:edSignature="\([A-Za-z0-9+/=]*\)".*/\1/p' | head -n 1)"
length="$(printf '%s\n' "$signature_output" | sed -n 's/.*length="\([0-9]*\)".*/\1/p' | head -n 1)"
[[ -n "$signature" && -n "$length" ]] || { echo 'Invalid Sparkle signature output' >&2; exit 1; }
printf 'signature=%s\nlength=%s\n' "$signature" "$length" >> "$GITHUB_OUTPUT"
