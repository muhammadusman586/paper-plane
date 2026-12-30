#!/bin/sh
set -eu
cd "$(dirname "$0")/../docs"
cat <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Install Paper Plane</title>
<style>
:root { color-scheme: light dark; --back: #f2f2f3; --card: #fffefd; --text: #1f2531; --soft: #5b6270; --line: #dcdde1; --key: #ffe58a; --ink: #252112; }
@media (prefers-color-scheme: dark) { :root { --back: #17181a; --card: #27282b; --text: #f3f3f4; --soft: #b3b7c0; --line: #3d3f44; --key: #ffd438; } }
* { box-sizing: border-box; }
body { margin: 0; padding: 40px 16px; background: var(--back); color: var(--text); font: 17px/1.55 -apple-system, system-ui, sans-serif; }
main { max-width: 720px; margin: auto; padding: 40px 48px; background: var(--card); border: 1px solid var(--line); border-radius: 18px; }
h1 { margin: 0 0 12px; font-size: 32px; line-height: 1.2; }
h2 { margin: 36px 0 10px; padding-top: 28px; border-top: 1px solid var(--line); font-size: 21px; line-height: 1.3; }
p { margin: 12px 0; }
ol { margin: 12px 0; padding-left: 28px; }
li { margin: 8px 0; padding-left: 4px; }
li::marker { color: var(--soft); font-weight: 600; }
strong { padding: 1px 6px; border-radius: 6px; background: var(--key); color: var(--ink); font-weight: 600; white-space: nowrap; }
code { font: 15px ui-monospace, monospace; overflow-wrap: anywhere; }
img { width: calc(50% - 8px); height: auto; margin: 12px 4px 8px 0; border: 1px solid var(--line); border-radius: 12px; }
.practice { max-width: 720px; margin: 0 auto 20px; padding: 16px 20px; border-radius: 12px; background: #b3303b; color: #fff; font-weight: 600; }
@media (max-width: 600px) { body { padding: 16px 10px; } main { padding: 24px 20px; } img { width: 100%; } }
@media print { body { padding: 0; background: #fff; font-size: 12pt; } main { border: 0; padding: 0; } }
</style>
</head>
<body>
HTML
if [ "${1:-}" = practice ]; then
  echo '<p class="practice">This is a practice copy for one Mac. It cannot reach a friend, so do not send it to anyone.</p>'
fi
echo '<main>'
awk '
function close_list() { if (listing) print "</ol>"; listing = 0 }
function wrap(text, mark, tag,   parts, n, i, out) {
  n = split(text, parts, mark)
  if (n % 2 == 0) { print "Unpaired mark in: " text > "/dev/stderr"; exit 1 }
  out = parts[1]
  for (i = 2; i <= n; i++) out = out (i % 2 ? "</" tag ">" : "<" tag ">") parts[i]
  return out
}
function inline(text) {
  gsub(/&/, "\\&amp;", text); gsub(/</, "\\&lt;", text); gsub(/>/, "\\&gt;", text)
  return wrap(wrap(text, "[*][*]", "strong"), "`", "code")
}
/^$/ { next }
/^# / { close_list(); print "<h1>" inline(substr($0, 3)) "</h1>"; next }
/^## / { close_list(); print "<h2>" inline(substr($0, 4)) "</h2>"; next }
/^[0-9]+\. / {
  if (!listing) print "<ol>"
  listing = 1
  sub(/^[0-9]+\. /, "")
  print "<li>" inline($0) "</li>"
  next
}
/^!\[[^]]*\]\([^)]*\)$/ {
  close_list()
  split($0, part, /[][()]/)
  file = part[4]
  print "<img alt=\"" part[2] "\" src=\"data:image/png;base64,"
  if (system("test -f \"" file "\" && base64 -i \"" file "\"")) { print "Missing " file > "/dev/stderr"; exit 1 }
  print "\">"
  next
}
{ close_list(); print "<p>" inline($0) "</p>" }
END { close_list() }
' INSTALL.md
echo '</main>'
echo '</body>'
echo '</html>'
