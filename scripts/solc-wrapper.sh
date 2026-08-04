#!/bin/bash
# Wraps solcjs, stripping flags it does not understand (e.g. --allow-paths <arg>)
# so that crytic-compile / slither can drive it as if it were the native solc binary.
ARGS=()
SKIP_NEXT=0
for arg in "$@"; do
  if [ "$SKIP_NEXT" -eq 1 ]; then
    SKIP_NEXT=0
    continue
  fi
  case "$arg" in
    --allow-paths)
      SKIP_NEXT=1
      continue
      ;;
    --allow-paths=*)
      continue
      ;;
    *)
      ARGS+=("$arg")
      ;;
  esac
done
# solcjs can encounter EAGAIN while reading a large standard-JSON document from
# a non-blocking pipe. Buffer stdin in a temporary file so Slither/crytic-compile
# receives deterministic compiler output in constrained environments as well.
if [[ " ${ARGS[*]} " == *" --standard-json "* ]]; then
  INPUT_FILE="$(mktemp)"
  OUTPUT_FILE="$(mktemp)"
  trap 'rm -f "$INPUT_FILE" "$OUTPUT_FILE"' EXIT
  sed '/^>>>/d' > "$INPUT_FILE"
  "$(dirname "$0")/../node_modules/.bin/solcjs" "${ARGS[@]}" < "$INPUT_FILE" > "$OUTPUT_FILE"
  grep -v '^>>>' "$OUTPUT_FILE"
else
  "$(dirname "$0")/../node_modules/.bin/solcjs" "${ARGS[@]}" | grep -v '^>>>'
fi
