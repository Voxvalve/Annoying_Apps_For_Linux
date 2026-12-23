#!/bin/bash
# Stands in for zenity in the tests. Answers come from $AAL_ANS: lines "REGEX<TAB>EXIT CODE<TAB>OUTPUT",
# first match on the whole command line wins. Unknown questions answer yes. Everything is logged to $AAL_CALLS.
args="$*"
case " $args " in
  *" --progress "*) echo "PROGRESS ${args//$'\n'/ }" | cut -c1-200 >>"$AAL_CALLS"; while IFS= read -r l; do [[ "$l" == 100 ]] && break; [[ "$l" == "#"* ]] && printf '%s\n' "$l" >>"$AAL_CALLS.pui"; done; exit 0 ;;
esac
echo "DIALOG ${args//$'\n'/ }" >>"$AAL_CALLS"
while IFS=$'\t' read -r re rc out; do
  [[ -n "$re" ]] || continue
  if [[ "$args" =~ $re ]]; then [[ -n "$out" ]] && printf '%b\n' "$out"; exit "$rc"; fi
done <"$AAL_ANS"
exit 0
