BEGIN {
  FS = OFS = "\t"
  print (daily ? "Date" : "Hour"), "Avg(ms)", "Med(ms)", "P95(ms)", "P99(ms)", "Max(ms)", "Count"
}

{
  timestamp = raw = method = path = status = ""
  for (i = 1; i <= NF; i++) {
    if ($i ~ /^time:/) timestamp = substr($i, 6)
    else if ($i ~ /^upstream_response_time:/) raw = substr($i, 24)
    else if ($i ~ /^request_method:/) method = substr($i, 16)
    else if ($i ~ /^request_uri:/) path = substr($i, 13)
    else if ($i ~ /^status:/) status = substr($i, 8)
  }
  if (timestamp !~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:/) {
    invalid++
    next
  }
  day = substr(timestamp, 1, 10)
  bucket = daily ? day : substr(timestamp, 12, 2) ":00"
  if ($0 ~ /upstream_response_time:-|request_uri:\/imageproxy\/|request_uri:\/api\/chat\// ||
      $0 ~ /request_uri:[^[:space:]]+\.(css|js|png|jpe?g|gif|svg|ico|woff2?|ttf|eot|map)(\?|\t)/)
    next

  sub(/\?.*$/, "", path)
  if (path == "/admin" || path ~ /^\/admin\//) next
  if (raw !~ /^[0-9]+(\.[0-9]+)?/ || path !~ /^\//) {
    invalid++
    next
  }
  seconds = raw + 0
  distribution[bucket][sprintf("%.17g", seconds)]++
  counts[bucket]++
  sums[bucket] += seconds
  slow = raw ~ /^[0-9]+(\.[0-9]+)?$/ && seconds >= 0.5
  if (slow) {
    if (method == "" || method == "-") method = "(unknown)"
    if (status !~ /^[1-5][0-9][0-9]$/) status = "(unknown)"
    rank_key = status OFS method OFS path
    rank_count[rank_key]++
    rank_sum[rank_key] += seconds * 1000
    if (seconds > rank_max[rank_key]) rank_max[rank_key] = seconds
  }
}

function emit(bucket,   n,keys,size,i,value,seen,lo,hi,p95,p99) {
  n = counts[bucket]
  size = asorti(distribution[bucket], keys, "@ind_num_asc")
  for (i = 1; i <= size; i++) {
    value = keys[i] + 0
    seen += distribution[bucket][keys[i]]
    if (seen >= int((n+1)/2) && lo == "") lo = value
    if (seen >= int(n/2)+1 && hi == "") hi = value
    if (seen >= int((95*n+99)/100) && p95 == "") p95 = value
    if (seen >= int((99*n+99)/100) && p99 == "") p99 = value
  }
  printf "%s\t%.0f\t%.0f\t%.0f\t%.0f\t%.0f\t%d\n", bucket, sums[bucket]/n*1000, (lo+hi)*500, p95*1000, p99*1000, value*1000, n
}

END {
  if (invalid) {
    printf "Request time: %d malformed log rows\n", invalid > "/dev/stderr"
    exit 1
  }
  size = asorti(counts, buckets, daily ? "@ind_str_desc" : "@ind_str_asc")
  for (i = 1; i <= size; i++) {
    bucket = buckets[i]
    emit(bucket)
    counts["ALL"] += counts[bucket]
    sums["ALL"] += sums[bucket]
    for (key in distribution[bucket])
      distribution["ALL"][key] += distribution[bucket][key]
    delete distribution[bucket]
  }
  if (size) emit("ALL")
  for (key in rank_count)
    printf "%s\t%d\t%.0f\t%.0f\n", key, rank_count[key], rank_sum[key]/rank_count[key], rank_max[key]*1000 > ranking
}
