is_agent() {
	case $1 in pi | */pi) return 0 ;; *) return 1 ;; esac
}
one_shot='-p --print'
left_out='--session --continue -c --resume -r'
with_value='--model --provider --thinking'
by_session() { resume pi "$@" --session "$session"; }
by_last() { resume pi "$@" --continue; }

. "${0%/*}/common/record.sh"
