#!/usr/bin/env bash
set -uo pipefail

LAB_HOME=$(cd "$(dirname "$0")/.." && pwd) || exit 1
RUNTIME="$LAB_HOME/.runtime"
if [[ ! -r "$RUNTIME/settings.sh" ]]; then
  echo "Не найден файл настроек $RUNTIME/settings.sh" >&2
  exit 1
fi
source "$RUNTIME/settings.sh" || exit 1
export PATH="$JAVA_HOME/bin:$PATH"

WILDFLY="$LAB_HOME/runtime/wildfly-35.0.1.Final"
PAYARA="$LAB_HOME/runtime/payara6"
BOOKING_NODE2_ADMIN=$(("${BOOKING_PAYARA_PORT_BASE:-29300}" + 48))
failed=0

matches_process() {
  local pid="$1" marker="$2" command
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  command=$(tr '\0' ' ' 2>/dev/null < "/proc/$pid/cmdline") || return 1
  [[ "$command" == *"$marker"* ]]
}

wait_for_exit() {
  local pid="$1" marker="$2" deadline=$((SECONDS + 30))
  while matches_process "$pid" "$marker"; do
    if ((SECONDS >= deadline)); then
      return 1
    fi
    sleep 1
  done
}

stop_pid() {
  local pid_file="$1" marker="$2" pid
  [[ -r "$pid_file" ]] || return 0
  pid=$(< "$pid_file")
  matches_process "$pid" "$marker" || return 0
  kill -TERM "$pid" && wait_for_exit "$pid" "$marker"
}

stop_payara() {
  local domain="$1" port="$2" pid domain_home
  domain_home="$PAYARA/glassfish/domains/$domain"
  [[ -r "$domain_home/config/pid" ]] || return 0
  pid=$(< "$domain_home/config/pid")
  matches_process "$pid" "-Dcom.sun.aas.instanceRoot=$domain_home " || return 0
  "$PAYARA/bin/asadmin" --terse=true --host 127.0.0.1 --port "$port" stop-domain "$domain" &&
    wait_for_exit "$pid" "-Dcom.sun.aas.instanceRoot=$domain_home "
}

stop_wildfly() {
  local pid marker="-Djboss.home.dir=$WILDFLY "
  for pid in $(pgrep -x java); do
    if matches_process "$pid" "$marker"; then
      "$WILDFLY/bin/jboss-cli.sh" --connect --controller="127.0.0.1:$WILDFLY_ADMIN_PORT" \
        --command=':shutdown' && wait_for_exit "$pid" "$marker"
      return $?
    fi
  done
}

stop_postgres() {
  local pg_ctl=/usr/lib/postgresql/16/bin/pg_ctl data="$RUNTIME/pg"
  [[ -f "$data/PG_VERSION" ]] || return 0
  [[ -x "$pg_ctl" ]] || return 1
  if "$pg_ctl" -D "$data" status >/dev/null 2>&1; then
    "$pg_ctl" -D "$data" -m fast -w stop
  else
    [[ $? -eq 3 ]]
  fi
}

stop_component() {
  local name="$1"
  shift
  if "$@"; then
    echo "$name остановлен."
  else
    echo "Не удалось остановить $name." >&2
    failed=1
  fi
}

stop_component HAProxy stop_pid "$RUNTIME/haproxy.pid" "$RUNTIME/haproxy.cfg"
stop_component nginx stop_pid "$RUNTIME/nginx.pid" "$RUNTIME/nginx.log"
stop_component 'Payara domain2' stop_payara domain2 "$BOOKING_NODE2_ADMIN"
stop_component 'Payara domain1' stop_payara domain1 "$PAYARA_ADMIN_PORT"
stop_component WildFly stop_wildfly
stop_component Consul stop_pid "$RUNTIME/consul.pid" "-config-file=$RUNTIME/consul.json"
stop_component PostgreSQL stop_postgres
exit "$failed"
