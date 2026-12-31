#!/bin/bash
# Offline test for extract-signal.sh on a synthetic Claude Code session.
# Usage: test-extract-signal.sh    (prints one "ok <case>" line per case; exits 1 on the first failure)

set -e

here=$(cd "$(dirname "$0")" && pwd)
script="$here/extract-signal.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

fail() { echo "FAIL $1" >&2; exit 1; }
eq() { [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"; }

result() {  # result <text>: one tool_result line
  jq -nc --arg t "$1" '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"q",content:$t}]}}'
}
{
  result 'Your questions have been answered: "Land it?"="Commit only".'
  result 'User has answered your questions: "Land it?"="Push".'
  result 'The user answered: "Keep it?"="remove the checkbox". Read the answers carefully.'
  result 'The file was updated.'
} > "$T/s.jsonl"

out=$(bash "$script" "$T/s.jsonl")
eq "answer lines" "$(printf '%s\n' "$out" | jq -sc '[.[] | select(.kind == "answer") | .line]')" '[1,2,3]'
echo "ok each dialog-answer wording is an answer, a free-text one included"
eq "event count" "$(printf '%s\n' "$out" | jq -s length)" 3
echo "ok an ordinary tool result is no event"
