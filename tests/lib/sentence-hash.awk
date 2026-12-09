# Prints "<hash> <FILENAME>" for every sentence of 24 or more characters in
# the input (tests/unit/no-prompt-text.test.sh). A sentence ends at . ! ? : ;
# a quote, an equals sign, a bracket or a line end; a literal \n in a string
# counts as a line end, and case, other punctuation and spacing are ignored,
# so a prompt pasted into a code string, a YAML block or a Markdown file
# hashes the same. The hash is a 32-bit djb2
# over the normalized bytes (run with LC_ALL=C).
BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i }
{
  line = tolower($0)
  gsub(/\\n/, ".", line)
  n = split(line, part, /[.!?:;"'`=()<>{}]|\[|\]/)
  for (k = 1; k <= n; k++) {
    s = part[k]
    gsub(/[^a-z0-9\200-\377]+/, " ", s)
    sub(/^ +/, "", s); sub(/ +$/, "", s)
    if (length(s) < 24) continue
    h = 5381
    m = length(s)
    for (j = 1; j <= m; j++) h = (h * 33 + ord[substr(s, j, 1)]) % 4294967296
    print h, FILENAME
  }
}
