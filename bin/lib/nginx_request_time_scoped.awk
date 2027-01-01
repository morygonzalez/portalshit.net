BEGIN {
  FS = OFS = "\t"
  split("public admin ai_generation all", scopes, " ")
  print "Scope", "Bucket", "Coverage", "Count", "Avg(ms)", "Med(ms)", "P95(ms)", "P99(ms)", "Max(ms)", "SlowCount", "SlowRate(%)", "SlowSum(ms)", "SlowAvg(ms)", "SlowMax(ms)" > summary
  print (daily ? "Date" : "Hour"), "Avg(ms)", "Med(ms)", "P95(ms)", "P99(ms)", "Max(ms)", "Count"
}

function classify(method, path) {
  if (method == "POST" && (path == "/admin/generated_tags" || path == "/admin/summaries"))
    return "ai_generation"
  return (path == "/admin" || path ~ /^\/admin\//) ? "admin" : "public"
}

function record(bucket, scope, seconds, slow,   key) {
  key = sprintf("%.17g", seconds)
  distribution[bucket][scope][key]++
  counts[bucket][scope]++
  sums[bucket][scope] += seconds
  if (slow) {
    slow_counts[bucket][scope]++
    slow_sums[bucket][scope] += seconds
    if (seconds > slow_maxima[bucket][scope]) slow_maxima[bucket][scope] = seconds
  }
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
  observed[bucket] = 1
  observed_days[day] = 1
  if ($0 ~ /upstream_response_time:-|request_uri:\/imageproxy\/|request_uri:\/api\/chat\// ||
      $0 ~ /request_uri:[^[:space:]]+\.(css|js|png|jpe?g|gif|svg|ico|woff2?|ttf|eot|map)(\?|\t)/)
    next

  if (raw !~ /^[0-9]+(\.[0-9]+)?/ || path !~ /^\//) {
    invalid++
    next
  }
  sub(/\?.*$/, "", path)
  scope = classify(method, path)
  seconds = raw + 0
  slow = raw ~ /^[0-9]+(\.[0-9]+)?$/ && seconds >= 0.5
  record(bucket, scope, seconds, slow)
  record(bucket, "all", seconds, slow)
  if (slow) {
    if (method == "" || method == "-") method = "(unknown)"
    if (status !~ /^[1-5][0-9][0-9]$/) status = "(unknown)"
    rank_key = status OFS method OFS path
    rank_count[scope][rank_key]++
    rank_count["all"][rank_key]++
    rank_sum[scope][rank_key] += seconds * 1000
    rank_sum["all"][rank_key] += seconds * 1000
    if (seconds > rank_max[scope][rank_key]) rank_max[scope][rank_key] = seconds
    if (seconds > rank_max["all"][rank_key]) rank_max["all"][rank_key] = seconds
  }
}

function emit(bucket, scope, coverage,   n,slow,keys,size,i,value,seen,lo,hi,p95,p99,metrics) {
  n = counts[bucket][scope]
  if (!n) {
    print scope, bucket, coverage, (coverage == "missing" ? "NA" : 0), "NA", "NA", "NA", "NA", "NA", (coverage == "missing" ? "NA" : 0), "NA", (coverage == "missing" ? "NA" : 0), "NA", "NA" > summary
    return
  }
  size = asorti(distribution[bucket][scope], keys, "@ind_num_asc")
  for (i = 1; i <= size; i++) {
    value = keys[i] + 0
    seen += distribution[bucket][scope][keys[i]]
    if (seen >= int((n+1)/2) && lo == "") lo = value
    if (seen >= int(n/2)+1 && hi == "") hi = value
    if (seen >= int((95*n+99)/100) && p95 == "") p95 = value
    if (seen >= int((99*n+99)/100) && p99 == "") p99 = value
  }
  metrics = sprintf("%.0f\t%.0f\t%.0f\t%.0f\t%.0f", sums[bucket][scope]/n*1000, (lo+hi)*500, p95*1000, p99*1000, value*1000)
  if (scope == "all") print bucket, metrics, n
  slow = slow_counts[bucket][scope] + 0
  printf "%s\t%s\t%s\t%d\t%s\t%d\t%.6f\t%.0f\t%s\t%s\n", scope, bucket, coverage, n, metrics, slow, 100*slow/n, slow_sums[bucket][scope]*1000, (slow ? sprintf("%.0f", slow_sums[bucket][scope]*1000/slow) : "NA"), (slow ? sprintf("%.0f", slow_maxima[bucket][scope]*1000) : "NA") > summary
}

END {
  if (invalid) {
    printf "Request time: %d malformed log rows\n", invalid > "/dev/stderr"
    exit 1
  }
  split(expected, expected_buckets, " ")
  for (i in expected_buckets) if (!(expected_buckets[i] in observed)) missing[expected_buckets[i]] = 1
  for (bucket in missing) observed[bucket] = 0
  size = asorti(observed, buckets, daily ? "@ind_str_desc" : "@ind_str_asc")
  for (i = 1; i <= size; i++) {
    bucket = buckets[i]
    for (s = 1; s <= 4; s++) {
      scope = scopes[s]
      emit(bucket, scope, observed[bucket] ? "observed" : "missing")
      if (!counts[bucket][scope]) continue
      counts["ALL"][scope] += counts[bucket][scope]
      sums["ALL"][scope] += sums[bucket][scope]
      slow_counts["ALL"][scope] += slow_counts[bucket][scope]
      slow_sums["ALL"][scope] += slow_sums[bucket][scope]
      if (slow_maxima[bucket][scope] > slow_maxima["ALL"][scope])
        slow_maxima["ALL"][scope] = slow_maxima[bucket][scope]
      for (key in distribution[bucket][scope])
        distribution["ALL"][scope][key] += distribution[bucket][scope][key]
    }
    delete distribution[bucket]
  }
  coverage = !length(observed_days) ? "missing" : (length(missing) ? "partial" : "observed")
  for (s = 1; s <= 4; s++) {
    scope = scopes[s]
    emit("ALL", scope, coverage)
    if (scope in rank_count)
      for (key in rank_count[scope])
        printf "%s\t%s\t%d\t%.0f\t%.0f\n", scope, key, rank_count[scope][key], rank_sum[scope][key]/rank_count[scope][key], rank_max[scope][key]*1000 > ranking
  }
}
