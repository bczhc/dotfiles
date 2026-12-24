#!/usr/bin/env bash
set -euo pipefail

jq -rs '
  def fmt_num:
    (. // 0) |
    if . >= 1000000 then
      ((. / 100000 | round) / 10 | tostring) + "M"
    elif . >= 10000 then
      ((. / 100 | round) / 10 | tostring) + "k"
    elif . >= 1000 then
      ((. / 10 | round) / 100 | tostring) + "k"
    else
      (floor | tostring)
    end;

  def fmt_pct:
    (. // 0) | ((. * 10 | round) / 10 | tostring) + "%";

  def fmt_usd:
    (. // 0) |
    if . < 0.01 then
      ((. * 10000 | round) / 10000 | tostring)
    else
      ((. * 100 | round) / 100 | tostring)
    end;

  (.[0] // {}) as $d |
  ($d.context_window // {}) as $cw |
  ($cw.total_input_tokens // 0) as $in_tot |
  ($cw.total_output_tokens // 0) as $out_tot |
  ($in_tot + $out_tot) as $sum_tot |
  ($cw.context_window_size // 0) as $win_size |
  ($cw.used_percentage // 0) as $used_pct |
  ($cw.current_usage // null) as $cur |
  ($d.cost // null) as $cost |

  "\u001b[2m" as $dim |
  "\u001b[0m" as $rst |
  "\u001b[36m" as $cyan |
  "\u001b[32m" as $green |
  "\u001b[33m" as $yellow |
  "\u001b[31m" as $red |
  "\u001b[35m" as $magenta |

  (if $used_pct >= 80 then $red elif $used_pct >= 50 then $yellow else $green end) as $pct_col |

  [
    ($dim + "Tokens " + $rst
      + $dim + "in:" + $rst + $cyan + ($in_tot | fmt_num) + $rst
      + " " + $dim + "out:" + $rst + $green + ($out_tot | fmt_num) + $rst
      + " " + $dim + "sum:" + $rst + ($sum_tot | fmt_num)),

    (if $cur != null then
      ($dim + "Last " + $rst
        + $dim + "in:" + $rst + (($cur.input_tokens // 0) | fmt_num)
        + (if ($cur.cache_read_input_tokens // 0) > 0 then
            " " + $dim + "cache:" + $rst + $magenta + ($cur.cache_read_input_tokens | fmt_num) + $rst
          else "" end)
        + " " + $dim + "out:" + $rst + (($cur.output_tokens // 0) | fmt_num))
    else empty end),

    (if $win_size > 0 then
      ($dim + "Ctx " + $rst + $pct_col + ($used_pct | fmt_pct) + $rst + $dim + "/" + ($win_size | fmt_num) + $rst)
    else empty end),

    (if ($cost != null and ($cost.total_usd // 0) > 0) then
      ($dim + "Est " + $rst + $yellow + "~$" + ($cost.total_usd | fmt_usd) + $rst)
    else empty end)
  ] | join(" " + $dim + "│" + $rst + " ")
' 2>/dev/null || echo "Tokens: --"
