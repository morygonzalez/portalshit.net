BEGIN { FS = "\t" }

{
  path = ""
  status = ""
  method = ""
  for (i = 1; i <= NF; i++) {
    if ($i ~ /^request_uri:/) {
      path = $i
      sub(/^request_uri:/, "", path)
    } else if ($i ~ /^request_method:/) {
      method = substr($i, length("request_method:") + 1)
    } else if ($i ~ /^status:/) {
      status = $i
      sub(/^status:/, "", status)
    }
  }

  if (status !~ /^[45][0-9][0-9]$/) {
    next
  }

  detail_path = path
  sub(/\?.*$/, "", detail_path)
  if (detail_path == "" || detail_path == "-") detail_path = "(unknown)"
  if (method == "" || method == "-") method = "(unknown)"
  if (status ~ /^5/) {
    if (server_detail_file != "") server_detail_total[status "\t" method "\t" detail_path]++
    next
  }
  detail_total[status "\t" method "\t" detail_path]++

  if (status == "404") {
    if (path != "") not_found_path_total[path]++
  } else {
    if (path != "") other_path_total[path]++
  }
}

END {
  dump_simple(not_found_path_total, not_found_path_file)
  dump_simple(other_path_total, other_path_file)
  if (detail_file != "") {
    for (key in detail_total) {
      printf "%s\t%d\n", key, detail_total[key] > detail_file
    }
    close(detail_file)
  }
  if (server_detail_file != "") {
    for (key in server_detail_total) {
      printf "%s\t%d\n", key, server_detail_total[key] > server_detail_file
    }
    close(server_detail_file)
  }
}

# 並べ替えは呼び出し側の sort に任せる。
function dump_simple(total, out,   key) {
  for (key in total) {
    printf "%d %s\n", total[key], key > out
  }
  close(out)
}
