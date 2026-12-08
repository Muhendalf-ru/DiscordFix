# Установка 3proxy для Pesherkino Droute

Инструкция для Ubuntu 22.04+ / Debian 12+.
Endpoint: `cdn.france.pesherkino.com:4444`.
Протокол: SOCKS5 без запроса логина и пароля.

> **Важно о публичном доступе.** SOCKS5 без пароля, открытый для всего интернета, остаётся публичным прокси. В этой конфигурации TCP ограничивается Discord whitelist по TLS SNI, а UDP ограничивается портами. Ограничение UDP только по портам **не гарантирует**, что назначения принадлежат Discord: для строгого Discord-only UDP нужен актуальный IP/CIDR allowlist Discord. Не размещайте на таком узле другие чувствительные сервисы и следите за трафиком.

## 1. Установить 3proxy

Используется официальный подписанный APT-репозиторий 3proxy.

```bash
sudo apt update
sudo apt install -y ca-certificates curl ufw

sudo curl -fsSL https://3proxy.org/repo/3proxy-release-key.asc \
  -o /usr/share/keyrings/3proxy.asc

sudo tee /etc/apt/sources.list.d/3proxy.sources >/dev/null <<'EOF'
Types: deb
URIs: https://3proxy.org/repo/deb
Suites: current
Components: main
Signed-By: /usr/share/keyrings/3proxy.asc
EOF

sudo apt update
sudo apt install -y 3proxy
```

Проверить бинарный файл:

```bash
command -v 3proxy
3proxy --help
```

Официальный репозиторий и инструкции: https://github.com/3proxy/3proxy

## 2. Создать пользователя и каталоги

Запускать сервис от отдельного непривилегированного пользователя:

```bash
sudo useradd --system --no-create-home --shell /usr/sbin/nologin drouteproxy 2>/dev/null || true
sudo install -d -o drouteproxy -g drouteproxy -m 0750 /var/log/3proxy
sudo install -d -o root -g root -m 0755 /etc/3proxy
```

## 3. Настроить 3proxy

Создать конфигурацию:

```bash
sudo tee /etc/3proxy/droute-socks5.cfg >/dev/null <<'EOF'
# ==========================================
# PESHERKINO / NETHERUS
# Droute SOCKS5
# Port: 4444
# ==========================================

nserver 8.8.8.8
nserver 8.8.4.4
nscache 65536

timeouts 1 5 30 60 180 1800 15 60
maxconn 200

log /var/log/3proxy/droute.log D
rotate 14

# SOCKS5 без запроса логина/пароля.
# ACL остаётся включённым; ниже правила открывают доступ публично.
auth iponly

# UDP relay: разрешены только Discord voice-подобные порты.
# ВНИМАНИЕ: это ограничение портов, а не проверка IP назначения.
allow * * * 19294-19344,50000-65535 UDPASSOC

# Фиксированный диапазон UDP relay на стороне клиента.
# Диапазон должен входить в net.ipv4.ip_local_port_range.
parent 1000 intport 0.0.0.0 40000-40100

# TCP CONNECT: допустимые порты HTTPS / Discord RTC.
allow * * * 443,2048,2053,2083,2087,2096,8443 CONNECT

# Извлечение hostname из TLS SNI для проверки whitelist.
parent 1000 tls 0.0.0.0 0

# Discord whitelist.
allow * * discord.com,*.discord.com,discord.gg,*.discord.gg,discordapp.com,*.discordapp.com,discordapp.net,*.discordapp.net,discord.media,*.discord.media,discordcdn.com,*.discordcdn.com,discord.gift,*.discord.gift,discord.gifts,*.discord.gifts,discord.new,*.discord.new,discordstatus.com,*.discordstatus.com,discordsays.com,*.discordsays.com,discordactivities.com,*.discordactivities.com,discord-activities.com,*.discord-activities.com,discordpartygames.com,*.discordpartygames.com,discordmerch.com,*.discordmerch.com,dis.gd,*.dis.gd,discord-attachments-uploads-prd.storage.googleapis.com 443,2048,2053,2083,2087,2096,8443 CONNECT

# Всё остальное запрещено.
deny *

# SOCKS5 listener.
# -u  = не запрашивать username/password.
# -U3 = логировать и повторно авторизовывать каждое новое UDP-назначение.
socks -p4444 -i0.0.0.0 -e194.122.84.4 -u -U3
EOF

sudo chown root:drouteproxy /etc/3proxy/droute-socks5.cfg
sudo chmod 0640 /etc/3proxy/droute-socks5.cfg
```

### Важные параметры

- `-p4444` — TCP-порт SOCKS5.
- `-i0.0.0.0` — слушать на всех IPv4-интерфейсах.
- `-u` — не запрашивать SOCKS5 username/password.
- `-U3` — логировать и повторно проверять каждое новое UDP-назначение.
- `intport 40000-40100` — фиксированный диапазон портов UDP relay, на которые подключается клиент.
- `parent ... tls` — позволяет проверять hostname по TLS SNI для TCP CONNECT.

В этой конфигурации `194.122.84.4` — публичный IPv4 текущего server-1. На другом сервере замените его на фактический публичный IPv4 узла: именно этот адрес 3proxy должен сообщать клиенту для UDP relay.

