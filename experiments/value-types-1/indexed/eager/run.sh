L=$1; for f in *.llmll; do $L --time-limit 60 verify $f > o 2>&1; echo "$f $? | $(/usr/bin/grep -E '✅|❌|unchecked|fell back' o | head -3 | tr '\n' ' ' | cut -c1-330)"; done
