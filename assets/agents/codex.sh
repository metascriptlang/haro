is_agent() {
	case $1 in codex | */codex) return 0 ;; *) return 1 ;; esac
}
one_shot=''
left_out='resume --last'
with_value='--model -m --profile -p --sandbox -s --cd -C'
by_session() { resume codex resume "$@" "$session"; }
by_last() { resume codex resume "$@" --last; }

. "${0%/*}/common/record.sh"
