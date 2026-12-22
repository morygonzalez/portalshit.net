BEGIN {
  FS = OFS = "\t"
  count = split("Googlebot Googlebot-Image Googlebot-News Googlebot-Video bingbot Applebot DuckDuckBot YandexBot Baiduspider Slurp ClaudeBot Claude-SearchBot Claude-User GPTBot OAI-SearchBot ChatGPT-User PerplexityBot Perplexity-User Amazonbot Bytespider Meta-ExternalAgent Meta-ExternalFetcher FacebookExternalHit CCBot AhrefsBot SemrushBot MJ12bot DotBot PetalBot Hatena-Favicon WPMU", names, " ")
  for (i = 1; i <= count; i++) {
    bot_names[tolower(names[i])] = names[i]
  }
}

function classify(user_agent, tokens, size, i) {
  size = split(tolower(user_agent), tokens, /[^a-z0-9_-]+/)
  for (i = 1; i <= size; i++) {
    if (tokens[i] in bot_names) return bot_names[tokens[i]]
  }
  if (tolower(user_agent) ~ /(bot|spider|crawler)([^a-z0-9_-]|$)/) return "Other bots"
  return ""
}

{
  if (!match($0, /(^|\t)time:/)) next
  day = substr($0, RSTART + RLENGTH, 10)
  if (day < start_date || day > end_date) next

  status = user_agent = ""
  for (i = 1; i <= NF; i++) {
    if ($i ~ /^status:/) status = substr($i, 8)
    if ($i ~ /^useragent:/) user_agent = substr($i, 11)
  }
  if (status !~ /^[1-5][0-9][0-9]$/) next

  bot = classify(user_agent)
  requests++
  if (bot != "") {
    bot_requests++
  } else if (user_agent ~ /^Mozilla\// && user_agent ~ /(Chrome|Chromium|CriOS|Firefox|FxiOS|Safari|Edg)\//) {
    browser_like++
  } else {
    other_requests++
  }
  if (bot == "") next

  total[bot]++
  statuses[bot, substr(status, 1, 1)]++
}

END {
  if (summary_file != "") {
    print "Category", "Total" > summary_file
    print "Detected bots", bot_requests+0 > summary_file
    print "Browser-like (unverified)", browser_like+0 > summary_file
    print "Other/unknown", other_requests+0 > summary_file
    print "ALL", requests+0 > summary_file
    close(summary_file)
  }
  for (bot in total) {
    print bot, total[bot], statuses[bot, 2]+0, statuses[bot, 3]+0, statuses[bot, 4]+0, statuses[bot, 5]+0
  }
}
