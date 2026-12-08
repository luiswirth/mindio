#!/bin/sh
# Wires an Antigravity session (CLI or app) to its agent's IO, MindIO, as the
# hook of SessionStart and PreInvocation (hooks.json).
#
# The agent's IO is MINDIO where the session was started with one, else
# ~/.agents/mindio/antigravity-<conversation id>, made at the session's start.
# At its start, a CLI session (`agy`) gets a `resume` that brings it back where
# it has none, the session holds the asleep lock for as long as its harness
# process lives, and a new session is given `mindio brief`. Before each model
# invocation, what is new is taken in.

set -eu

input=$(cat)
field() { printf '%s' "$input" | jq -r ".$1 // \"\""; }
quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

event=$(field hookEventName)
conversation=$(field conversationId)
if [ -z "$conversation" ]; then
  printf '{}\n'
  exit 0
fi

mindio=${MINDIO:-$HOME/.agents/mindio/antigravity-$conversation}
export MINDIO="$mindio"

case "$event" in
SessionStart)
  (umask 077 && mkdir -p "$mindio/inbox/new" "$mindio/inbox/cur" "$mindio/inbox/tmp" \
    "$mindio/outbox/new" "$mindio/outbox/cur" "$mindio/outbox/tmp")

  # Only CLI sessions (`agy`) can be resumed from the command line; the desktop
  # app and IDE store conversations separately.
  transcript=$(field transcriptPath)
  cwd=$(field cwd)
  case "$transcript" in
  */antigravity-cli/*)
    if [ ! -s "$mindio/resume" ]; then
      printf "cd %s && agy -p --conversation %s 'You were woken: what is new is given to you as inbox items.'\n" \
        "$(quote "${cwd:-$HOME}")" "$(quote "$conversation")" >"$mindio/resume.tmp"
      mv "$mindio/resume.tmp" "$mindio/resume"
    fi
    ;;
  esac

  # The nearest ancestor that is `agy` itself, or else the language server of
  # the desktop app or IDE, whose end releases the asleep lock.
  pid=$PPID
  agy_pid=
  ls_pid=
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    case "$(ps -o comm= -p "$pid" 2>/dev/null || true)" in
    agy | */agy | .agy-wrapped | */.agy-wrapped)
      agy_pid=$pid
      break
      ;;
    language_server | */language_server)
      [ -n "$ls_pid" ] || ls_pid=$pid
      ;;
    esac
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ' || true)
  done
  owner=${agy_pid:-$ls_pid}
  if [ -n "$owner" ]; then
    mindio asleep --pid "$owner" </dev/null >/dev/null 2>&1 &
  fi

  waiting="While you idle, \`mindio wait\` as a background command wakes you as you are woken; run it again after it ends, and what is new is given to you with that call."
  if [ -s "$mindio/resume" ]; then
    waiting="$waiting Once your session has ended, a wake resumes it."
  fi
  context="$(mindio brief)

$waiting"
  jq -nc --arg msg "$context" '{injectSteps: [{systemMessage: {systemMessage: $msg}}]}'
  ;;
*)
  mindio take | jq -Rsc 'if length > 0 then {injectSteps: [{systemMessage: {systemMessage: .}}]} else {} end'
  ;;
esac
