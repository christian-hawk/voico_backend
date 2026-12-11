#!/usr/bin/env bash
# Read-only checks for the media.voico.ai CDN in front of the production-voico OBS bucket.
#
# It only sends small GET requests (the first bytes of one video). It changes nothing anywhere.
# Signed links are never printed in full: the part after '?' is hidden in the output.
# Works with the old bash 3.2 that ships with macOS.
#
# Usage:
#   ./check-media-cdn.sh '<signed bucket link that works today>' ['<signed link that has expired>']
#
# Optional environment variables:
#   CDN_HOST=media.voico.ai          the new domain (default: media.voico.ai)
#   CDN_CNAME=<address the CDN gave> test the CDN BEFORE the IONOS CNAME exists:
#                                    connects to that address but still asks for media.voico.ai
#   PAGE_ORIGIN=https://<academy site> also compare CORS headers for that page
#
# Exit code 0 = every check passed. Anything else = do NOT switch the links yet.

set -u

CDN_HOST="${CDN_HOST:-media.voico.ai}"
CDN_CNAME="${CDN_CNAME:-}"
PAGE_ORIGIN="${PAGE_ORIGIN:-}"
SIGNED_URL="${1:-}"
EXPIRED_URL="${2:-}"

case "$SIGNED_URL" in
  http*://*\?*) ;;
  *) echo "Give a signed bucket link (including the part after '?') as the first argument." >&2; exit 2 ;;
esac

FAILS=0
pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }
info() { printf '  info  %s\n' "$1"; }
mask() { printf '%s' "${1%%\?*}?<query hidden>"; }

# Same link, only the host changed to the CDN domain.
to_cdn() { printf '%s' "$1" | sed -E "s#^https?://[^/]+#https://${CDN_HOST}#"; }

# curl to the bucket directly (no tricks)
c_orig() { curl -sS --globoff --max-time 30 "$@"; }
# curl to the CDN; before DNS exists, route media.voico.ai to the CDN's own address
c_cdn() {
  if [ -n "$CDN_CNAME" ]; then
    curl -sS --globoff --max-time 30 \
      --connect-to "${CDN_HOST}:443:${CDN_CNAME}:443" \
      --connect-to "${CDN_HOST}:80:${CDN_CNAME}:80" "$@"
  else
    curl -sS --globoff --max-time 30 "$@"
  fi
}
# status <c_orig|c_cdn> <url> [extra curl args] -> HTTP status of a small range request (000 = no answer)
status() { local fn=$1; shift; "$fn" -o /dev/null -w '%{http_code}' -H 'Range: bytes=0-1023' "$@" 2>/dev/null || true; }
# heads <c_orig|c_cdn> <url> [extra curl args] -> response headers of a small range request
heads()  { local fn=$1; shift; "$fn" -o /dev/null -D - -H 'Range: bytes=0-1023' "$@" 2>/dev/null || true; }
hdr()    { printf '%s' "$1" | tr -d '\r' | grep -i "^$2:" | tail -n1 | cut -d' ' -f2-; }
code_of(){ printf '%s' "$1" | tr -d '\r' | awk 'toupper($1) ~ /^HTTP/ {c=$2} END {print c}'; }
size_of(){ local r; r="$(hdr "$1" content-range)"; if [ -n "$r" ]; then echo "${r##*/}"; else hdr "$1" content-length; fi; }
is_ok()  { [ "$1" = "200" ] || [ "$1" = "206" ]; }

[ -n "$CDN_CNAME" ] && echo "Testing through ${CDN_CNAME} (before DNS). Public DNS is not used for ${CDN_HOST}."

CDN_URL="$(to_cdn "$SIGNED_URL")"
BASE="${CDN_URL%%\?*}"
PATH_PART="${BASE#https://${CDN_HOST}}"
# Break the signature: put extra text in front of any '...signature=' value (any capitalisation).
TAMPERED="$(printf '%s' "$CDN_URL" | sed -E 's/([?&][A-Za-z0-9_.-]*[Ss][Ii][Gg][Nn][Aa][Tt][Uu][Rr][Ee]=)/\1tampered/')"

echo
echo "1. The existing link still works directly on the bucket (nothing broken)"
ORIG_H="$(heads c_orig "$SIGNED_URL")"
ORIG_CODE="$(code_of "$ORIG_H")"
if is_ok "$ORIG_CODE"; then pass "bucket link -> $ORIG_CODE  ($(mask "$SIGNED_URL"))"
else fail "bucket link -> ${ORIG_CODE:-no answer}. Get a fresh signed link and run again."; fi

echo
echo "2. HTTPS certificate for ${CDN_HOST}"
if c_cdn -o /dev/null "https://${CDN_HOST}/" 2>/dev/null; then
  pass "certificate is valid and trusted for ${CDN_HOST}"
else
  fail "HTTPS to ${CDN_HOST} failed (certificate wrong or missing, or the CDN is not reachable)"
fi
CERT="$(echo | openssl s_client -connect "${CDN_CNAME:-$CDN_HOST}:443" -servername "$CDN_HOST" 2>/dev/null \
        | openssl x509 -noout -subject -issuer -enddate 2>/dev/null)"
