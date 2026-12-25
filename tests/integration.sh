#!/bin/bash
# Integration test: install and run the built package the way FygoOS does, then
# check the socket, the port, External access, the desktop entry, the account,
# start and stop, the upgrade and the uninstall. Used by the CI; also runs in WSL.
#   tests/integration.sh [package.fpk]
# Not as root. Writes only in a folder made by mktemp -d, needs no network.
# Commands: curl, hostname, ss (iproute2), tar, gzip, md5sum.
# Ports that must be free:
#   12468  the port of the user (2468 in the package)
#   12469  a second one, for the port change
#   12470  held by another program
#   42468  cross-seed's own, fixed in cmd/common
set -u
APP=cross-seed PREFIX=/app/cross-seed PORT=12468 SHARE=cross-seed
PORT2=$((PORT + 1)) BUSY=$((PORT + 2)) INNER=42468
PKG="${1:-dist/cross-seed.fpk}"
[ "$(id -u)" -ne 0 ] || { echo "FAIL do not run this test as root"; exit 1; }
[ ! -e "/var/apps/$APP" ] || { echo "FAIL cross-seed is installed here: its data could be used"; exit 1; }
for c in curl hostname ss tar gzip md5sum; do command -v "$c" >/dev/null || { echo "FAIL command not found: $c"; exit 1; }; done
W="$(mktemp -d)" && [ -n "$W" ] && W="$(readlink -f -- "$W")" || exit 1
[[ "$W" =~ ^/[A-Za-z0-9._/-]+$ ]] || { echo "FAIL unexpected test folder '$W'"; exit 1; }
fails=0 passed=0 other=""

