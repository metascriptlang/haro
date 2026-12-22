is_agent() {
	case $1 in claude | */claude | */@anthropic-ai/claude-code/*) return 0 ;; *) return 1 ;; esac
}
one_shot='-p --print'
left_out='--resume -r --continue -c --session-id --fork-session --from-pr'
with_value='--model --permission-mode --effort --agent --settings --add-dir --mcp-config --fallback-model'
by_session() { resume claude "$@" --resume "$session"; }
by_last() { resume claude "$@" --continue; }

. "${0%/*}/common/record.sh"
