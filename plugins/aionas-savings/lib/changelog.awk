# aionas-savings: one release's notes from CHANGELOG.md (AIO-1150 What's new,
# AIO-1146 the update marker's release notes). Run with LC_ALL=C:
#   awk -v want=<version> -f changelog.awk CHANGELOG.md
# The format (the one CHANGELOG.md has used since 0.1.0):
#   ## <version> (<date>)            a release's section, up to the next "## "
#   - **Lead sentence.** more text   one item per bullet; the bold lead is the
#                                    item (else the bullet's first sentence)
#   <!-- he -->                      optional: the same items in Hebrew, as
#   - **...**                        bullets, up to <!-- /he --> or the
#   <!-- /he -->                     section's end
# Prints "item<TAB>text" (English) and "he<TAB>text" lines, at most 8 of each;
# text is plain (no **, no backticks, no control characters), at most 140
# characters, cut on a UTF-8 boundary. Exit 1 when the version has no section
# or the section has no item. The text is the plugin's own release notes: it
# never holds anything of the person.
function clean(s,   n, i, b, out, chars) {
  gsub(/[\001-\037\177]/, " ", s)
  gsub(/\*\*/, "", s)
  gsub(/`/, "", s)
  gsub(/  +/, " ", s)
  sub(/^ +/, "", s)
  sub(/ +$/, "", s)
  sub(/[.:;,]$/, "", s)
  n = length(s); out = ""; chars = 0
  for (i = 1; i <= n; i++) {
    b = ord[substr(s, i, 1)]
    if (b < 128 || b >= 192) { chars++; if (chars > 140) break }
    out = out substr(s, i, 1)
  }
  sub(/ +$/, "", out)
  return out
}
# The item of one bullet line (its "- " already taken off).
function lead(s,   k) {
  if (substr(s, 1, 2) == "**") {
    k = index(substr(s, 3), "**")
    if (k > 1) return clean(substr(s, 3, k - 1))
  }
  k = index(s, ". ")
  if (k > 0) s = substr(s, 1, k)
  return clean(s)
}
BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i; on = 0; he = 0; ne = 0; nh = 0 }
/^## / {
  if (on) exit
  v = $2
  if (v == want && (NF == 2 || $3 ~ /^\(/)) on = 1
  next
}
!on { next }
/^<!-- he -->[ \t]*$/ { he = 1; next }
/^<!-- \/he -->[ \t]*$/ { he = 0; next }
/^- / {
  t = lead(substr($0, 3))
  if (t == "") next
  if (he) { if (nh < 8) { printf "he\t%s\n", t; nh++ } }
  else if (ne < 8) { printf "item\t%s\n", t; ne++ }
}
END { exit (ne + nh) > 0 ? 0 : 1 }
