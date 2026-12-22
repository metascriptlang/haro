# Sourced by an agent's script, which names what only that agent knows. The arguments are the session id,
# or --hook to read it from the agent's hook JSON on stdin; its flags, or "" to take them from the pane;
# then the pane's command line.

resume() { exec "$HARO_SERVER_BIN" resume --pane "$HARO_PANE_ID" -- "$@"; }

forget() { exec "$HARO_SERVER_BIN" resume clear --pane "$HARO_PANE_ID"; }

among() {
	[ -n "$1" ] || return 1
	case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

plain() {
	case $1 in *[!A-Za-z0-9_.:/\\=-]*) return 1 ;; *) return 0 ;; esac
}

field() {
	printf '%s' "$told" | tr '\n\r\t' '   ' | grep -o "\"$1\" *: *\"[^\"]*\"" |
		head -n 1 | sed 's/.*"\([^"]*\)"$/\1/'
}

session=$1
flags=$2
shift 2

if [ "$session" = --hook ]; then
	told=$(cat)
	[ -z "$(field agent_id)" ] || exit 0
	session=$(field session_id)
	[ -n "$session" ] || session=$(field sessionId)
	[ -n "$session" ] || session=$(field conversationId)
	case $session in '' | *[!A-Za-z0-9_-]*) exit 0 ;; esac
	if [ "$(field hook_event_name)" = SessionEnd ]; then
		case $(field reason) in prompt_input_exit | logout) forget ;; *) exit 0 ;; esac
	fi
fi

if [ -n "$flags" ]; then
	set -f
	set -- $flags
	set +f
else
	while [ $# -gt 0 ]; do
		word=$1
		shift
		if is_agent "$word"; then break; fi
	done
	left=$#
	while [ "$left" -gt 0 ]; do
		word=$1
		shift
		left=$((left - 1))
		name=${word%%=*}
		if among "$name" "$one_shot"; then forget; fi
		if among "$name" "$left_out"; then
			if [ "$word" = "$name" ] && [ "$left" -gt 0 ]; then
				case $1 in -*) ;; *) shift; left=$((left - 1)) ;; esac
			fi
			continue
		fi
		case $word in -*) ;; *) continue ;; esac
		if among "$word" "$with_value" && [ "$left" -gt 0 ]; then
			if plain "$1"; then set -- "$@" "$word" "$1"; fi
			shift
			left=$((left - 1))
			continue
		fi
		if plain "$word"; then set -- "$@" "$word"; fi
	done
fi

if [ -n "$session" ]; then by_session "$@"; else by_last "$@"; fi