if [ -n "$CERT" ]; then printf '%s\n' "$CERT" | while IFS= read -r l; do info "$l"; done; fi

echo
echo "3. http:// sends people to https://"
REDIR="$(c_cdn -o /dev/null -w '%{http_code} %{redirect_url}' "http://${CDN_HOST}${PATH_PART}" 2>/dev/null || true)"
case "$REDIR" in
  30[1278]\ https://*) pass "redirect: ${REDIR%% *} -> https" ;;
  *) fail "no redirect to https (got: ${REDIR:-no answer})" ;;
esac

echo
echo "4. The signed link through the CDN plays, and it is the same file as on the bucket"
c_cdn -o /dev/null -H 'Range: bytes=0-1023' "$CDN_URL" 2>/dev/null || true   # first request fills the CDN cache
CDN_H="$(heads c_cdn "$CDN_URL")"
CDN_CODE="$(code_of "$CDN_H")"
if is_ok "$CDN_CODE"; then pass "CDN link -> $CDN_CODE  ($(mask "$CDN_URL"))"
else fail "CDN link -> ${CDN_CODE:-no answer}. Check: URL parameters kept, origin host = bucket address, origin is the bucket."; fi
O_SIZE="$(size_of "$ORIG_H")"; C_SIZE="$(size_of "$CDN_H")"
if [ -n "$O_SIZE" ] && [ "$O_SIZE" = "$C_SIZE" ]; then pass "same file size (${O_SIZE} bytes)"
else fail "file size differs: bucket '${O_SIZE}' vs CDN '${C_SIZE}'"; fi
O_ET="$(hdr "$ORIG_H" etag)"; C_ET="$(hdr "$CDN_H" etag)"
if [ -n "$O_ET" ] && [ "$O_ET" = "$C_ET" ]; then pass "same ETag"
else info "ETag bucket '${O_ET}' vs CDN '${C_ET}' (a different ETag alone is not an error)"; fi
info "Content-Type bucket '$(hdr "$ORIG_H" content-type)' vs CDN '$(hdr "$CDN_H" content-type)'"
for h in x-cache x-hcs-proxy-type age via cache-control; do
  v="$(hdr "$CDN_H" "$h")"; [ -n "$v" ] && info "$h: $v"
done

echo
echo "5. Jumping inside the video works (range request)"
RC="$(c_cdn -o /dev/null -w '%{http_code}' -H 'Range: bytes=1000-1999' "$CDN_URL" 2>/dev/null || true)"
if [ "$RC" = "206" ]; then pass "range request -> 206"
else fail "range request -> ${RC:-no answer} (expected 206: turn on range requests on the CDN)"; fi

echo
echo "6. The video is NOT given out without a valid signature (most important check)"
#    The file is now in the CDN cache from step 4. If the CDN ignored the query string,
#    or read the bucket with its own key, these would hand the video to anyone.
check_refused() {
  local name="$1" url="$2" c
  c="$(status c_cdn "$url")"
  if is_ok "$c"; then
    fail "${name} -> $c  THE VIDEO IS PUBLIC. Stop: set the CDN to keep all URL parameters and turn OFF private-bucket access."
  elif [ "$c" = "000" ] || [ -z "$c" ]; then
    fail "${name} -> no answer"
  else
    pass "${name} -> $c (refused)"
  fi
}
check_refused "no query string" "$BASE"
check_refused "unrelated query string" "${BASE}?x=1"
if [ "$TAMPERED" != "$CDN_URL" ]; then check_refused "changed signature" "$TAMPERED"
else info "could not find a 'signature' parameter in the link, skipped the changed-signature check"; fi
if [ -n "$EXPIRED_URL" ]; then
  c="$(status c_cdn "$(to_cdn "$EXPIRED_URL")")"
  if is_ok "$c"; then fail "expired link -> $c (still works: the CDN ignores the signature or keeps copies too long)"
  else pass "expired link -> $c (refused)"; fi
else
  info "no expired link given, skipped (pass one as 2nd argument; it must never have been opened via the CDN)"
fi

if [ -n "$PAGE_ORIGIN" ]; then
  echo
  echo "7. CORS headers for ${PAGE_ORIGIN} are the same as today"
  a="$(hdr "$(heads c_orig "$SIGNED_URL" -H "Origin: ${PAGE_ORIGIN}")" access-control-allow-origin)"
  b="$(hdr "$(heads c_cdn "$CDN_URL" -H "Origin: ${PAGE_ORIGIN}")" access-control-allow-origin)"
  if [ "$a" = "$b" ]; then pass "Access-Control-Allow-Origin bucket='${a}' CDN='${b}'"
  else fail "Access-Control-Allow-Origin differs: bucket='${a}' CDN='${b}'"; fi
fi

echo
if [ "$FAILS" -eq 0 ]; then
  echo "ALL CHECKS PASSED - safe to switch the links to ${CDN_HOST}."
else
  echo "${FAILS} CHECK(S) FAILED - do not switch the links yet."
fi
exit "$FAILS"
