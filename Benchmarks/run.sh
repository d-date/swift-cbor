#!/usr/bin/env bash
# Runs every benchmark in its own process and prints p50 wall clock, mallocs, bytes allocated,
# peak resident memory, instructions, retains, releases and object allocations per benchmark,
# then the geometric mean over decode and encode of workloads 1-5.
#   ./run.sh                    all libraries, REPEAT=3 alternating sweeps, median of the sweeps
#   ./run.sh 'swift-cbor'       only benchmarks whose name matches this regex
#   REPEAT=5 ./run.sh
set -euo pipefail
cd "$(dirname "$0")"

pattern="${1:-.}"
repeat="${REPEAT:-3}"
out="${OUT:-$(mktemp -d)}"
mkdir -p "$out"

names=$(swift package benchmark list 2>/dev/null | grep -E '^[0-9]+[ab]?-[A-Za-z0-9-]+/(decode|encode|deterministic|lookup)/' | grep -E "$pattern")

: >"$out/samples.tsv"
for sweep in $(seq "$repeat"); do
  order="$names"
  if [ $((sweep % 2)) -eq 0 ]; then
    order=$(awk '{ line[NR] = $0 } END { for (i = NR; i > 0; i--) print line[i] }' <<<"$names")
  fi
  for name in $order; do
    log="$out/run.log"
    swift package --allow-writing-to-directory "$out" benchmark --quiet --filter "$name" \
      --format influx --time-units nanoseconds --path "$out" >"$log" 2>&1 || {
      echo "FAILED: $name" >&2
      cat "$log" >&2
      exit 1
    }
    work=$(grep -a '^work ' "$log" | tail -1)
    runs=$(sed -n 's/.* runs=\([0-9]*\) .*/\1/p' <<<"$work")
    errors=$(sed -n 's/.* errors=\([0-9]*\)$/\1/p' <<<"$work")
    if [ -z "$runs" ] || [ "$runs" -eq 0 ] || [ "$errors" != 0 ]; then
      echo "NO WORK OR ERRORS: $name: $work" >&2
      exit 1
    fi
    awk -F, -v name="$name" -v sweep="$sweep" -v runs="$runs" '
      NR > 2 && $10 == "50.0" {
        metric = $7
        if (metric == "Time(wallclock)") time = $11
        else if (metric == "Malloc(total)") mallocs = $11
        else if (metric == "Malloc(bytestotal)") bytes = $11
        else if (metric == "Memory(residentpeak)") rss = $11
        else if (metric == "Instructions") instructions = $11
        else if (metric == "Retains") retains = $11
        else if (metric == "Releases") releases = $11
        else if (metric == "Objectallocs") objects = $11
      }
      END { print name "\t" sweep "\t" time "\t" mallocs "\t" bytes "\t" rss "\t" runs "\t" instructions "\t" retains "\t" releases "\t" objects }
    ' "$out/Current_run.influx.csv" >>"$out/samples.tsv"
  done
done

awk -F'\t' '
  function median(a, n,   i, j, t) {
    for (i = 2; i <= n; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
    return n % 2 ? a[(n + 1) / 2] : (a[n / 2] + a[n / 2 + 1]) / 2
  }
  {
    k = $1; c[k]++; t[k, c[k]] = $3; m[k, c[k]] = $4; b[k, c[k]] = $5; r[k, c[k]] = $6; runs[k] = $7; order[k] = NR
    ins[k, c[k]] = $8; ret[k, c[k]] = $9; rel[k, c[k]] = $10; obj[k, c[k]] = $11
  }
  END {
    for (k in c) {
      n = c[k]
      for (i = 1; i <= n; i++) a[i] = t[k, i]; time[k] = median(a, n)
      lo[k] = a[1]; hi[k] = a[n]
      for (i = 1; i <= n; i++) a[i] = m[k, i]; mal[k] = median(a, n)
      for (i = 1; i <= n; i++) a[i] = b[k, i]; byt[k] = median(a, n)
      for (i = 1; i <= n; i++) a[i] = r[k, i]; rss[k] = median(a, n)
      for (i = 1; i <= n; i++) a[i] = ins[k, i]; instr[k] = median(a, n)
      for (i = 1; i <= n; i++) a[i] = ret[k, i]; retains[k] = median(a, n)
      for (i = 1; i <= n; i++) a[i] = rel[k, i]; releases[k] = median(a, n)
      for (i = 1; i <= n; i++) a[i] = obj[k, i]; objects[k] = median(a, n)
    }
    n = 0
    for (k in c) names[++n] = k
    for (i = 2; i <= n; i++) { v = names[i]; for (j = i - 1; j >= 1 && names[j] > v; j--) names[j + 1] = names[j]; names[j + 1] = v }
    printf "%-44s %12s %12s %9s %12s %9s %12s %9s %9s %9s\n", "benchmark", "p50 ns", "range ns", "mallocs", "bytes", "peak MiB", "instructions", "retains", "releases", "objects"
    for (i = 1; i <= n; i++) {
      k = names[i]
      printf "%-44s %12d %6d-%-6d %9d %12d %9.1f %12d %9d %9d %9d\n", k, time[k], lo[k], hi[k], mal[k], byt[k], rss[k] / 1048576, instr[k], retains[k], releases[k], objects[k]
      split(k, p, "/")
      if ((p[2] == "decode" || p[2] == "encode") && p[1] ~ /^[1-5][ab]?-/) {
        lib = p[3]; gm[lib] += log(time[k]); gc[lib]++; gmal[lib] += mal[k]; gbytes[lib] += byt[k]
      }
    }
    print ""
    printf "%-14s %6s %14s %12s %16s\n", "library", "n", "geomean p50 ns", "total mallocs", "total bytes"
    for (lib in gm) printf "%-14s %6d %14.0f %12d %16d\n", lib, gc[lib], exp(gm[lib] / gc[lib]), gmal[lib], gbytes[lib]
  }
' "$out/samples.tsv"
echo "samples: $out/samples.tsv"
