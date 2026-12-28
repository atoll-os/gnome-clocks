#!/bin/sh
# with-null-sink.sh COMMAND...: runs it with a sound server of its own that plays
# into nothing, so what sounds can be counted and nobody hears it.
# Copyright (C) 2026  The Atoll authors
# SPDX-License-Identifier: GPL-2.0-or-later
for tool in pipewire pipewire-pulse wireplumber pactl; do
	command -v $tool > /dev/null || { echo "$tool is missing, skipped"; exit 77; }
done
XDG_RUNTIME_DIR=$(mktemp -d /tmp/clocks-sound.XXXXXX)
XDG_STATE_HOME=$XDG_RUNTIME_DIR
export XDG_RUNTIME_DIR XDG_STATE_HOME
unset PULSE_SERVER PIPEWIRE_REMOTE
pids=
trap 'kill $pids 2> /dev/null; wait; rm -rf "$XDG_RUNTIME_DIR"' EXIT
for server in pipewire pipewire-pulse wireplumber; do
	$server > "$XDG_RUNTIME_DIR/$server.log" 2>&1 &
	pids="$pids $!"
done
n=0
until pactl load-module module-null-sink sink_name=nothing > /dev/null 2>&1; do
	n=$((n + 1))
	[ $n -lt 50 ] || { cat "$XDG_RUNTIME_DIR"/*.log; echo "no sound server"; exit 1; }
	sleep 0.2
done
pactl set-default-sink nothing
"$@"