Проверить системный диапазон ephemeral ports:

```bash
cat /proc/sys/net/ipv4/ip_local_port_range
```

Если диапазон `40000-40100` не входит в системный диапазон, измените его в конфигурации 3proxy на подходящий свободный диапазон и используйте тот же диапазон в UFW.

## 4. Создать systemd service

```bash
sudo tee /etc/systemd/system/droute-socks5.service >/dev/null <<'EOF'
[Unit]
Description=Pesherkino Droute SOCKS5 Proxy
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=drouteproxy
Group=drouteproxy
ExecStart=/usr/bin/3proxy /etc/3proxy/droute-socks5.cfg
Restart=on-failure
RestartSec=3
LimitNOFILE=65535
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/var/log/3proxy

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now droute-socks5
sudo systemctl status droute-socks5 --no-pager -l
```

Если `command -v 3proxy` показал путь, отличный от `/usr/bin/3proxy`, исправьте `ExecStart` в unit-файле.

## 5. Открыть порты в UFW

Для публичного endpoint без пароля:

```bash
sudo ufw allow 4444/tcp comment "Pesherkino Droute SOCKS5"
sudo ufw allow 40000:40100/udp comment "Pesherkino Droute UDP relay"
sudo ufw reload
sudo ufw status numbered
```

Не открывайте весь UDP ephemeral range. Разрешайте только диапазон, указанный в `intport`.

Если сервер уже использует UFW, не выполняйте `ufw enable` вслепую: сначала проверьте, что SSH-порт разрешён, иначе можно потерять доступ к серверу.

## 6. Проверить запуск

```bash
systemctl status droute-socks5 --no-pager -l
ss -ltnp | grep ':4444'
sudo journalctl -u droute-socks5 -n 100 --no-pager
sudo tail -n 100 /var/log/3proxy/droute.log
```

Ожидается TCP listener на `0.0.0.0:4444`.

UDP relay-сокет появляется после SOCKS5 UDP ASSOCIATE, поэтому отсутствие UDP-сокета сразу после запуска сервиса само по себе не означает ошибку.

## 7. Проверить TCP и whitelist

Discord должен проходить:

```bash
curl -v --connect-timeout 10 \
  --socks5 127.0.0.1:4444 \
  https://discord.com/api/v10/gateway
```

Ожидаемый ответ — JSON с адресом Discord Gateway.

Посторонний домен должен быть заблокирован:

```bash
curl -v --connect-timeout 10 \
  --socks5 127.0.0.1:4444 \
  https://example.com/
```

Проверка с `--socks5` выполняет DNS-разрешение на клиенте, что соответствует текущему поведению Droute/Weave: сервер получает IP назначения, а TLS SNI используется для проверки hostname.

## 8. Проверить UDP

Проверка только SOCKS5 UDP ASSOCIATE подтверждает согласование relay, но **не доказывает**, что Discord Voice действительно передаёт UDP-пакеты.

Проверяйте во время реального голосового звонка или Go Live:

```bash
sudo journalctl -u droute-socks5 -f
```

В другом окне:

```bash
sudo tcpdump -ni any 'udp portrange 40000-40100 or udp portrange 19294-19344 or udp portrange 50000-65535'
```

Если UDP relay не работает:
1. Убедитесь, что UFW разрешает UDP `40000-40100`.
2. Проверьте `intport` и `net.ipv4.ip_local_port_range`.
3. Убедитесь, что сервер объявляет клиенту корректный внешний IPv4 через `-e`.
4. Проверьте, что облачный firewall провайдера также пропускает этот UDP-диапазон.
5. Проверьте реальный UDP-трафик во время звонка — одной успешной UDP ASSOCIATE-проверки недостаточно.

## 9. Логи и обслуживание

```bash
# Перезапустить
sudo systemctl restart droute-socks5

# Статус
sudo systemctl status droute-socks5 --no-pager -l

# Последние события systemd
sudo journalctl -u droute-socks5 -n 100 --no-pager

# Смотреть журнал 3proxy
sudo tail -F /var/log/3proxy/droute.log

# Проверить конфигурацию и listener
sudo ss -ltnup | grep -E ':4444|:40000'
```

После изменения конфигурации:

```bash
sudo systemctl restart droute-socks5
sudo systemctl status droute-socks5 --no-pager -l
```

## 10. Что важно для эксплуатации

- Не добавляйте широкие доменные маски вроде `*.googleapis.com`: это расширит TCP-доступ за пределы Discord.
- Текущий UDP ACL ограничивает порты, но не Discord IP. Для строгого Discord-only UDP сформируйте и регулярно обновляйте список Discord IPv4/CIDR и разрешайте только эти назначения.
- SOCKS5 без пароля открыт всем, кто может достучаться до порта. Контролируйте исходящий трафик, число соединений и нагрузку; при злоупотреблениях временно закрывайте endpoint на firewall.
- Если нужно закрыть доступ для всех, кроме известных адресов, ограничьте входящие `4444/tcp` и `40000:40100/udp` по исходным IP в UFW и добавьте соответствующие client-IP ACL в 3proxy.
- Не используйте этот endpoint как универсальный прокси для произвольного трафика.
