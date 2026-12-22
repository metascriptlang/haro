is_agent() {
	case $1 in opencode | */opencode) return 0 ;; *) return 1 ;; esac
}
one_shot='run'
left_out='--session -s --continue -c'
with_value='--model -m --agent'
by_session() { resume opencode "$@" --session "$session"; }
by_last() { resume opencode "$@" --continue; }

. "${0%/*}/common/record.sh"
