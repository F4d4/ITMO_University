# СОА · Лабораторная работа №3

Два REST-сервиса управляют билетами и бронированиями. **Ticket** работает на WildFly, хранит билеты в PostgreSQL и отдаёт веб-клиент через nginx. **Booking** добавляет VIP-продажу и отмену бронирований. Он находит Ticket через Consul, а HAProxy распределяет запросы между двумя узлами Payara.

Каждый сервис собирается в EAR с веб-модулем WAR и модулем EJB JAR. REST-ресурсы вызывают бизнес-логику через удалённые интерфейсы `@Remote` компонентов Stateless EJB. Пулы экземпляров настраиваются на серверах приложений. Контракты описаны в [Ticket OpenAPI](spec/ticket-service.yaml) и [Booking OpenAPI](spec/booking-service.yaml).

## Запуск в Ubuntu 24.04 или WSL

Из корня проекта соберите и запустите приложения. Для чистой копии сначала выполните первичную настройку ниже.

```bash
source .runtime/settings.sh
export JAVA_HOME
mvn clean package &&
mkdir -p artifacts &&
cp ticket-ear/target/ticket-service.ear booking-ear/target/booking-service.ear artifacts/ &&
bash deploy/start.sh
```

Для следующих запусков достаточно `bash deploy/start.sh`. Остановка всей лабораторной вместе с локальной PostgreSQL — `bash deploy/stop.sh`. Билеты хранятся в `.runtime/pg`.

| Компонент | Локальный адрес |
|---|---|
| Веб-клиент | [https://localhost:28256/](https://localhost:28256/) |
| Ticket API | [https://localhost:28256/tickets](https://localhost:28256/tickets) |
| Готовность Booking через HAProxy | [https://localhost:29256/booking/health/ready](https://localhost:29256/booking/health/ready) |
| Consul UI | [http://localhost:28500/ui/](http://localhost:28500/ui/) |
| Статистика HAProxy | [http://localhost:28404/stats](http://localhost:28404/stats) |

Локальный HTTPS использует самоподписанные сертификаты. Для проверки через `curl` укажите `--cacert .runtime/wildfly.crt` для Ticket или `--cacert .runtime/payara.crt` для Booking.

<details>
<summary>Первичная настройка в чистой копии проекта</summary>

Выполняйте команды из корня проекта в файловой системе Ubuntu.

```bash
sudo apt update
sudo apt install -y openjdk-17-jdk maven postgresql-16 haproxy nginx libnginx-mod-stream curl unzip openssl

mkdir -p runtime/nginx/sbin .runtime
umask 077
export JAVA_HOME="/usr/lib/jvm/java-17-openjdk-$(dpkg --print-architecture)"
export PATH="$JAVA_HOME/bin:$PATH"

downloads=$(mktemp -d)
central=https://repo.maven.apache.org/maven2
curl -fLo "$downloads/wildfly.zip" "$central/org/wildfly/wildfly-dist/35.0.1.Final/wildfly-dist-35.0.1.Final.zip" &&
unzip -q "$downloads/wildfly.zip" -d runtime
curl -fLo "$downloads/payara.zip" "$central/fish/payara/distributions/payara/6.2025.1/payara-6.2025.1.zip" &&
unzip -q "$downloads/payara.zip" -d runtime
chmod +x runtime/wildfly-35.0.1.Final/bin/*.sh runtime/payara6/bin/asadmin

printf '%s\n' '#!/bin/sh' 'exec /usr/sbin/nginx -g "load_module /usr/lib/nginx/modules/ngx_stream_module.so;" "$@"' > runtime/nginx/sbin/nginx
chmod +x runtime/nginx/sbin/nginx
bash deploy/install-consul.sh
```

Создайте сертификаты для `localhost`:

```bash
keystore=runtime/wildfly-35.0.1.Final/standalone/configuration/application.keystore
keytool -genkeypair -alias server -keyalg RSA -keysize 2048 -validity 365 \
  -dname CN=localhost -ext SAN=dns:localhost -storetype JKS -storepass password -keypass password -keystore "$keystore"
keytool -exportcert -rfc -alias server -storepass password -keystore "$keystore" -file .runtime/wildfly.crt
keytool -importcert -noprompt -alias ticket -storetype PKCS12 \
  -storepass soa-local -keystore .runtime/ticket-trust.p12 -file .runtime/wildfly.crt
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=localhost \
  -addext subjectAltName=DNS:localhost -keyout .runtime/booking.key -out .runtime/payara.crt
cat .runtime/payara.crt .runtime/booking.key > .runtime/booking-haproxy.pem
```

Инициализируйте отдельную локальную PostgreSQL и сохраните настройки:

```bash
pg=/usr/lib/postgresql/16/bin
"$pg/initdb" -D "$PWD/.runtime/pg" -U soa_local -A trust --encoding=UTF8 --locale=C
"$pg/pg_ctl" -D "$PWD/.runtime/pg" -l "$PWD/.runtime/postgresql.log" \
  -o "-h 127.0.0.1 -p 55439 -k '$PWD/.runtime'" -w start
"$pg/psql" -h 127.0.0.1 -p 55439 -U soa_local -d postgres \
  -v ON_ERROR_STOP=1 -f deploy/postgres.sql \
  -c 'INSERT INTO soa_lab2_state (id, next_ticket_id, next_venue_id) VALUES (1, 1, 1);'

cat > .runtime/settings.sh <<EOF
JAVA_HOME="$JAVA_HOME"
TICKET_HTTPS_PORT=28256
WILDFLY_ADMIN_PORT=28290
BOOKING_HTTPS_PORT=29256
PAYARA_ADMIN_PORT=4848
TICKET_DATABASE_URL=jdbc:postgresql://127.0.0.1:55439/postgres
TICKET_DATABASE_USER=soa_local
TICKET_TRUSTSTORE="$PWD/.runtime/ticket-trust.p12"
TICKET_TRUSTSTORE_PASSWORD=soa-local
EOF
```

Вернитесь к командам сборки и запуска.

</details>
