#!/bin/sh
# Build both kernels and get a short answer. Needs gh, signed in.
#   scripts/ci.sh build [branch] [input=value...]   start both builds
#   scripts/ci.sh wait  [branch]                    wait (up to 9 min), then report
#   scripts/ci.sh report [branch]                   newest run of each kernel
set -eu
R="repos/${OX_REPO:-ox1d3x3/Op13_Susfs_kernel}"
cmd="${1:-report}"; br="${2:-main}"; [ $# -ge 2 ] && shift 2 || shift $#
runs() { gh api "$R/actions/runs?branch=$br&event=workflow_dispatch&per_page=20" --jq \
  '[.workflow_runs[]|select(.name|startswith("OP13 "))]|group_by(.name)[]|max_by(.run_number)|"\(.id)|\(.status)|\(.conclusion)|\(.name) #\(.run_number)"'; }
report() {
  runs | while IFS='|' read -r id st con name; do
    echo "$name: $st $con  https://github.com/${R#repos/}/actions/runs/$id"
    [ "$st" = completed ] || continue
    for j in $(gh api "$R/actions/runs/$id/jobs" --jq '.jobs[].id'); do
      gh api "$R/check-runs/$j/annotations?per_page=50" --jq '.[]|select(.annotation_level!="notice" or .title=="Build")|"  [\(.annotation_level)] \(.title // ""): \(.message)"'
    done
  done
}
case "$cmd" in
  build)
    set -- "$@"; args=""; for a in "$@"; do args="$args -f inputs[${a%%=*}]=${a#*=}"; done
    for w in Build_ReSukiSU.yml "Build%20SukiSU_Ultra.yml"; do
      # shellcheck disable=SC2086
      gh api -X POST "$R/actions/workflows/$w/dispatches" -f ref="$br" $args
    done; echo "started on $br" ;;
  wait)
    n=0; while [ "$n" -lt 18 ] && runs | grep -qv '|completed|'; do n=$((n+1)); sleep 30; done; report ;;
  report) report ;;
  *) sed -n '2,5p' "$0"; exit 2 ;;
esac
