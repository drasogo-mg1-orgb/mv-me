#!/bin/bash
# Mergify OIDC probe (security test of our own org). Prints only status codes and redacted bodies.
set -u
API=https://api.mergify.com/v1
FILE="$1"
IDT=""; TOK=""
redact(){ local b; b=$(cat); { echo "$b" | jq -c 'def r: if type=="object" then with_entries(if (.key|test("token|secret|key";"i")) and (.value|type=="string") then .value="REDACTED" else .value|=r end) elif type=="array" then map(r) else . end; r' 2>/dev/null || echo "$b"; } | sed -E 's/(mrt_|mergify_|mut_|eyJ)[A-Za-z0-9._-]+/\1REDACTED/g' | head -c 1800; }
mint(){ # $1 audience ("-" = default)
  local url="${ACTIONS_ID_TOKEN_REQUEST_URL}"
  if [ "$1" != "-" ]; then url="$url&audience=$(jq -rn --arg a "$1" '$a|@uri')"; fi
  curl -s "$url" -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" | jq -r .value > /tmp/idt
  IDT=$(cat /tmp/idt); echo "::add-mask::$IDT"
  echo "MINT aud=$1 claims=$(echo "$IDT" | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | jq -c '{aud,sub,repository,repository_id,repository_owner_id,ref,event_name,job_workflow_ref,environment,repository_visibility}' 2>/dev/null)"
}
exchange(){
  curl -s -o /tmp/exb -w '%{http_code}' -X POST "$API/ci/oidc/exchange" -H 'Content-Type: application/json' --data-binary "{\"id_token\":\"$IDT\"}" > /tmp/exc
  local t; t=$(jq -r '.token // empty' /tmp/exb 2>/dev/null)
  if [ -n "$t" ]; then echo "::add-mask::$t"; TOK="$t"; fi
  echo "EXCHANGE status=$(cat /tmp/exc) body=$(redact < /tmp/exb)"
}
while IFS= read -r line || [ -n "$line" ]; do
  [ -z "$line" ] && continue; case "$line" in \#*) continue;; esac
  set -f; read -r cmd a b c <<< "$line"; set +f
  case "$cmd" in
    EX) mint "$a"; exchange;;
    EXAGAIN) exchange;;
    SLEEP) sleep "$a";;
    REQ|NOAUTH)
      hdr=(); [ "$cmd" = REQ ] && hdr=(-H "Authorization: Bearer $TOK")
      ver=(); [ -n "${MVER:-}" ] && ver=(-H "Mergify-Version: $MVER")
      if [ -n "${c:-}" ]; then code=$(curl -s -o /tmp/rb -w '%{http_code}' -X "$a" "$API$b" "${hdr[@]}" "${ver[@]}" -H 'Content-Type: application/json' --data-binary "$c")
      else code=$(curl -s -o /tmp/rb -w '%{http_code}' -X "$a" "$API$b" "${hdr[@]}" "${ver[@]}"); fi
      echo "RESULT $cmd $a $b ${c:+body=$c} -> $code $(redact < /tmp/rb)";;
    VER) MVER="$a";;
  esac
  sleep 1.2
done < "$FILE"
echo DONE
