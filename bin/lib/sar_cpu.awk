function value(column, v) {
  if (column < 1 || column > NF) return "NA"
  v = $column
  return v ~ /^[0-9]+(\.[0-9]+)?$/ ? v : "NA"
}

BEGIN { user = sys = idle = iowait = steal = "NA" }

$1 ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/ {
  if ($0 ~ /LINUX RESTART/) {
    user = sys = idle = iowait = steal = "NA"
    delete columns
    cpu_col = 0
    next
  }
  for (i = 2; i <= NF; i++) {
    if ($i == "CPU") {
      delete columns
      cpu_col = i
      for (j = i + 1; j <= NF; j++) columns[$j] = j
      next
    }
  }
  if (cpu_col && $cpu_col == "all") {
    user = value(columns["%user"])
    sys = value(columns["%system"])
    idle = value(columns["%idle"])
    iowait = value(columns["%iowait"])
    steal = value(columns["%steal"])
  }
}

END { print user, sys, idle, iowait, steal }
