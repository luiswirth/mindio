#!/bin/sh
# Wires a Codex session (CLI or the ChatGPT app's Codex) to its agent's IO,
# MindIO, as the hook of SessionStart, UserPromptSubmit and PostToolUse
# (hooks.json).
#
# The agent's IO is MINDIO where the session was started with one, else
# ~/.agents/mindio/codex-<session id>, made at the session's start. At its
# start, the session gets a `resume` that brings it back where it has none, the
# session holds the asleep lock for as long as its Codex process lives, and a
# new session is given `mindio brief`. At each prompt and after each tool call,
# what is new is taken in.

set -eu

input=$(cat)
field() { printf '%s' "$input" | jq -r ".$1 // \"\""; }
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

event=$(field hook_event_name)
session=$(field session_id)
[ -n "$session" ] || exit 0
mindio=${MINDIO:-$HOME/.agents/mindio/codex-$session}
export MINDIO="$mindio"

case "$event" in
SessionStart)
  (umask 077 && mkdir -p "$mindio/inbox/new" "$mindio/inbox/cur" "$mindio/inbox/tmp" \
    "$mindio/outbox/new" "$mindio/outbox/cur" "$mindio/outbox/tmp")
  cwd=$(field cwd)
  if [ ! -s "$mindio/resume" ]; then
    printf "cd %s && codex exec resume %s 'You were woken: what is new is given to you as inbox items.'\n" \
      "$(quote "${cwd:-$HOME}")" "$(quote "$session")" >"$mindio/resume.tmp"
    mv "$mindio/resume.tmp" "$mindio/resume"
  fi
  # The nearest ancestor that is Codex itself, the CLI or the app's server,
  # whose end ends the session.
  pid=$PPID
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    case "$(ps -o comm= -p "$pid" 2>/dev/null || true)" in
    codex | */codex) break ;;
    esac
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ' || true)
  done
  if [ -n "$pid" ] && [ "$pid" -gt 1 ]; then
    mindio asleep --pid "$pid" </dev/null >/dev/null 2>&1 &
  fi
  waiting="While you idle, \`mindio wait\` as a background command wakes you as you are woken; run it again after it ends, and what is new is given to you with that call. Once your session has ended, a wake resumes it."
  case "$(field source)" in
  startup) context="$(mindio brief)

$waiting" ;;
  *) context=$waiting ;;
  esac
  jq -nc --arg context "$context" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $context}}'
  ;;
*)
  mindio take | jq -Rsc --arg event "$event" 'select(length > 0) | {hookSpecificOutput: {hookEventName: $event, additionalContext: .}}'
  ;;
esac
