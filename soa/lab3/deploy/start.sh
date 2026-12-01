#!/usr/bin/env bash
set -euo pipefail
echo 'Запуск лабораторной: проверяю настройки и сервисы...'
LAB_HOME=$(cd "$(dirname "$0")/.." && pwd)
source "$LAB_HOME/.runtime/settings.sh"
unset _JAVA_OPTIONS JDK_JAVA_OPTIONS
export BOOKING_SERVICE_URL="https://localhost:$BOOKING_HTTPS_PORT"
export BOOKING_CERTIFICATE="$LAB_HOME/.runtime/payara.crt"
export PATH="$JAVA_HOME/bin:$PATH"
export JAVA_TOOL_OPTIONS='-Xmx128m -XX:ActiveProcessorCount=1 -XX:+UseSerialGC'
WF="$LAB_HOME/runtime/wildfly-35.0.1.Final"
PAYARA="$LAB_HOME/runtime/payara6"
NGINX="$LAB_HOME/runtime/nginx/sbin/nginx"
CONSUL="${CONSUL_BIN:-$LAB_HOME/runtime/consul/consul}"
HAPROXY="${HAPROXY_BIN:-haproxy}"
CONSUL_PORT_BASE="${CONSUL_PORT_BASE:-28500}"
BOOKING_PAYARA_PORT_BASE="${BOOKING_PAYARA_PORT_BASE:-29300}"
BOOKING_NODE1_PORT="${BOOKING_NODE1_PORT:-29257}"
TICKET_BACKEND_PORT="${TICKET_BACKEND_PORT:-28257}"
TICKET_REDIRECT_PORT="${TICKET_REDIRECT_PORT:-28258}"
WILDFLY_HTTP_PORT="${WILDFLY_HTTP_PORT:-28259}"
TICKET_EJB_MAX="${TICKET_EJB_MAX:-16}"
TICKET_EJB_WAIT_SECONDS="${TICKET_EJB_WAIT_SECONDS:-5}"
BOOKING_EJB_STEADY="${BOOKING_EJB_STEADY:-2}"
BOOKING_EJB_RESIZE="${BOOKING_EJB_RESIZE:-2}"
BOOKING_EJB_MAX="${BOOKING_EJB_MAX:-16}"
TICKET_EAR="$LAB_HOME/artifacts/ticket-service.ear"
BOOKING_EAR="$LAB_HOME/artifacts/booking-service.ear"
[[ -f "$TICKET_EAR" && -f "$BOOKING_EAR" ]] || {
  echo "Не найдены EAR-файлы в $LAB_HOME/artifacts" >&2; exit 1;
}
[[ -x "$NGINX" && -f "$LAB_HOME/deploy/nginx.conf" ]] || {
  echo "Не найдены nginx или $LAB_HOME/deploy/nginx.conf" >&2; exit 1;
}
[[ -x "$CONSUL" ]] || {
  echo 'Consul не найден. Запустите bash deploy/install-consul.sh или укажите CONSUL_BIN.' >&2; exit 1;
}
command -v "$HAPROXY" >/dev/null || {
  echo 'HAProxy не найден. Укажите установленный HAProxy в HAPROXY_BIN.' >&2; exit 1;
}
[[ -r "$LAB_HOME/.runtime/booking-haproxy.pem" ]] || {
  echo 'Не найден TLS PEM для HAProxy в .runtime/booking-haproxy.pem' >&2; exit 1;
}
for certificate in "$BOOKING_CERTIFICATE" "$LAB_HOME/.runtime/wildfly.crt" "${TICKET_TRUSTSTORE:-}"; do
  [[ -r "$certificate" ]] || { echo "Не найден файл доверия: $certificate" >&2; exit 1; }
done
for port in "$CONSUL_PORT_BASE" "$BOOKING_PAYARA_PORT_BASE"; do
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && ((port > 1023 && port <= 65449)) || {
    echo "Некорректная база портов: $port" >&2; exit 1;
  }
