#!/usr/bin/env bash
set -euo pipefail
echo 'Запуск лабораторной: проверяю настройки и сервисы...'
LAB_HOME=$(cd "$(dirname "$0")/.." && pwd)
source "$LAB_HOME/.runtime/settings.sh"
# Настройки Java из интерактивного профиля не должны менять JVM этих серверов.
unset _JAVA_OPTIONS JDK_JAVA_OPTIONS
export BOOKING_SERVICE_URL="https://localhost:$BOOKING_HTTPS_PORT"
export BOOKING_CERTIFICATE="$LAB_HOME/.runtime/payara.crt"
export PATH="$JAVA_HOME/bin:$PATH"
export JAVA_TOOL_OPTIONS='-Xmx128m -XX:ActiveProcessorCount=1 -XX:+UseSerialGC'
WF="$LAB_HOME/runtime/wildfly-35.0.1.Final"
PAYARA="$LAB_HOME/runtime/payara6"
NGINX="$LAB_HOME/runtime/nginx/sbin/nginx"
TICKET_BACKEND_PORT="${TICKET_BACKEND_PORT:-28257}"
TICKET_REDIRECT_PORT="${TICKET_REDIRECT_PORT:-28258}"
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
for port in "$TICKET_HTTPS_PORT" "$TICKET_BACKEND_PORT" "$TICKET_REDIRECT_PORT"; do
  [[ "$port" =~ ^[0-9]{1,5}$ ]] && ((10#$port > 1023 && 10#$port < 65536)) || {
    echo "Некорректный порт: $port" >&2; exit 1;
  }
done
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
  "$PAYARA/bin/asadmin" --terse=true --port "$PAYARA_ADMIN_PORT" "$@"
}
admin_ready() {
  curl --noproxy '*' -s --connect-timeout 2 --max-time 3 --output /dev/null "http://127.0.0.1:$1"
}

if [[ -f "$WF/standalone/deployments/ticket-service.war" ]]; then
  echo 'Уберите WAR предыдущей лабораторной из standalone/deployments перед развёртыванием Ticket EAR.' >&2
  exit 1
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
    "https://localhost:${1:-$TICKET_BACKEND_PORT}/tickets" >/dev/null 2>&1
}
if admin_ready "$WILDFLY_ADMIN_PORT"; then
  echo 'WildFly уже работает.'
else
  echo 'Запускаю WildFly...'
  JAVA_OPTS="-Xms64m -Xmx384m -XX:ActiveProcessorCount=2 -Djava.net.preferIPv4Stack=true -Dticket.ejb.pool.max=$TICKET_EJB_MAX -Dticket.ejb.pool.wait=$TICKET_EJB_WAIT_SECONDS" \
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
  [[ "$(curl --noproxy '*' -s --connect-timeout 2 --max-time 3 --cacert "$LAB_HOME/.runtime/payara.crt" -o /dev/null -w '%{http_code}' \
    -X POST "https://localhost:$BOOKING_HTTPS_PORT/booking/person/0/cancel" || true)" == 400 ]]
}
if ! admin_ready "$PAYARA_ADMIN_PORT"; then
  echo 'Запускаю Payara...'
  payara_admin start-domain domain1
fi
echo 'Настраиваю пул Booking EJB...'
payara_settings=(
  "server-config.ejb-container.steady-pool-size=$BOOKING_EJB_STEADY"
  "server-config.ejb-container.pool-resize-quantity=$BOOKING_EJB_RESIZE"
  "server-config.ejb-container.max-pool-size=$BOOKING_EJB_MAX"
  "server-config.monitoring-service.module-monitoring-levels.ejb-container=HIGH"
)
payara_changes=()
for setting in "${payara_settings[@]}"; do
  if [[ "$(payara_admin get "${setting%%=*}")" != "$setting" ]]; then
    payara_changes+=("$setting")
  fi
done
if (("${#payara_changes[@]}" > 0)); then
  payara_admin set "${payara_changes[@]}"
  payara_admin restart-domain domain1
fi

if booking_ready && cmp -s "$BOOKING_EAR" "$LAB_HOME/.runtime/deployed-booking.ear"; then
  echo 'Payara и Booking уже работают.'
else
  applications=$(payara_admin list-applications)
  if awk '$1 == "booking-service" { found = 1 } END { exit !found }' <<< "$applications"; then
    # После снятия старого приложения освобождаем корневой контекст.
    payara_admin undeploy booking-service
    payara_admin restart-domain domain1
  fi
  echo 'Развёртываю Booking EAR...'
  payara_admin deploy --name booking-service "$BOOKING_EAR"
  cp "$BOOKING_EAR" "$LAB_HOME/.runtime/deployed-booking.ear"
fi
echo 'Ожидаю готовности Booking API (до 60 секунд)...'
ready=false
deadline=$((SECONDS + 60))
next_notice=$((SECONDS + 10))
while ((SECONDS < deadline)); do
  if booking_ready; then ready=true; break; fi
  if ((SECONDS >= next_notice)); then
    echo 'Booking ещё запускается...'
    next_notice=$((SECONDS + 10))
  fi
  sleep 1
done
[[ "$ready" == true ]] || { echo "Booking не готов за 60 секунд. См. $PAYARA/glassfish/domains/domain1/logs/server.log" >&2; exit 1; }
echo 'Оба сервиса готовы.'
echo "Ticket API: https://helios.cs.ifmo.ru:$TICKET_HTTPS_PORT/tickets"
echo "Клиент: https://helios.cs.ifmo.ru:$TICKET_HTTPS_PORT/"
echo "Booking API: https://helios.cs.ifmo.ru:$BOOKING_HTTPS_PORT/booking/..."