# In GitHub Actions, also show the failure on the run's page.
note() { [ -z "${GITHUB_ACTIONS:-}" ] || echo "::error::$(echo "$1" | head -c 3000 | sed 's/%/%25/g' | sed ':a;N;$!ba;s/\n/%0A/g')"; }
check() { # name, expected (regex), actual
  if [[ "$3" =~ ^($2)$ ]]; then
    echo "ok   $1 ($3)"; passed=$((passed + 1))
  else
    echo "FAIL $1: got '$3', want '$2'"; fails=$((fails + 1)); note "FAIL $1: got '$3', want '$2'"
  fi
}
yes_no() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
code() { curl -s -m 5 --noproxy '*' -o /dev/null -w '%{http_code}' "$@"; }
sock() { code --unix-socket "$W/app/app.sock" "$@"; }
# cross-seed serves its pages only to "Accept: text/html". With curl's own
# "Accept: */*" they answer 404: an upstream choice, not a fault of the package.
page() { code -H 'Accept: text/html' "$@"; }
sock_page() { sock -H 'Accept: text/html' "$@"; }
body() { curl -s -m 5 --noproxy '*' "$@"; }
sock_body() { body --unix-socket "$W/app/app.sock" "$@"; }
# The HTTP code, once it is the expected one, or the last one after 30 s (the
# gateway reads its settings again every 5 s).
wait_code() { # expected (regex), code, sock, page or sock_page, URL
  local c end=$((SECONDS + 30))
  while c="$("$2" "$3")"; [[ ! "$c" =~ ^($1)$ ]] && [ "$SECONDS" -lt "$end" ]; do sleep 0.2; done
  echo "$c"
}
# Never the passwords or keys of the test, even if a log holds them.
dump() {
  local f
  for f in "$W/err" "$W"/var/*.log "$W"/var/*.out; do
    [ -f "$f" ] || continue
    echo "--- ${f#"$W/"}"
    if [ -s "$W/secrets" ]; then tail -n 30 "$f" | grep -vFf "$W/secrets"; else tail -n 30 "$f"; fi
  done
}
# PIDs of the programs that run from the test folder.
running() {
  local e
  for e in /proc/[0-9]*/exe; do
    [[ "$(readlink "$e" 2>/dev/null)" == "$W"/app/* ]] && e="${e#/proc/}" && echo "${e%/exe}"
  done
}
cleanup() {
  local pid
  other_stop
  for pid in $(running); do kill -KILL "$pid" 2>/dev/null; done
  chmod -R u+rwX "$W" 2>/dev/null
  rm -rf "$W"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
listening() { yes_no grep -q . <<< "$(ss -Hltn "( sport = :$1 )" | tr -d ' ')"; }
# The addresses that listen on a port. Go shows all of them as "*" or, without
# IPv6, as "0.0.0.0".
addresses() { ss -Hltn "( sport = :$1 )" | while read -r _ _ _ a _; do echo "$a"; done | sort -u | tr '\n' ' '; }
# Another program that listens on a port: the gateway under another path, so that
# the scripts do not take it for ours.
other_start() { # port
  ln -f "$gw" "$W/other"
  printf 'port_access=false\nport=%s\n' "$1" > "$W/other.settings"
  "$W/other" -socket "$W/other.sock" -prefix /other -target 127.0.0.1:1 -settings "$W/other.settings" >/dev/null 2>&1 &
  other=$!
  for _ in {1..50}; do [ "$(listening "$1")" = yes ] && break; sleep 0.2; done
  check "another program listens on $1" "yes yes" "$(alive "$other") $(listening "$1")"
}
other_stop() { [ -z "$other" ] || { kill "$other"; wait "$other"; other=""; } 2>/dev/null; }

for p in "$PORT" "$PORT2" "$BUSY" "$INNER"; do
  [ "$(listening "$p")" = no ] || { echo "FAIL port $p is already used on this machine"; exit 1; }
done
mkdir -p "$W/pkg" "$W/app" "$W/var" "$W/home" "$W/tmp" "$W/share/$SHARE"
tar -xzf "$PKG" -C "$W/pkg" && tar -xzf "$W/pkg/app.tgz" -C "$W/app" || { echo "FAIL cannot extract $PKG"; exit 1; }
export TRIM_APPDEST="$W/app" TRIM_PKGVAR="$W/var" TRIM_TEMP_LOGFILE="$W/err" TRIM_APPNAME="$APP"
export TRIM_DATA_SHARE_PATHS="$W/share/$SHARE"
unset TRIM_APP_STATUS # set only for the upgrade
export HOME="$W/home" TMPDIR="$W/tmp" # to see what is written there
data="$W/share/$SHARE"
read -r lan _ <<< "$(hostname -I)"
[ -n "$lan" ] || { echo "FAIL this machine has no network address to test External access"; exit 1; }
cmd() { bash "$W/pkg/cmd/$1" "${@:2}" >/dev/null 2>&1; echo $?; }
alive() { yes_no kill -0 "$1"; }
pids() { (. "$W/pkg/cmd/common"; pid_of "$1") | tr '\n' ' ' | sed 's/ $//'; }
saved() { tr '\n' ' ' < "$W/var/settings"; }
# No script may change the desktop entry: is it still the file of the package?
entry_kept() { yes_no cmp "$W/entry.package" "$W/app/ui/config"; }
message() { cat "$W/err" 2>/dev/null; }
env_of() { tr '\0' '\n' < "/proc/$1/environ" | sed -n "s/^$2=//p"; }

# ---- Contents of the package ----
check "no CRLF in cmd/*" 0 "$(grep -l $'\r' "$W"/pkg/cmd/* | wc -l)"
check "all of cmd/* is executable" "" "$(find "$W/pkg/cmd" -type f ! -perm -755 -printf '%f ')"
for f in install_init install_callback uninstall_init uninstall_callback upgrade_init upgrade_callback config_init config_callback main; do
  check "cmd/$f is in the package" yes "$(yes_no test -s "$W/pkg/cmd/$f")"
done
for f in bin/cross-seed-{arm64,amd64} bin/gateway-{arm64,amd64}; do
  check "$f is an executable" yes "$(yes_no test -x "$W/app/$f" -a -s "$W/app/$f")"
done
# Bytes 18 and 19 of an ELF file: 3e00 is x86-64, b700 is ARM64.
machine() { od -An -tx1 -j18 -N2 "$1" | tr -d ' \n'; }
check "x86-64 files are for x86-64" "3e00 3e00 3e00" "$(machine "$W/app/bin/cross-seed-amd64") $(machine "$W/app/bin/gateway-amd64") $(machine "$W/app/lib-amd64/libatomic.so.1")"
check "ARM64 files are for ARM64" "b700 b700 b700" "$(machine "$W/app/bin/cross-seed-arm64") $(machine "$W/app/bin/gateway-arm64") $(machine "$W/app/lib-arm64/libatomic.so.1")"
for f in cross-seed-LICENSE libatomic1-copyright libatomic1-source; do
  check "license file $f" yes "$(yes_no test -s "$W/app/licenses/$f")"
done
check "icons are in the package" "yes yes yes yes" "$(for f in pkg/ICON.PNG pkg/ICON_256.PNG app/ui/images/icon_64.png app/ui/images/icon_256.png; do yes_no test -s "$W/$f"; done | tr '\n' ' ' | sed 's/ $//')"
check "no symlink in the package" "" "$(find "$W/pkg" "$W/app" -type l)"

# fnpack writes the manifest as "name   = value".
field() { sed -n "s/^$1 *= *//p" "$W/pkg/manifest"; }
check "manifest: checksum of app.tgz" "$(md5sum < "$W/pkg/app.tgz" | cut -d' ' -f1)" "$(field checksum)"
check "manifest: appname" cross-seed "$(field appname)"
check "manifest: version" '[0-9]+\.[0-9]+\.[0-9]+-[1-9][0-9]*' "$(field version)"
check "manifest: platform" all "$(field platform)"
check "manifest: source" thirdparty "$(field source)"
check "manifest: os_min_version" '1\.2\.1010' "$(field os_min_version)"
check "manifest: no port check by FygoOS" "false " "$(field checkport) $(field service_port)"
check "manifest: ctl_stop" true "$(field ctl_stop)"
check "manifest: access to user folders can be granted" false "$(field disable_authorization_path)"
check "manifest: the desktop entry exists" 1 "$(grep -cF "\"$(field desktop_applaunchname)\"" "$W/app/$(field desktop_uidir)/config")"
check "manifest: changelog of 1 to 250 characters" yes "$(n="$(field changelog)"; yes_no test "${#n}" -ge 1 -a "${#n}" -le 250)"
version="$(CONFIG_DIR="$W/tmp/version" LD_LIBRARY_PATH="$W/app/lib-$(. "$W/pkg/cmd/common"; arch)" "$(. "$W/pkg/cmd/common"; echo "$CROSS_SEED_BIN")" --version 2>/dev/null | tail -n 1)"
rm -rf "$W/tmp/version"
check "cross-seed starts and has the version of the manifest" "$(field version | sed 's/-.*//; s/\./\\./g')(-[0-9]+)?" "$version"
case "$version" in *-*) check "manifest: the description gives the pre-release version" 1 "$(field desc | grep -cF "v$version")" ;; esac

# Is it JSON? Without a JSON tool: strings, then the other values, become one
# letter each, and the innermost objects and lists too until one value is left.
json() {
  tr -d '\n' < "$1" | sed -E '
    s/"([^"\\]|\\.)*"/S/g
    s/-?[0-9]+(\.[0-9]+)?|true|false|null/V/g
    s/[[:space:]]//g
    :again
    s/\{\}|\[\]/V/g
    s/\{S:[SV](,S:[SV])*\}/V/g
    s/\[[SV](,[SV])*\]/V/g
    t again'
}
echo '[{"a": 1,}]' > "$W/tmp/bad.json"
check "the JSON check refuses a broken file" no "$(yes_no test "$(json "$W/tmp/bad.json")" = V)"
rm -f "$W/tmp/bad.json"
for f in pkg/wizard/install pkg/wizard/config pkg/wizard/uninstall pkg/config/privilege pkg/config/resource app/ui/config; do
  check "${f#*/} is valid JSON" V "$(json "$W/$f")"