done
BOOKING_NODE2_ADMIN=$((BOOKING_PAYARA_PORT_BASE + 48))
BOOKING_NODE2_PORT="${BOOKING_NODE2_PORT:-$((BOOKING_PAYARA_PORT_BASE + 80))}"
ports=("$TICKET_HTTPS_PORT" "$TICKET_BACKEND_PORT" "$TICKET_REDIRECT_PORT" "$WILDFLY_ADMIN_PORT" "$WILDFLY_HTTP_PORT"
  "$PAYARA_ADMIN_PORT" "$BOOKING_NODE2_ADMIN" "$BOOKING_HTTPS_PORT" "$BOOKING_NODE1_PORT" "$BOOKING_NODE2_PORT"
  "$CONSUL_PORT_BASE" "$((CONSUL_PORT_BASE + 1))" "$((CONSUL_PORT_BASE + 2))" "$((CONSUL_PORT_BASE + 3))")
declare -A used_ports=()
for port in "${ports[@]}"; do
  [[ "$port" =~ ^[0-9]{1,5}$ ]] && ((10#$port > 1023 && 10#$port < 65536)) || {
    echo "Некорректный порт: $port" >&2; exit 1;
  }
  port=$((10#$port))
  [[ -z "${used_ports[$port]:-}" ]] || { echo "Порт $port назначен дважды" >&2; exit 1; }
  used_ports[$port]=1
done
export CONSUL_HTTP_ADDR="http://127.0.0.1:$CONSUL_PORT_BASE"
export TICKET_SERVICE_URL="${TICKET_SERVICE_URL:-https://localhost:$TICKET_HTTPS_PORT}"
export TICKET_ADVERTISE_HOST="${TICKET_ADVERTISE_HOST:-localhost}"
export TICKET_ADVERTISE_PORT="$TICKET_BACKEND_PORT"
export TICKET_SERVICE_ID="${TICKET_SERVICE_ID:-ticket-service}"
export TICKET_DATABASE_URL TICKET_DATABASE_USER TICKET_TRUSTSTORE TICKET_TRUSTSTORE_PASSWORD CONSUL_HTTP_TOKEN
for value in "$TICKET_EJB_MAX" "$TICKET_EJB_WAIT_SECONDS" "$BOOKING_EJB_STEADY" "$BOOKING_EJB_RESIZE" "$BOOKING_EJB_MAX"; do
  [[ "$value" =~ ^[1-9][0-9]{0,8}$ ]] || {
    echo "Параметры пулов EJB должны быть положительными целыми числами" >&2; exit 1;
  }
done
((BOOKING_EJB_STEADY < BOOKING_EJB_MAX && BOOKING_EJB_RESIZE <= BOOKING_EJB_MAX)) || {
  echo 'Проверьте начальный размер, шаг расширения и максимум пула Booking' >&2; exit 1;
}

wildfly_cli() {
  "$WF/bin/jboss-cli.sh" --connect --controller="127.0.0.1:$WILDFLY_ADMIN_PORT" "$@"
}
payara_admin() {
  local port="$1"
  shift
  "$PAYARA/bin/asadmin" --terse=true --host 127.0.0.1 --port "$port" "$@"
}
payara_start() {
  local port="$1" domain="$2"
  local log="$LAB_HOME/.runtime/$domain-start.log"
  if ! nohup "$PAYARA/bin/asadmin" --terse=true --host 127.0.0.1 --port "$port" \
    start-domain "$domain" > "$log" 2>&1 < /dev/null; then
    cat "$log" >&2
    return 1
  fi
}
admin_ready() {
  curl --noproxy '*' -s --connect-timeout 2 --max-time 3 --output /dev/null "http://127.0.0.1:$1"
}
wait_for() {
  local seconds="$1" message="$2"
  shift 2
  local deadline=$((SECONDS + seconds))
  until "$@"; do
    if ((SECONDS >= deadline)); then
      echo "$message" >&2
      return 1
    fi
    sleep 1
  done
}
admin_stopped() {
  ! admin_ready "$1"
}
fingerprint() {
  printf '%s\n' "$@" | sha256sum | awk '{print $1}'
}
start_postgres() {
  local data="$LAB_HOME/.runtime/pg" pg_ctl=/usr/lib/postgresql/16/bin/pg_ctl
  local log="$LAB_HOME/.runtime/postgresql.log" status
  case "${TICKET_DATABASE_URL:-}" in
    jdbc:postgresql://127.0.0.1:55439/*|jdbc:postgresql://localhost:55439/*) ;;
    *) return 0 ;;
  esac
  [[ -f "$data/PG_VERSION" ]] || return 0
  [[ -x "$pg_ctl" ]] || { echo "Не найден $pg_ctl" >&2; return 1; }
  if "$pg_ctl" -D "$data" status >/dev/null; then
    return 0
  else
    status=$?
    [[ "$status" -eq 3 ]] || return "$status"
  fi
  echo 'Запускаю локальную PostgreSQL...'
  "$pg_ctl" -D "$data" -l "$log" -o "-h 127.0.0.1 -p 55439 -k '$LAB_HOME/.runtime'" -w start
}
consul_ready() {
  local leader
  leader=$(curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 "$CONSUL_HTTP_ADDR/v1/status/leader" 2>/dev/null) &&
    [[ -n "$leader" && "$leader" != '""' ]]
}
ticket_discovered() {
  local services
  local headers=()
  if [[ -n "${CONSUL_HTTP_TOKEN:-}" ]]; then headers=(-H "X-Consul-Token: $CONSUL_HTTP_TOKEN"); fi
  services=$(curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 "${headers[@]}" \
    "$CONSUL_HTTP_ADDR/v1/health/service/ticket-service?passing=true" 2>/dev/null) &&
    [[ "$services" == *"\"ID\":\"$TICKET_SERVICE_ID\""* ]]
}

if [[ -f "$WF/standalone/deployments/ticket-service.war" ]]; then
  echo 'Уберите WAR предыдущей лабораторной из standalone/deployments перед развёртыванием Ticket EAR.' >&2
  exit 1
fi
haproxy_config="$LAB_HOME/.runtime/haproxy.cfg"
sed -e "s/@BOOKING_HTTPS_PORT@/$BOOKING_HTTPS_PORT/g" \
  -e "s/@BOOKING_NODE1_PORT@/$BOOKING_NODE1_PORT/g" \
  -e "s/@BOOKING_NODE2_PORT@/$BOOKING_NODE2_PORT/g" \
  "$LAB_HOME/deploy/haproxy.cfg" > "$haproxy_config.next"
"$HAPROXY" -C "$LAB_HOME" -c -f "$haproxy_config.next"
haproxy_runtime=$(fingerprint "$(sha256sum < "$haproxy_config.next")" \
  "$(sha256sum < "$LAB_HOME/.runtime/booking-haproxy.pem")")
start_postgres
if ! consul_ready; then
  echo 'Запускаю Consul...'
  sed -e "s/@CONSUL_HTTP_PORT@/$CONSUL_PORT_BASE/g" \
    -e "s/@CONSUL_SERVER_PORT@/$((CONSUL_PORT_BASE + 1))/g" \
    -e "s/@CONSUL_LAN_PORT@/$((CONSUL_PORT_BASE + 2))/g" \
    -e "s/@CONSUL_WAN_PORT@/$((CONSUL_PORT_BASE + 3))/g" \
    "$LAB_HOME/deploy/consul.json.in" > "$LAB_HOME/.runtime/consul.json"
  mkdir -p "$LAB_HOME/.runtime/consul-data"
  SSL_CERT_FILE="$LAB_HOME/.runtime/wildfly.crt" nohup "$CONSUL" agent \
    -config-file="$LAB_HOME/.runtime/consul.json" -data-dir="$LAB_HOME/.runtime/consul-data" \
    > "$LAB_HOME/.runtime/consul.log" 2>&1 < /dev/null &
  printf '%s\n' "$!" > "$LAB_HOME/.runtime/consul.pid"
  wait_for 30 "Consul не готов. См. $LAB_HOME/.runtime/consul.log" consul_ready
fi
nginx_changed=false
sed -e "s/@TICKET_HTTPS_PORT@/$TICKET_HTTPS_PORT/g" \
    -e "s/@TICKET_BACKEND_PORT@/$TICKET_BACKEND_PORT/g" \
    -e "s/@TICKET_REDIRECT_PORT@/$TICKET_REDIRECT_PORT/g" \
    "$LAB_HOME/deploy/nginx.conf" > "$LAB_HOME/.runtime/nginx.conf.next"
"$NGINX" -p "$LAB_HOME/" -e "$LAB_HOME/.runtime/nginx.log" -c .runtime/nginx.conf.next -t
if ! cmp -s "$LAB_HOME/.runtime/nginx.conf.next" "$LAB_HOME/.runtime/nginx.conf"; then
  mv "$LAB_HOME/.runtime/nginx.conf.next" "$LAB_HOME/.runtime/nginx.conf"
  nginx_changed=true
else
  rm "$LAB_HOME/.runtime/nginx.conf.next"
fi
ticket_ready() {
  curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 --cacert "$LAB_HOME/.runtime/wildfly.crt" \
    "https://localhost:${1:-$TICKET_BACKEND_PORT}/tickets/health/ready" >/dev/null 2>&1
}
ticket_runtime=$(fingerprint "$CONSUL_HTTP_ADDR" "${CONSUL_HTTP_TOKEN:-}" "$TICKET_SERVICE_ID" \
  "$TICKET_ADVERTISE_HOST" "$TICKET_BACKEND_PORT" "$WILDFLY_HTTP_PORT" "$TICKET_EJB_MAX" "$TICKET_EJB_WAIT_SECONDS" \
  "$BOOKING_SERVICE_URL" "$(sha256sum "$BOOKING_CERTIFICATE")" "${TICKET_DATABASE_URL:-}" "${TICKET_DATABASE_USER:-}")
if admin_ready "$WILDFLY_ADMIN_PORT" &&
  [[ "$(cat "$LAB_HOME/.runtime/ticket-runtime.sha256" 2>/dev/null || true)" != "$ticket_runtime" ]]; then
  wildfly_cli --command=':shutdown'
  wait_for 30 'WildFly не завершился' admin_stopped "$WILDFLY_ADMIN_PORT"
fi
if admin_ready "$WILDFLY_ADMIN_PORT"; then
  echo 'WildFly уже работает.'
else
  echo 'Запускаю WildFly...'
  JAVA_OPTS="-Xms64m -Xmx384m -XX:ActiveProcessorCount=2 -Djava.net.preferIPv4Stack=true -Djboss.http.port=$WILDFLY_HTTP_PORT -Djboss.https.port=$TICKET_BACKEND_PORT -Djboss.management.http.port=$WILDFLY_ADMIN_PORT -Dticket.ejb.pool.max=$TICKET_EJB_MAX -Dticket.ejb.pool.wait=$TICKET_EJB_WAIT_SECONDS" \
    nohup "$WF/bin/standalone.sh" -b 0.0.0.0 -bmanagement 127.0.0.1 > "$LAB_HOME/.runtime/wildfly.log" 2>&1 < /dev/null &
  wildfly_launcher=$!
fi
echo 'Ожидаю готовности управления WildFly...'
deadline=$((SECONDS + 90))
while ! admin_ready "$WILDFLY_ADMIN_PORT"; do
  if ((SECONDS >= deadline)) || { [[ -n "${wildfly_launcher:-}" ]] && ! kill -0 "$wildfly_launcher" 2>/dev/null; }; then
    echo "WildFly не запустился. См. $LAB_HOME/.runtime/wildfly.log" >&2
    exit 1
  fi
  sleep 1
done
printf '%s\n' "$ticket_runtime" > "$LAB_HOME/.runtime/ticket-runtime.sha256"
echo 'Настраиваю пул Ticket EJB...'
wildfly_cli --file="$LAB_HOME/deploy/wildfly-ejb.cli"
if ! ticket_ready || ! cmp -s "$TICKET_EAR" "$LAB_HOME/.runtime/deployed-ticket.ear"; then
  echo 'Развёртываю Ticket EAR...'
  wildfly_cli --command="deploy \"$TICKET_EAR\" --force"
  cp "$TICKET_EAR" "$LAB_HOME/.runtime/deployed-ticket.ear"
fi
echo 'Ожидаю готовности Ticket API (до 90 секунд)...'
ready=false
deadline=$((SECONDS + 90))
next_notice=$((SECONDS + 10))
while ((SECONDS < deadline)); do
  if ticket_ready; then ready=true; break; fi
  if [[ -n "${wildfly_launcher:-}" ]] && ! kill -0 "$wildfly_launcher" 2>/dev/null; then
    echo "WildFly завершился при запуске. Причина в $LAB_HOME/.runtime/wildfly.log" >&2
    exit 1
  fi
  if ((SECONDS >= next_notice)); then
    echo 'WildFly ещё запускается...'
    next_notice=$((SECONDS + 10))
  fi
  sleep 1
done
[[ "$ready" == true ]] || { echo "WildFly не готов за 90 секунд. См. $LAB_HOME/.runtime/wildfly.log" >&2; exit 1; }
echo 'Ticket API готов.'
wait_for 30 "Ticket не прошёл проверку в Consul. См. $LAB_HOME/.runtime/consul.log" ticket_discovered
echo 'Проверяю HTTPS-вход и перенаправление HTTP...'
nginx_pid=''
[[ ! -f "$LAB_HOME/.runtime/nginx.pid" ]] || nginx_pid=$(< "$LAB_HOME/.runtime/nginx.pid")
if [[ "$nginx_pid" =~ ^[0-9]+$ ]] && kill -0 "$nginx_pid" 2>/dev/null; then
  if [[ "$nginx_changed" == true ]]; then
    "$NGINX" -p "$LAB_HOME/" -e "$LAB_HOME/.runtime/nginx.log" -c .runtime/nginx.conf -s reload
  else
    echo 'nginx уже работает.'
  fi
else
  "$NGINX" -p "$LAB_HOME/" -e "$LAB_HOME/.runtime/nginx.log" -c .runtime/nginx.conf
fi
gateway_ready=false
for ((i=0;i<5;i++)); do
  redirect_status=$(curl --noproxy '*' -s --connect-timeout 2 --max-time 3 -o /dev/null -w '%{http_code}' \
    "http://localhost:$TICKET_HTTPS_PORT/" || true)
  if [[ "$redirect_status" == 308 ]] && ticket_ready "$TICKET_HTTPS_PORT" && \
      curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 --cacert "$LAB_HOME/.runtime/wildfly.crt" \
        "https://localhost:$TICKET_HTTPS_PORT/" >/dev/null 2>&1; then
    gateway_ready=true; break
  fi
  sleep 1
done
[[ "$gateway_ready" == true ]] || {
  echo "HTTPS-вход или HTTP-редирект недоступен. См. $LAB_HOME/.runtime/nginx.log" >&2; exit 1;
}
echo 'HTTP перенаправляется на HTTPS; клиент и API доступны только по TLS.'
booking_ready() {
  curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 \
    "http://127.0.0.1:$1/booking/health/ready" >/dev/null 2>&1
}
booking_gateway_ready() {
  curl --noproxy '*' -fsS --connect-timeout 2 --max-time 3 --cacert "$BOOKING_CERTIFICATE" \
    "$BOOKING_SERVICE_URL/booking/health/ready" >/dev/null 2>&1
}
booking_runtime=$(fingerprint "$CONSUL_HTTP_ADDR" "${CONSUL_HTTP_TOKEN:-}" "$TICKET_SERVICE_URL" \
  "$TICKET_TRUSTSTORE" "$(sha256sum < "$TICKET_TRUSTSTORE")" "${TICKET_TRUSTSTORE_PASSWORD:-}")

start_booking_node() {
  local domain="$1" admin_port="$2" http_port="$3"
  local marker="$LAB_HOME/.runtime/$domain-booking-runtime.sha256"
  local deployed="$LAB_HOME/.runtime/$domain-booking.ear"
  local log="$PAYARA/glassfish/domains/$domain/logs/server.log"
  local listener="server-config.network-config.network-listeners.network-listener"
  local setting current applications
  local restart=false update=false
  local settings=(
    "$listener.http-listener-1.address=127.0.0.1"
    "$listener.http-listener-1.port=$http_port"
    "$listener.http-listener-1.enabled=true"
    "$listener.http-listener-2.enabled=false"
    "$listener.admin-listener.address=127.0.0.1"
    "server-config.ejb-container.steady-pool-size=$BOOKING_EJB_STEADY"
    "server-config.ejb-container.pool-resize-quantity=$BOOKING_EJB_RESIZE"
    "server-config.ejb-container.max-pool-size=$BOOKING_EJB_MAX"
    "server-config.monitoring-service.module-monitoring-levels.ejb-container=HIGH"
  )
  local changes=()

  if ! admin_ready "$admin_port"; then
    echo "Запускаю Payara $domain..."
    payara_start "$admin_port" "$domain"
  elif [[ "$(cat "$marker" 2>/dev/null || true)" != "$booking_runtime" ]]; then
    restart=true
  fi
  current=$(payara_admin "$admin_port" get "$listener.*" &&
    payara_admin "$admin_port" get 'server-config.ejb-container.*' &&
    payara_admin "$admin_port" get 'server-config.monitoring-service.module-monitoring-levels.ejb-container')
  for setting in "${settings[@]}"; do
    if ! grep -Fxq -- "$setting" <<< "$current"; then changes+=("$setting"); fi
  done
  if (("${#changes[@]}" > 0)); then
    payara_admin "$admin_port" set "${changes[@]}"
    restart=true
  fi
  if ! booking_ready "$http_port" || ! cmp -s "$BOOKING_EAR" "$deployed"; then
    update=true
    applications=$(payara_admin "$admin_port" list-applications)
    if awk '$1 == "booking-service" { found = 1 } END { exit !found }' <<< "$applications"; then
      payara_admin "$admin_port" undeploy booking-service
      restart=true
    fi
  fi
  if [[ "$restart" == true ]]; then
    payara_admin "$admin_port" stop-domain "$domain"
    wait_for 30 "Payara $domain не завершилась. См. $log" admin_stopped "$admin_port"
    payara_start "$admin_port" "$domain"
  fi
  if [[ "$update" == true ]]; then
    echo "Развёртываю Booking EAR в $domain..."
    payara_admin "$admin_port" deploy --name booking-service "$BOOKING_EAR"
    cp "$BOOKING_EAR" "$deployed"
  fi
  wait_for 60 "Booking в $domain не готов. См. $log" booking_ready "$http_port"
  printf '%s\n' "$booking_runtime" > "$marker"
}

start_booking_node domain1 "$PAYARA_ADMIN_PORT" "$BOOKING_NODE1_PORT"
if [[ ! -f "$PAYARA/glassfish/domains/domain2/config/domain.xml" ]]; then
  payara_admin "$BOOKING_NODE2_ADMIN" create-domain --portbase "$BOOKING_PAYARA_PORT_BASE" --nopassword domain2
fi
start_booking_node domain2 "$BOOKING_NODE2_ADMIN" "$BOOKING_NODE2_PORT"

mv "$haproxy_config.next" "$haproxy_config"
haproxy_pid=$(cat "$LAB_HOME/.runtime/haproxy.pid" 2>/dev/null || true)
if [[ "$haproxy_pid" =~ ^[0-9]+$ ]] && kill -0 "$haproxy_pid" 2>/dev/null; then
  if [[ "$(cat "$LAB_HOME/.runtime/haproxy.sha256" 2>/dev/null || true)" != "$haproxy_runtime" ]]; then
    kill -USR2 "$haproxy_pid"
  fi
else
  echo 'Запускаю HAProxy...'
  nohup "$HAPROXY" -W -db -C "$LAB_HOME" -f "$haproxy_config" -p "$LAB_HOME/.runtime/haproxy.pid" \
    >> "$LAB_HOME/.runtime/haproxy.log" 2>&1 < /dev/null &
fi
wait_for 30 "HAProxy не готов. См. $LAB_HOME/.runtime/haproxy.log" booking_gateway_ready
printf '%s\n' "$haproxy_runtime" > "$LAB_HOME/.runtime/haproxy.sha256"
echo 'Ticket зарегистрирован в Consul, оба узла Booking готовы за HAProxy.'
echo "Ticket API: https://helios.cs.ifmo.ru:$TICKET_HTTPS_PORT/tickets"
echo "Клиент: https://helios.cs.ifmo.ru:$TICKET_HTTPS_PORT/"
echo "Booking API: https://helios.cs.ifmo.ru:$BOOKING_HTTPS_PORT/booking/..."
