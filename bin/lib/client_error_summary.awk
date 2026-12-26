BEGIN {
  FS = "\t"
  print "Status\tMethod\tCount\tTop Path (count)"
}

# 入力はステータス・メソッド別に件数降順、同数ならパスの C ロケール順。
{
  if ($1 != status || $2 != method) {
    flush_summary()
    status = $1
    method = $2
    top_path = $3
    top_count = $4
    total = 0
  }
  total += $4
}

END { flush_summary() }

function flush_summary() {
  if (status != "") {
    printf "%s\t%s\t%.0f\t%s (%s)\n", status, method, total, top_path, top_count
  }
}