done
fields() { grep -oE '"field": *"[^"]*"' "$W/pkg/wizard/$1" | sed 's/.*"\([^"]*\)"$/\1/' | sort | tr '\n' ' '; }
check "install form: fields" "wizard_port wizard_port_access " "$(fields install)"
check "config form: fields" "wizard_port wizard_port_access " "$(fields config)"
check "uninstall form: fields" "wizard_delete_data " "$(fields uninstall)"
check "uninstall form keeps the data by default" 1 "$(grep -c '"initValue": "false"' "$W/pkg/wizard/uninstall")"
# FygoOS shows a switch with the string "false" as on.
check "switches have no initValue" 0 "$(cat "$W"/pkg/wizard/* | tr -d '\n' | grep -oE '\{ *"type": *"switch"[^}]*\}' | grep -c initValue)"
check "no HTML entity and no \"failed\" in the forms" 0 "$(cat "$W"/pkg/wizard/* | grep -ciE '&[a-z0-9#]+;|failed')"
check "shared folder asked to FygoOS" 1 "$(grep -c '"name": "cross-seed", "permission": { "rw": \["cross-seed"\] }' "$W/pkg/config/resource")"
check "runs as the package user" 1 "$(grep -c '"run-as": "package"' "$W/pkg/config/privilege")"

bin="$(. "$W/pkg/cmd/common"; echo "$CROSS_SEED_BIN")"
gw="$(. "$W/pkg/cmd/common"; echo "$GATEWAY_BIN")"
cp "$W/app/ui/config" "$W/entry.package"
entry() { sed -n "s/^ *\"$1\": \"\([^\"]*\)\",*$/\1/p" "$W/entry.package"; }
check "desktop entry: a window through the gateway" "iframe $PREFIX app\.sock $PREFIX/" "$(entry type) $(entry gatewayPrefix) $(entry gatewaySocket) $(entry url)"
snapshot() { find "$W/pkg" "$W/app" -type f -printf '%P %s %m %T@\n' | sort; }
snapshot > "$W/files.before"

# ---- Install and first start ----
check "install with the default values" 0 "$(cmd install_callback)"
check "default settings" "port_access=false port=2468 " "$(saved)"
check "install" 0 "$(wizard_port=$PORT wizard_port_access=false cmd install_callback)"
check "settings saved" "port_access=false port=$PORT " "$(saved)"
check "status before the first start" 3 "$(cmd main status)"

# Two starts at once: cross-seed itself does not prevent two on the same data.
# NODE_ENV=production in the environment would break the login over HTTP.
(NODE_ENV=production cmd main start > "$W/start1") & s1=$!
(NODE_ENV=production cmd main start > "$W/start2") & s2=$!
wait "$s1" "$s2"
r="$(cat "$W/start1") $(cat "$W/start2")"
check "two starts at once" "0 0" "$r"; [ "$r" = "0 0" ] || { dump; note "$(dump | tail -n 40)"; }
spid="$(pids cross-seed)" gpid="$(pids gateway)"
check "two starts at once: one cross-seed and one gateway" '[0-9]+/[0-9]+' "$spid/$gpid"
check "nothing else runs" 2 "$(running | wc -l)"
check status 0 "$(cmd main status)"
check "start again" 0 "$(cmd main start)"
check "start again: same processes" "$spid/$gpid" "$(pids cross-seed)/$(pids gateway)"
check "the programs do not hold the start lock" 0 "$(find "/proc/$spid/fd" "/proc/$gpid/fd" -lname '*start.lock' 2>/dev/null | wc -l)"

