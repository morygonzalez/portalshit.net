BEGIN { FS = "\t" }

function record_slow(   i, status, method, path, time, key, ms) {
  for (i = 1; i <= NF; i++) {
    if ($i ~ /^status:/) status = substr($i, 8)
    else if ($i ~ /^request_method:/) method = substr($i, 16)
    else if ($i ~ /^request_uri:/) path = substr($i, 13)
    else if ($i ~ /^upstream_response_time:/) time = substr($i, 24)
  }

  if (time !~ /^[0-9]+(\.[0-9]+)?$/ || time + 0 < 0.5) return
  ms = time * 1000
  sub(/\?.*$/, "", path)
  if (path == "" || path == "-") path = "(unknown)"
  if (method == "" || method == "-") method = "(unknown)"
  if (status !~ /^[1-5][0-9][0-9]$/) status = "(unknown)"

  key = status "\t" method "\t" path
  slow_count[key]++
  slow_sum[key] += ms
  if (ms > slow_max[key]) slow_max[key] = ms
}

{ record_slow() }

END {
  for (slow_key in slow_count) {
    printf "%s\t%d\t%.0f\t%.0f\n", slow_key, slow_count[slow_key], slow_sum[slow_key] / slow_count[slow_key], slow_max[slow_key] > slow_file
  }
  close(slow_file)
}
