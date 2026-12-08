# aionas-savings: the GET /enroll/v1/savings/policy answer, flattened by
# json.awk, -> the policy cache (load with: awk -f time.awk -f policy.awk).
#   V 1
#   F <fetched epoch>
#   M <method> <on|off> <required> <self_override> <self_release> <released>
#   P <method> <param path> <type> <raw value>
#   O <method> <status> <from epoch|0> <until epoch|0> <id>
#   C <capability>          (AIO-1077: what the gateway accepts, from
#                            "capabilities"; an older gateway sends none)
#   R <switch> <1|0>        (AIO-1151, wave 34: the per-person rollout
#                            switches, from "rollout"; only a JSON boolean
#                            counts, anything else is no row = off)
#   Q <section> <prompt_id> <s|n> <version>
#                           (AIO-1169, wave 34.1: the savings prompts the
#                            gateway serves this person, from "prompts" (or
#                            "savings_prompts"): ids and versions only, never
#                            the text; the first entry of a section wins, a
#                            malformed entry is no row)
# (tab separated; flags are 1/0). Methods outside the catalog and malformed
# rows are skipped. Exit 2 (write nothing) when there is no methods array.
BEGIN {
  FS = "\t"
  nm = split(methods, ml, " "); for (k = 1; k <= nm; k++) known[ml[k]] = 1
  split("self requested approved declined released", sl, " "); for (k in sl) okstatus[sl[k]] = 1
}
{
  p = $1; t = $2; v = $3
  if (p == "methods" && t == "a") have = 1
  np = split(p, seg, ".")
  if (seg[1] == "methods" && np >= 3) {
    n = seg[2]; f = seg[3]; mi[n] = 1
    if (np == 3) mv[n, f] = (t == "s" || t == "b") ? v : "\001"
    else if (f == "params" && (t == "s" || t == "n" || t == "b")) {
      key = seg[4]; for (k = 5; k <= np; k++) key = key "." seg[k]
      pc[n]++; pk[n, pc[n]] = key; pt[n, pc[n]] = t; pv[n, pc[n]] = v
    }
  } else if (seg[1] == "capabilities" && np == 2 && t == "s" && v ~ /^[a-z][a-z0-9_]*$/ && length(v) <= 64) {
    if (!(v in capseen)) { capseen[v] = 1; cap[++ncap] = v }
  } else if (seg[1] == "rollout" && np == 2 && t == "b" && (v == "true" || v == "false") && seg[2] ~ /^[a-z][a-z0-9_]*$/ && length(seg[2]) <= 64) {
    if (!(seg[2] in roseen)) { roseen[seg[2]] = 1; ro[++nro] = seg[2] }
    rv[seg[2]] = (v == "true") ? 1 : 0
  } else if ((seg[1] == "prompts" || seg[1] == "savings_prompts") && np == 3 && seg[2] ~ /^[0-9]+$/) {
    n = seg[1] "." seg[2]
    if (!(n in qseen)) { qseen[n] = 1; qi[++nq] = n }
    if (seg[3] == "version" && (t == "s" || t == "n")) { qv[n] = v; qt[n] = t }
    else if (t == "s") qf[n, seg[3]] = v
  } else if (seg[1] == "overrides" && np == 3) {
    n = seg[2]; oi[n] = 1; ov[n, seg[3]] = (t == "s") ? v : ""
  }
}
function flag(x) { return x == "true" ? 1 : (x == "false" ? 0 : -1) }
END {
  if (!have) exit 2
  print "V\t1"
  print "F\t" now
  for (n in mi) {
    id = mv[n, "method_id"]; st = mv[n, "state"]
    if (!(id in known) || (st != "on" && st != "off")) continue
    rq = flag(mv[n, "required"]); so = flag(mv[n, "self_override_allowed"]); sr = flag(mv[n, "self_release_allowed"])
    rl = ((n, "released") in mv) ? flag(mv[n, "released"]) : 0
    if (rq < 0 || so < 0 || sr < 0 || rl < 0) continue
    print "M\t" id "\t" st "\t" rq "\t" so "\t" sr "\t" rl
    for (k = 1; k <= pc[n]; k++) print "P\t" id "\t" pk[n, k] "\t" pt[n, k] "\t" pv[n, k]
  }
  for (n in oi) {
    id = ov[n, "method_id"]; st = ov[n, "status"]; oid = ov[n, "id"]
    if (!(id in known) || !(st in okstatus)) continue
    if (oid !~ /^[A-Za-z0-9_.:-]+$/) oid = "-"
    fr = (ov[n, "from_at"] == "") ? 0 : epoch(ov[n, "from_at"])
    un = (ov[n, "until_at"] == "") ? 0 : epoch(ov[n, "until_at"])
    if (fr == "" || un == "") continue
    print "O\t" id "\t" st "\t" fr "\t" un "\t" oid
  }
  for (k = 1; k <= ncap; k++) print "C\t" cap[k]
  for (k = 1; k <= nro; k++) print "R\t" ro[k] "\t" rv[ro[k]]
  for (k = 1; k <= nq; k++) {
    n = qi[k]; sec = qf[n, "section"]; id = qf[n, "prompt_id"]; ver = qv[n]
    if (sec !~ /^[a-z][a-z0-9_]*$/ || length(sec) > 32 || (sec in qsec)) continue
    if (id !~ /^[a-z0-9][a-z0-9_.-]*$/ || id ~ /\.\./ || length(id) > 64) continue
    if (ver !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ || length(ver) > 32) continue
    qsec[sec] = 1
    print "Q\t" sec "\t" id "\t" qt[n] "\t" ver
  }
}
