#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT
mkdir "$test_root/runner" "$test_root/build"
export RUNNER_TEMP="$test_root/runner"
export GITHUB_OUTPUT="$test_root/output"
export SPARKLE_PRIVATE_ED_KEY='fake-key-for-regression-test'
cat > "$test_root/signer" <<'SIGNER'
#!/bin/bash
[[ "$(stat -f '%Lp' "$2")" == 600 ]] || exit 9
[[ "$(cat "$2")" == "$SPARKLE_PRIVATE_ED_KEY" ]] || exit 10
case "$SIGNER_BEHAVIOR" in
  fail) printf '%s' "$SPARKLE_PRIVATE_ED_KEY" >&2; exit 1 ;;
  malformed) printf '%s' "$SPARKLE_PRIVATE_ED_KEY" ;;
  success) echo 'sparkle:edSignature="abcd==" length="42"' ;;
esac
SIGNER
chmod +x "$test_root/signer"
for SIGNER_BEHAVIOR in fail malformed success; do
  export SIGNER_BEHAVIOR
  status=0
  bash "$repo_root/scripts/sign-sparkle-update.sh" "$test_root/signer" "$test_root/build/test.zip" > "$test_root/log" 2>&1 || status=$?
  if [[ "$SIGNER_BEHAVIOR" == success ]]; then
    [[ $status == 0 ]]
    [[ "$(cat "$GITHUB_OUTPUT")" == $'signature=abcd==\nlength=42' ]]
  else
    [[ $status != 0 ]]
  fi
  [[ -z "$(find "$RUNNER_TEMP" -type f -print)" ]]
  ! grep -q "$SPARKLE_PRIVATE_ED_KEY" "$test_root/log"
done
echo 'Sparkle signing cleanup tests passed (failure, malformed output, success).'
