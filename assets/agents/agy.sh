is_agent() {
	case $1 in agy | */agy) return 0 ;; *) return 1 ;; esac
}
one_shot='-p --print --prompt'
left_out='-c --continue --conversation'
with_value='--model --mode --effort --agent --project --settings --add-dir --log-file'
by_session() { resume agy "$@" --conversation "$session"; }
by_last() { resume agy "$@" --continue; }

. "${0%/*}/common/record.sh"
