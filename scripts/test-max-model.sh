#!/bin/bash
# Max on the `claude` program (Settings ▸ Max ▸ Model): the production runner against a stand-in program, without
# Chromium or an app window. The stand-in keeps what it was started with and prints the reply the test wrote, so no
# question leaves the Mac.
# --real asks the program on this Mac one text and one typed question instead (needs it and its sign-in) and prints them.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-max-model.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
mkdir "$TEST_DIR/bin"
cat > "$TEST_DIR/bin/claude" <<'STANDIN'
#!/bin/bash
here="$(dirname "$0")"
printf '%s\n' "$@" > "$here/arguments"
cat > "$here/input"
pwd -P > "$here/folder"
if [ -f "$here/sleep" ]; then sleep "$(cat "$here/sleep")"; fi
cat "$here/reply"
STANDIN
chmod +x "$TEST_DIR/bin/claude"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  Packages/CraCore/Sources/CraCore/MaxModel.swift Packages/CraCore/Sources/CraCore/ProcessExit.swift Sources/Cra/Services/MaxModelRunner.swift \
  Tests/MaxModelRunnerTests.swift -o "$TEST_DIR/max-model-tests"
if [ "${1:-}" = "--real" ]; then
  CRA_MAX_MODEL=claude "$TEST_DIR/max-model-tests" --real
else
  CRA_MAX_MODEL=claude CRA_MAX_CLAUDE="$TEST_DIR/bin/claude" "$TEST_DIR/max-model-tests"
fi
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/max-model-tests" "$CRA_TEST_KEEP/"