check "ready through the socket" 200 "$(wait_code 200 sock "http://x$PREFIX/api/ping")"
check "ready through the port" 200 "$(wait_code 200 code "http://127.0.0.1:$PORT$PREFIX/api/ping")"
check "ping answers OK" "OK OK" "$(sock_body "http://x$PREFIX/api/ping") $(body "http://127.0.0.1:$PORT$PREFIX/api/ping")"
check "page through the socket" 200 "$(sock_page "http://x$PREFIX/")"
check "page through the port" 200 "$(page "http://127.0.0.1:$PORT$PREFIX/")"
sock_body -H 'Accept: text/html' "http://x$PREFIX/" > "$W/page"
check "it is the page of cross-seed" 1 "$(grep -c '<title>Cross Seed</title>' "$W/page")"
check "no unprefixed URL in the page" "" "$(grep -oE '(src|href)="/[^"]*"' "$W/page" | grep -vF "=\"$PREFIX/" | sort -u | tr '\n' ' ')"
asset="$(grep -oE "$PREFIX/assets/[^\"]*\.js" "$W/page" | head -n 1)"
check "script file" 200 "$(sock "http://x${asset:-/missing}")"
check "theme script of the gateway" 200 "$(sock "http://x$PREFIX/__fygoos/theme.js")"
csp() { curl -s -m 5 --noproxy '*' -o /dev/null -D - -H 'Accept: text/html' "$@" | tr -d '\r' | grep -i '^content-security-policy:' | grep -c "script-src 'self'"; }
check "CSP header through the socket" 1 "$(csp --unix-socket "$W/app/app.sock" "http://x$PREFIX/")"
check "CSP header through the port" 1 "$(csp "http://127.0.0.1:$PORT$PREFIX/")"

# ---- The process ----
check "cross-seed listens on 127.0.0.1 only" "127\.0\.0\.1:$INNER " "$(addresses "$INNER")"
check "cross-seed listens on one port" 1 "$(ss -Hltnp | grep -c "pid=$spid,")"
check "External access off: the gateway listens on 127.0.0.1 only" "127\.0\.0\.1:$PORT " "$(addresses "$PORT")"
check "External access off: LAN blocked" 000 "$(code "http://$lan:$PORT$PREFIX/api/ping")"
check "cross-seed's port is closed to the LAN" 000 "$(code "http://$lan:$INNER$PREFIX/api/ping")"
check "data in the shared folder" "$data" "$(env_of "$spid" CONFIG_DIR)"
check "NODE_ENV removed" "" "$(env_of "$spid" NODE_ENV)"
check "libatomic comes from the package" 1 "$(grep -oE '/[^ ]*libatomic\.so[^ ]*' "/proc/$spid/maps" | sort -u | grep -cxF "$W/app/lib-${bin##*-}/libatomic.so.1")"
check "LD_LIBRARY_PATH is not given to the gateway" "" "$(env_of "$gpid" LD_LIBRARY_PATH)"

# ---- Account, with throwaway values that are never printed ----
random() { head -c 30 /dev/urandom | base64 | tr -d '+/=\n'; }
pass="$(random)" wrong="$(random)"
printf '%s\n' "$pass" "$wrong" > "$W/secrets"
trpc() { # procedure, password, curl options and base URL: the HTTP code
  printf '{"username":"tester","password":"%s"}' "$2" \
    | code -D "$W/headers" -H 'Content-Type: application/json' -d @- "${@:3:$#-3}" "${!#}$PREFIX/api/trpc/$1"
}
state() { body "$1$PREFIX/api/trpc/auth.authStatus" | grep -oE '"(userExists|signupAllowed|isLoggedIn)":[a-z]+' | tr -d '"' | tr '\n' ' '; }
port_url="http://127.0.0.1:$PORT"
check "no account yet" "userExists:false signupAllowed:true isLoggedIn:false " "$(state "$port_url")"
check "settings refused without an account" 401 "$(code "$port_url$PREFIX/api/trpc/settings.get")"
check "create the account in the window" 200 "$(trpc auth.setup "$pass" --unix-socket "$W/app/app.sock" -c "$W/jar.window" http://nas)"
check "settings in the window after it" 200 "$(sock -b "$W/jar.window" "http://nas$PREFIX/api/trpc/settings.get")"
check "a second account is refused" 400 "$(trpc auth.setup "$wrong" "$port_url")"
check "login with a wrong password refused" 401 "$(trpc auth.logIn "$wrong" "$port_url")"
check "login through the port" 200 "$(trpc auth.logIn "$pass" -c "$W/jar.port" "$port_url")"
check "session cookie: HttpOnly, not limited to HTTPS" "1 0" "$(grep -i '^set-cookie:' "$W/headers" | grep -ci httponly) $(grep -i '^set-cookie:' "$W/headers" | grep -ci '; *secure')"
check "logged in" "userExists:true signupAllowed:false isLoggedIn:true " "$(body -b "$W/jar.port" "$port_url$PREFIX/api/trpc/auth.authStatus" | grep -oE '"(userExists|signupAllowed|isLoggedIn)":[a-z]+' | tr -d '"' | tr '\n' ' ')"
check "not logged in without the cookie" "userExists:true signupAllowed:false isLoggedIn:false " "$(state "$port_url")"
check "settings still refused without the cookie" 401 "$(code "$port_url$PREFIX/api/trpc/settings.get")"
sed -n 's/.*cross-seed-session\t//p' "$W/jar.window" "$W/jar.port" >> "$W/secrets"
body -b "$W/jar.port" "$port_url$PREFIX/api/trpc/settings.get" | grep -oE '"apiKey":"[^"]+"' | cut -d'"' -f4 | sort -u >> "$W/secrets"
check "passwords, two sessions and the API key are known to the test" yes "$(yes_no test "$(grep -cE '^.{16,}$' "$W/secrets")" -ge 5)"
# The key as a header, from a file: not on a command line.
sed -n '$s/^/X-Api-Key: /p' "$W/secrets" > "$W/key"
check "API refused without the key" 401 "$(code "$port_url$PREFIX/api/status")"
check "API with the key" 200 "$(code -H "@$W/key" "$port_url$PREFIX/api/status")"

# ---- Files ----
check "database in the shared folder" yes "$(yes_no test -s "$data/cross-seed.db")"
check "logs in the shared folder" yes "$(yes_no test -s "$data/logs/info.current.log")"
check "data closed to the group and to others" "" "$(find "$data" "$W/var/cross-seed.out" -mindepth 0 ! -path "$data" ! -type l -perm /077 -printf '%P ')"
check "the login is in the logs" yes "$(yes_no grep -rqF 'User logged in: tester' "$data/logs")"
no_secret() { grep -rlFf "$W/secrets" "$data/logs" "$W/var" | wc -l; }
check "no password, session or API key in the logs" 0 "$(no_secret)"

# ---- External access, port ----
check "External access on" 0 "$(wizard_port=$PORT wizard_port_access=true cmd config_callback)"
check "LAN open" 200 "$(wait_code 200 code "http://$lan:$PORT$PREFIX/api/ping")"
check "the gateway listens on all addresses" "(\*|0\.0\.0\.0):$PORT " "$(addresses "$PORT")"
check "cross-seed still listens on 127.0.0.1 only" "127\.0\.0\.1:$INNER " "$(addresses "$INNER")"
check "page through the LAN" 200 "$(page "http://$lan:$PORT$PREFIX/")"

check "port change" 0 "$(wizard_port=$PORT2 wizard_port_access=true cmd config_callback)"
check "the new port answers" 200 "$(wait_code 200 code "http://127.0.0.1:$PORT2$PREFIX/api/ping")"
check "the old port is closed" "000 no" "$(wait_code 000 code "http://127.0.0.1:$PORT$PREFIX/api/ping") $(listening "$PORT")"

check "External access off, port changed back" 0 "$(wizard_port=$PORT wizard_port_access=false cmd config_callback)"
check "localhost port answers" 200 "$(wait_code 200 code "http://127.0.0.1:$PORT$PREFIX/api/ping")"
check "LAN closed again" 000 "$(code "http://$lan:$PORT$PREFIX/api/ping")"
check "the gateway listens on 127.0.0.1 only" "127\.0\.0\.1:$PORT " "$(addresses "$PORT")"
check "a form without values" 0 "$(cmd config_callback)"
check "a form without values: port kept" "port_access=false port=$PORT " "$(saved)"
# 7.0.0-1 had a choice between a window and a browser tab.
check "a form that still sends the tab choice" 0 "$(wizard_port=$PORT wizard_port_access=true wizard_open_mode=tab cmd config_callback)"
check "tab choice sent: not saved" "port_access=true port=$PORT " "$(saved)"
check "tab choice sent: desktop entry of the package" yes "$(entry_kept)"
check "External access off again" 0 "$(wizard_port=$PORT wizard_port_access=false cmd config_callback)"

other_start "$BUSY"
before="$(saved)"
refused() { # port, message
  rm -f "$W/err"
  check "port $1 refused" 1 "$(wizard_port=$1 wizard_port_access=true cmd config_callback)"
  check "port $1: reason" "$2" "$(message)"
  check "port $1: settings and desktop entry kept" "$before yes" "$(saved) $(entry_kept)"
}
range='The port must be a number between 1024 and 65535\.'
for p in 80 1023 65536 99999999999999999999 12a -1; do refused "$p" "$range"; done
refused "$BUSY" "Port $BUSY is already used on the NAS\..*"
refused "$INNER" "Port $INNER is used internally by cross-seed\..*"
other_stop
echo keep > "$W/target"
mv "$W/var/settings" "$W/settings.bak" && ln -s "$W/target" "$W/var/settings"
rm -f "$W/err"
check "symlinked settings refused" 1 "$(wizard_port=$PORT2 cmd config_callback)"
check "symlinked settings: reason" "Settings not saved: cannot write .*" "$(message)"
check "symlinked settings: target untouched" keep "$(cat "$W/target")"
rm -f "$W/var/settings" && mv "$W/settings.bak" "$W/var/settings"

# ---- Stop, start, kill ----
check "before stop: ports $INNER and $PORT taken" "yes yes" "$(listening "$INNER") $(wait_code 200 code "http://127.0.0.1:$PORT$PREFIX/api/ping" | sed 's/200/yes/')"
check stop 0 "$(cmd main stop)"
check "status after stop" 3 "$(cmd main status)"
check "after stop: nothing runs" "" "$(running)"
check "after stop: ports $INNER and $PORT free" "no no" "$(listening "$INNER") $(listening "$PORT")"
check "after stop: socket removed" no "$(yes_no test -e "$W/app/app.sock")"
check "stop when nothing runs" 0 "$(cmd main stop)"
snapshot > "$W/files.after"
check "the files of the package did not change" "" "$(diff "$W/files.before" "$W/files.after" | tr '\n' ' ')"
check "nothing written in the home and temporary folders" "" "$(find "$W/home" "$W/tmp" -mindepth 1 -printf '%P ')"
check "only the expected files in TRIM_PKGVAR" "cross-seed.out gateway.log settings start.lock " "$(find "$W/var" -mindepth 1 -printf '%P\n' | sort | tr '\n' ' ')"

r="$(cmd main start)"; check "start after stop" 0 "$r"; [ "$r" = 0 ] || { dump; note "$(dump | tail -n 40)"; }
check "start after stop: ready" 200 "$(wait_code 200 sock "http://x$PREFIX/api/ping")"
check "the account is kept" 200 "$(trpc auth.logIn "$pass" "$port_url")"
gpid="$(pids gateway)"
kill -KILL "$(pids cross-seed)"
check "cross-seed killed: the gateway answers" 502 "$(wait_code 502 sock "http://x$PREFIX/")"
check "cross-seed killed: message" 1 "$(sock_body "http://x$PREFIX/" | grep -c 'cross-seed is not answering yet')"
check "cross-seed killed: status" 3 "$(cmd main status)"
check "cross-seed killed: start" 0 "$(cmd main start)"
check "cross-seed killed: ready again" 200 "$(wait_code 200 sock "http://x$PREFIX/api/ping")"
check "cross-seed killed: gateway not restarted" "$gpid" "$(pids gateway)"
# shellcheck disable=SC2046 # one PID per word
kill -KILL $(running)
for _ in {1..50}; do [ -z "$(running)" ] && break; sleep 0.2; done
check "both killed: status" 3 "$(cmd main status)"
check "both killed: the socket file is left" yes "$(yes_no test -S "$W/app/app.sock")"
check "both killed: start" 0 "$(cmd main start)"
check "both killed: ready again" "200 200" "$(wait_code 200 sock "http://x$PREFIX/api/ping") $(wait_code 200 code "http://127.0.0.1:$PORT$PREFIX/api/ping")"
check "both killed: the account is kept" 200 "$(trpc auth.logIn "$pass" "$port_url")"
check "still no secret in the logs" 0 "$(no_secret)"
check "data still closed to the group and to others" "" "$(find "$data" -mindepth 1 ! -type l -perm /077 -printf '%P ')"
check "stop again" 0 "$(cmd main stop)"

# The other start holds the lock: this one waits, and starts nothing before.
exec 8> "$W/var/start.lock" && flock 8
(exec 8>&-; cmd main start > "$W/start1") & s1=$!
sleep 2
check "another start holds the lock: nothing started yet" "yes 0" "$(alive "$s1") $(running | wc -l)"
exec 8>&-
wait "$s1"
check "lock released: started" "0 2" "$(cat "$W/start1") $(running | wc -l)"
# The same for a stop: the start that holds the lock may have no process yet.
exec 8> "$W/var/start.lock" && flock 8
(exec 8>&-; cmd main stop > "$W/stop1") & s1=$!
sleep 2
check "a start holds the lock: stop waits" "yes 2" "$(alive "$s1") $(running | wc -l)"
exec 8>&-
wait "$s1"
check "lock released: stopped" "0 0" "$(cat "$W/stop1") $(running | wc -l)"
check "lock never released: start before it" 0 "$(cmd main start)"
exec 8> "$W/var/start.lock" && flock 8
check "lock never released: stop" 0 "$(exec 8>&-; cmd main stop)"
check "lock never released: nothing runs" "" "$(running)"
exec 8>&-

# ---- Ports taken at start ----
other_start "$INNER"
rm -f "$W/err"
check "port $INNER taken: start refused" 1 "$(cmd main start)"
check "port $INNER taken: reason" "Port $INNER is taken by another app and cross-seed needs it\..*" "$(message)"
check "port $INNER taken: nothing started" "" "$(running)"
check "port $INNER taken: the other program still runs" yes "$(alive "$other")"
other_stop
# The user's port: the window still works, the gateway takes the port once free.
other_start "$PORT"
rm -f "$W/var/gateway.log"
check "port $PORT taken: start" 0 "$(cmd main start)"
check "port $PORT taken: the socket answers" 200 "$(wait_code 200 sock "http://x$PREFIX/api/ping")"
check "port $PORT taken: logged" yes "$(yes_no grep -qE "cannot listen on 127\.0\.0\.1:$PORT: .*address already in use" "$W/var/gateway.log")"
other_stop
check "port $PORT free again: it answers" 200 "$(wait_code 200 code "http://127.0.0.1:$PORT$PREFIX/api/ping")"
check "port $PORT free again: stop" 0 "$(cmd main stop)"

# ---- Shared folder missing or read-only ----
for shares in "$W/none/$SHARE" "$W/share" ""; do
  rm -f "$W/err"
  name="no shared folder ('${shares#"$W"}')"
  check "$name: start refused" 1 "$(TRIM_DATA_SHARE_PATHS="$shares" cmd main start)"
  check "$name: reason" 'The cross-seed shared folder is missing\. .*' "$(message)"
  check "$name: nothing runs" "" "$(running)"
done
check "no shared folder: none created" no "$(yes_no test -e "$W/none")"
check "no shared folder: no data in TRIM_PKGVAR" "cross-seed.out gateway.log settings start.lock " "$(find "$W/var" -mindepth 1 -printf '%P\n' | sort | tr '\n' ' ')"
chmod 555 "$data"
rm -f "$W/err"
check "read-only shared folder: start refused" 1 "$(cmd main start)"
check "read-only shared folder: reason" 'cross-seed cannot write to its shared folder .*' "$(message)"
check "read-only shared folder: nothing runs" "" "$(running)"
chmod 755 "$data"
check "several shares, trailing slash: start" 0 "$(TRIM_DATA_SHARE_PATHS="$W/none/Other:$data/" cmd main start)"
check "several shares, trailing slash: the right one" "$data" "$(env_of "$(pids cross-seed)" CONFIG_DIR)"
gpid="$(pids gateway)"
kill -KILL "$(pids cross-seed)"
for _ in {1..50}; do [ -z "$(pids cross-seed)" ] && break; sleep 0.2; done
check "no shared folder, gateway left: it runs" "$gpid" "$(running)"
check "no shared folder, gateway left: start refused" 1 "$(TRIM_DATA_SHARE_PATHS="$W/none/$SHARE" cmd main start)"
check "no shared folder, gateway left: stopped too" "" "$(running)"

# ---- Start and stop, with a fake program in place of cross-seed ----
mv "$bin" "$W/cross-seed.real"
# Alive but never listening: a copy of bash that takes the place of the script,
# so that /proc/<pid>/exe is the path of cross-seed.
cat > "$W/fake.slow" <<'SH'
#!/bin/bash
cp "$BASH" "$0.new" && mv -f "$0.new" "$0" && exec "$0" -c 'for _ in {1..300}; do sleep 1; done'
SH
sed "s/ -c '/ -c 'trap \"\" TERM; /" "$W/fake.slow" > "$W/fake.stubborn"
printf '#!/bin/bash\nexit 0\n' > "$W/fake.dead" # cross-seed exits with 0 too
chmod 755 "$W"/fake.*
replace() { cp -p "$1" "$W/new" && mv -f "$W/new" "$2"; } # new binary, its place
export CROSS_SEED_START_WAIT=3

replace "$W/fake.slow" "$bin"
check "slow start" 0 "$(cmd main start)"
check "slow start: status" 0 "$(cmd main status)"
check "slow start: the gateway answers" 502 "$(wait_code 502 sock "http://x$PREFIX/")"
check "slow start: waiting message" 1 "$(sock_body "http://x$PREFIX/" | grep -c 'cross-seed is not answering yet')"

# Both binaries replaced while running, as by an update: the old processes must
# be found, and stopped by the upgrade, by start and by stop.
replaced() { # name, command...: the old processes must be gone
  local old; old="$(running)"
  replace "$W/fake.slow" "$bin"; replace "$gw" "$gw"
  check "replaced, $1: old binary deleted" "$bin \(deleted\)" "$(readlink "/proc/$(pids cross-seed)/exe")"
  check "replaced, $1" 0 "$(cmd "${@:2}")"
  check "replaced, $1: old processes stopped" 0 "$(running | grep -cxF "$old")"
}
replaced "start" main start
check "replaced, start: new processes" "$bin $gw" "$(readlink "/proc/$(pids cross-seed)/exe") $(readlink "/proc/$(pids gateway)/exe")"
replaced "upgrade" upgrade_callback
check "replaced, upgrade: nothing runs" "" "$(running)"
check "replaced: start before stop" 0 "$(cmd main start)"
replaced "stop" main stop

replace "$W/fake.stubborn" "$bin"
check "deaf to SIGTERM: start" 0 "$(cmd main start)"
check "deaf to SIGTERM: stop" 0 "$(cmd main stop)"
check "deaf to SIGTERM: killed" "" "$(running)"

# Nothing survives SIGKILL here: without a real kill (nor its waits), it does.
replace "$W/fake.slow" "$bin"
check "cannot be stopped: start" 0 "$(cmd main start)"
rm -f "$W/err"
check "cannot be stopped: stop reports an error" 1 "$(kill() { :; }; sleep() { :; }; export -f kill sleep; cmd main stop)"
check "cannot be stopped: reason" "cross-seed is still running and cannot be stopped\..*" "$(message)"
check "cannot be stopped: both still run" 2 "$(running | wc -l)"
check "cannot be stopped: a real stop" "0 0" "$(cmd main stop) $(running | wc -l)"

replace "$W/fake.dead" "$bin"
rm -f "$W/err"
check "dead process: start reports an error" 1 "$(cmd main start)"
check "dead process: reason" "cross-seed stopped while starting\..*" "$(message)"
check "dead process: status" 3 "$(cmd main status)"
check "dead process: no gateway" "" "$(running)"

# Logs: cut at start above 5 MB, never through a symlink nor while running.
big_log() { { head -c 6000000 /dev/zero | tr '\0' x; echo; echo "last line"; } > "$1"; }
size() { stat -c %s "$1"; }
big_log "$W/var/cross-seed.out"; big_log "$W/var/gateway.log"
cmd main start >/dev/null
check "big logs: last MB kept" "1048576 1048576" "$(size "$W/var/cross-seed.out") $(size "$W/var/gateway.log")"
check "big logs: end kept" "last line" "$(tail -n 1 "$W/var/cross-seed.out")"
head -c 5000000 /dev/zero > "$W/var/cross-seed.out"
cmd main start >/dev/null
check "log under 5 MB: left alone" 5000000 "$(size "$W/var/cross-seed.out")"
big_log "$W/target"; before="$(size "$W/target")"
ln -sf "$W/target" "$W/var/cross-seed.out"; ln -sf "$W/target" "$W/var/start.lock"
cmd main start >/dev/null
check "symlinked log and lock: target untouched" "$before" "$(size "$W/target")"
check "symlinked log and lock: links removed" "" "$(find "$W/var" -type l)"
replace "$W/fake.slow" "$bin"
check "running: start" 0 "$(cmd main start)"
big_log "$W/var/cross-seed.out"; before="$(size "$W/var/cross-seed.out")"
check "running: start again" 0 "$(cmd main start)"
check "running: log left alone" "$before" "$(size "$W/var/cross-seed.out")"
check "running: stop" 0 "$(cmd main stop)"
rm -f "$W/target" "$W/var/cross-seed.out" "$W/var/gateway.log"
unset CROSS_SEED_START_WAIT
mv -f "$W/cross-seed.real" "$bin"

# ---- Upgrade from 7.0.0-1, with a browser tab saved ----
# In the order of FygoOS: install_callback runs too, without the form values.
printf 'port_access=true\nport=%s\nopen_mode=tab\n' "$PORT2" > "$W/var/settings"
cp -p "$W/var/settings" "$W/settings.old"
state_of() { stat -c '%i %s %a %Y' "$1"; }
before="$(state_of "$W/var/settings")"
for f in install_callback upgrade_callback; do
  check "upgrade, $f" 0 "$(TRIM_APP_STATUS=UPGRADE cmd "$f")"
  check "upgrade, $f: settings file identical" yes "$(yes_no cmp "$W/settings.old" "$W/var/settings")"
  check "upgrade, $f: settings file not rewritten" "$before" "$(state_of "$W/var/settings")"
done
check "upgrade: desktop entry of the package" yes "$(entry_kept)"
check "upgrade: start" 0 "$(cmd main start)"
check "upgrade: External access kept, LAN open" 200 "$(wait_code 200 code "http://$lan:$PORT2$PREFIX/api/ping")"
check "upgrade: stop" 0 "$(cmd main stop)"
check "upgrade, then a form that sends only the access" 0 "$(wizard_port_access=true cmd config_callback)"
check "upgrade, then a form that sends only the access: port kept, tab choice gone" "port_access=true port=$PORT2 " "$(saved)"
rm -f "$W/var/settings"
check "upgrade, no settings, upgrade_callback" 0 "$(TRIM_APP_STATUS=UPGRADE cmd upgrade_callback)"
check "upgrade, no settings, upgrade_callback: none written" no "$(yes_no test -e "$W/var/settings")"
check "upgrade, no settings, install_callback" 0 "$(TRIM_APP_STATUS=UPGRADE cmd install_callback)"
check "upgrade, no settings, install_callback: default settings" "port_access=false port=2468 " "$(saved)"
check "upgrade, no settings: desktop entry of the package" yes "$(entry_kept)"

# ---- Uninstall: keep or delete the data ----
# The script only deletes in /vol<n> and /var/apps. The deletions are tested on a
# copy where these two paths are moved into $U: it cannot delete anything
# outside $U, and the shipped script needs no test setting.
U="$W/uninstall"
UVAR="$U/vol1/@appdata/cross-seed" USHARE="$U/vol1/@appshare/cross-seed"
mkdir -p "$U/links" "$U/bad" "$U/vol1/Movies" "$U/vol1/@appcenter/cross-seed" "$U/outside/cross-seed"
cp -r "$W/pkg/cmd" "$U/cmd"
sed -i "s#^    /vol\[0-9\]\*/?\*|/var/apps/?\*/?\*) ;;#    $U/vol[0-9]*/?*|$U/var/apps/?*/?*) ;;#" "$U/cmd/uninstall_callback"
[ "$(grep -cF "    $U/vol[0-9]*/?*|$U/var/apps/?*/?*) ;;" "$U/cmd/uninstall_callback")" = 1 ] \
  || { echo "FAIL cannot move the uninstall test into $U"; exit 1; }
ln -s "$UVAR" "$U/links/var"
ln -s "$USHARE" "$U/links/cross-seed"
ln -s "$U/vol1/Movies" "$U/bad/cross-seed"
fill() { # put the data back: 1 file in $UVAR, 3 in $USHARE, 4 elsewhere
  mkdir -p "$UVAR" "$USHARE/logs"
  touch "$UVAR/settings" "$USHARE/cross-seed.db" "$USHARE/.hidden" "$USHARE/logs/info.log" \
    "$U/vol1/Movies/film.mkv" "$U/vol1/@appcenter/cross-seed/app" "$U/vol1/other" "$U/outside/cross-seed/file"
  ln -sfn "$U/vol1/Movies" "$USHARE/movies"
}
left() { echo "$(find "$UVAR" -type f | wc -l) $(find "$USHARE" -type f | wc -l) $(find "$U/vol1/Movies" "$U/vol1/@appcenter" "$U/vol1/other" "$U/outside" -type f | wc -l)"; }
uninstall() { # script folder, wizard value, TRIM_PKGVAR, share paths: exit code, number of messages
  local r
  rm -f "$U/err"
  wizard_delete_data="$2" TRIM_PKGVAR="$3" TRIM_DATA_SHARE_PATHS="$4" TRIM_TEMP_LOGFILE="$U/err" \
    bash "$1/uninstall_callback" >/dev/null 2>&1
  r=$?
  echo "$r $(cat "$U/err" 2>/dev/null | wc -l)"
}
for keep in false ""; do
  fill
  check "uninstall, keep ('$keep')" "0 0" "$(uninstall "$U/cmd" "$keep" "$UVAR" "$USHARE")"
  check "uninstall, keep ('$keep'): data kept" "1 3 4" "$(left)"
done
check "the shipped uninstall refuses other places" "0 2" "$(uninstall "$W/pkg/cmd" true "$UVAR" "$USHARE")"
check "the shipped uninstall refuses other places: nothing deleted" "1 3 4" "$(left)"
check "uninstall, delete" "0 0" "$(uninstall "$U/cmd" true "$UVAR" "$USHARE")"
check "uninstall, delete: only the data deleted" "0 0 4" "$(left)"
check "uninstall, delete: data folders empty but kept" 0 "$(find "$UVAR" "$USHARE" -mindepth 1 | wc -l)"
fill
check "uninstall, delete, share path with a trailing slash" "0 0" "$(uninstall "$U/cmd" true "$UVAR" "$USHARE/")"
check "uninstall, trailing slash: only the data deleted" "0 0 4" "$(left)"
fill
check "uninstall, delete through symlinks" "0 0" "$(uninstall "$U/cmd" true "$U/links/var" "$U/links/cross-seed")"
check "uninstall through symlinks: only the data deleted" "0 0 4" "$(left)"
for slash in "" "/"; do
  fill
  check "uninstall, share links to a movie folder ('$slash')" "0 1" "$(uninstall "$U/cmd" true "$UVAR" "$U/bad/cross-seed$slash")"
  check "movie folder ('$slash'): refusal reported" 1 "$(grep -scxF "Not a cross-seed data folder, nothing deleted there: $U/vol1/Movies" "$U/err")"
  check "movie folder ('$slash'): movies kept" "0 3 4" "$(left)"
done
fill
check "uninstall, no shared folder" "0 1" "$(uninstall "$U/cmd" true "$UVAR" "$U/none/cross-seed")"
check "uninstall, no shared folder: reported" 1 "$(grep -sc '^cross-seed shared folder not found' "$U/err")"
check "uninstall, no shared folder: only TRIM_PKGVAR emptied" "0 3 4" "$(left)"
fill
check "uninstall, share outside the volumes" "0 1" "$(uninstall "$U/cmd" true "$UVAR" "$U/outside/cross-seed")"
check "uninstall, share outside the volumes: kept" "0 3 4" "$(left)"
for var in "" "vol1/@appdata/cross-seed" "$U/vol1" "$U/vol1/@appcenter/cross-seed" "$U/vol1/@appdata/../Movies"; do
  fill
  check "uninstall, wrong TRIM_PKGVAR '${var#"$U"}'" "0 1" "$(cd "$U" && uninstall "$U/cmd" true "$var" "$USHARE")"
  check "wrong TRIM_PKGVAR '${var#"$U"}': only the share emptied" "1 0 4" "$(left)"
done

# Uninstall while cross-seed runs: it must not write its data again.
rm -rf "$UVAR" "$USHARE" && mkdir -p "$UVAR" "$USHARE"
on_vol() { TRIM_PKGVAR="$UVAR" TRIM_DATA_SHARE_PATHS="$USHARE" cmd "$@"; }
check "uninstall while running: install" 0 "$(wizard_port=$PORT on_vol install_callback)"
check "uninstall while running: start" 0 "$(on_vol main start)"
check "uninstall while running: data written" yes "$(yes_no test -s "$USHARE/cross-seed.db")"
check "uninstall while running: delete" "0 0" "$(uninstall "$U/cmd" true "$UVAR" "$USHARE")"
check "uninstall while running: nothing runs" "" "$(running)"
check "uninstall while running: data folders empty" 0 "$(find "$UVAR" "$USHARE" -mindepth 1 | wc -l)"
# ---- End of uninstall ----

if [ "$fails" -eq 0 ]; then echo "All $passed checks passed."; else dump; echo "$fails check(s) failed, $passed passed."; exit 1; fi
