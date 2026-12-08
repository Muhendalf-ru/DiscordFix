# 3proxy для Pesherkino Droute

Инструкция по установке и настройке SOCKS5-сервера для движка **Droute** в Pesherkino Fix.

- ОС: Ubuntu 22.04+ / Debian 12+
- SOCKS5 endpoint: `cdn.france.pesherkino.com:4444`
- TCP listener: `4444/tcp`
- UDP relay (клиентская сторона): `40000-40100/udp`
- Авторизация SOCKS5: без логина и пароля

> **Безопасность.** Если открыть порт 4444 всему интернету, получится публичный SOCKS5 без пароля. Текущая конфигурация ограничивает TCP по Discord TLS SNI, а UDP — по портам назначения. UDP-правило не проверяет, что IP назначения принадлежит Discord. Для строгого Discord-only UDP нужен актуальный список Discord IP/CIDR. Не используйте этот сервер как универсальный публичный прокси.

## 1. Установить 3proxy

Используется официальный APT-репозиторий 3proxy:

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

Проверь путь к бинарному файлу:

```bash
command -v 3proxy
3proxy --help
```

В примере ниже используется путь `/usr/bin/3proxy`. Если у тебя другой путь, укажи его в systemd unit на шаге 4.

Официальная документация: https://3proxy.org/doc/

## 2. Создать системного пользователя и каталоги

3proxy будет работать не от root, а от отдельного пользователя:

```bash
sudo useradd --system --no-create-home --shell /usr/sbin/nologin drouteproxy 2>/dev/null || true
sudo install -d -o drouteproxy -g drouteproxy -m 0750 /var/log/3proxy
sudo install -d -o root -g root -m 0755 /etc/3proxy
```

## 3. Создать конфигурацию SOCKS5

Создай или открой файл:

```bash
sudo nano /etc/3proxy/droute-socks5.cfg
```

Вставь конфигурацию целиком. Важно: строки `allow`, `parent` и `socks` — это **директивы внутри файла**, а не команды для ввода непосредственно в Linux shell.

```ini
# ==========================================
# PESHERKINO / NETHERUS
# Droute SOCKS5
# TCP: 4444
# UDP relay client-side range: 40000-40100
# ==========================================

nserver 8.8.8.8
nserver 8.8.4.4
nscache 65536

timeouts 1 5 30 60 180 1800 15 60
maxconn 200

log /var/log/3proxy/droute.log D
rotate 14

# SOCKS5 без запроса логина и пароля.
# ACL остаётся включённым.
auth iponly

# UDP: разрешаем UDP ASSOCIATE только для указанных портов назначения.
# Это фильтр по портам, а не по IP Discord.
allow * * * 19294-19344,50000-65535 UDPASSOC

# Фиксированный диапазон UDP relay на стороне клиента.
# Это портовый диапазон, который 3proxy сообщает SOCKS5-клиенту.
parent 1000 intport 0.0.0.0 40000-40100

# TCP: разрешённые порты для TLS/CONNECT.
# Следующая parent tls перенаправляет запрос на локальную проверку SNI.
allow * * * 443,2048,2053,2083,2087,2096,8443 CONNECT
parent 1000 tls 0.0.0.0 0

# TCP: Discord whitelist по hostname из TLS SNI.
allow * * discord.com,*.discord.com,discord.gg,*.discord.gg,discordapp.com,*.discordapp.com,discordapp.net,*.discordapp.net,discord.media,*.discord.media,discordcdn.com,*.discordcdn.com,discord.gift,*.discord.gift,discord.gifts,*.discord.gifts,discord.new,*.discord.new,discordstatus.com,*.discordstatus.com,discordsays.com,*.discordsays.com,discordactivities.com,*.discordactivities.com,discord-activities.com,*.discord-activities.com,discordpartygames.com,*.discordpartygames.com,discordmerch.com,*.discordmerch.com,dis.gd,*.dis.gd,discord-attachments-uploads-prd.storage.googleapis.com 443,2048,2053,2083,2087,2096,8443 CONNECT

# Всё, что не прошло ACL, запрещено.
deny *

# SOCKS5 listener.
# -p4444: порт SOCKS5.
# -i0.0.0.0: слушать на всех IPv4-интерфейсах.
# -e194.122.84.4: внешний IPv4 сервера, сообщаемый для UDP relay.
# -u: не запрашивать username/password.
# -U3: логировать и повторно авторизовывать каждое новое UDP-назначение.
socks -p4444 -i0.0.0.0 -e194.122.84.4 -u -U3
```

Сохрани файл: `Ctrl+O` → `Enter` → `Ctrl+X`.

### Что нужно заменить на другом сервере

В строке:

```ini
socks -p4444 -i0.0.0.0 -e194.122.84.4 -u -U3
```

замени `194.122.84.4` на публичный IPv4 именно этого VPS. Это адрес, который 3proxy сообщает клиенту для UDP relay.

Выставь права:

```bash
sudo chown root:drouteproxy /etc/3proxy/droute-socks5.cfg
sudo chmod 0640 /etc/3proxy/droute-socks5.cfg
```

### Проверить системный диапазон UDP-портов

```bash
sysctl net.ipv4.ip_local_port_range
```

Диапазон `40000-40100` должен находиться внутри системного диапазона. Например:

```text
net.ipv4.ip_local_port_range = 32768 60999
```

В таком случае `40000-40100` подходит. Если системный диапазон другой, выбери диапазон внутри него и одинаково укажи его в `intport` и UFW.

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

Если сервис не запустился, смотри причину:

```bash
sudo journalctl -u droute-socks5 -n 100 --no-pager
```

## 5. Открыть порты в UFW

Для публичного endpoint нужно разрешить **оба направления входящих подключений**:

- `4444/tcp` — подключение Droute к SOCKS5;
- `40000-40100/udp` — UDP relay после SOCKS5 UDP ASSOCIATE.

Сначала убедись, что SSH разрешён в firewall, чтобы не потерять доступ к серверу. Затем:

```bash
sudo ufw allow 4444/tcp comment "Pesherkino Droute SOCKS5"
sudo ufw allow 40000:40100/udp comment "Pesherkino Droute UDP relay"
sudo ufw reload
sudo ufw status numbered
```

Не открывай весь UDP-диапазон. В UFW должен быть открыт тот же диапазон, который задан в директиве `intport`.

Если не хочешь делать endpoint публичным, вместо правил для всех адресов разреши только известные IP клиентов, например:

```bash
sudo ufw allow from CLIENT_PUBLIC_IP to any port 4444 proto tcp
sudo ufw allow from CLIENT_PUBLIC_IP to any port 40000:40100 proto udp
```

Если UFW разрешает порты, но соединение снаружи не проходит, проверь также firewall/security group в панели VPS-провайдера.

## 6. Проверить сервис и TCP listener

На сервере:

```bash
systemctl status droute-socks5 --no-pager -l
ss -ltnp | grep ':4444'
sudo journalctl -u droute-socks5 -n 50 --no-pager
sudo tail -n 50 /var/log/3proxy/droute.log
```

Ожидается listener вида:

```text
LISTEN ... 0.0.0.0:4444 ...
```

Если listener отсутствует, проверь статус сервиса и журнал systemd.

### Проверка с Windows

Сначала проверь доступность TCP-порта:

```powershell
Test-NetConnection cdn.france.pesherkino.com -Port 4444
```

Ожидаемое значение:

```text
TcpTestSucceeded : True
```

Если `False` или timeout:
1. Проверь `ufw status numbered` на VPS — должно быть правило `4444/tcp`.
2. Проверь, что 3proxy слушает `0.0.0.0:4444`.
3. Проверь A-запись `cdn.france.pesherkino.com`.
4. Проверь firewall/security group провайдера.
5. Убедись, что порт 4444 не блокируется сетью клиента.

**Успешное DNS-разрешение не подтверждает доступность TCP-порта.**

## 7. Проверить TCP и Discord whitelist

Локально на сервере Discord должен проходить через SOCKS5:

```bash
curl -v --connect-timeout 10 \
  --socks5 127.0.0.1:4444 \
  https://discord.com/api/v10/gateway
```

Ожидаемый результат — успешный HTTP-ответ с JSON, содержащим адрес Discord Gateway.

Посторонний домен должен быть заблокирован:

```bash
curl -v --connect-timeout 10 \
  --socks5 127.0.0.1:4444 \
  https://example.com/
```

В этой схеме первая TCP ACL направляет TLS-соединение на локальную проверку SNI, а следующая ACL разрешает только домены из Discord whitelist. Поэтому не удаляй и не переставляй строки `allow` и `parent ... tls` без проверки логики ACL.

## 8. Проверить UDP relay

UDP-сокет может появиться только после того, как клиент установит SOCKS5 UDP ASSOCIATE. Поэтому отсутствие UDP-сокета сразу после запуска сервиса само по себе не означает неисправность.

Для проверки во время голосового звонка или Go Live открой два SSH-окна.

Первое — журнал 3proxy:

```bash
sudo tail -F /var/log/3proxy/droute.log
```

Второе — просмотр UDP-пакетов:

```bash
sudo tcpdump -ni any 'udp portrange 40000-40100 or udp portrange 19294-19344 or udp portrange 50000-65535'
```

Важно различать две проверки:

- **UDP ASSOCIATE успешно согласован** — SOCKS5-клиент и сервер договорились об адресе/порте relay.
- **Реальный UDP-трафик работает** — пакеты действительно проходят в обе стороны во время звонка или Go Live.

Первая проверка не доказывает вторую.

Если UDP не работает:
1. Проверь, что в конфиге есть `parent 1000 intport 0.0.0.0 40000-40100`.
2. Проверь, что UFW разрешает `40000:40100/udp`.
3. Проверь, что диапазон входит в `net.ipv4.ip_local_port_range`.
4. Проверь внешний IPv4 в параметре `-e`.
5. Проверь UDP firewall/security group у VPS-провайдера.
6. Проверь наличие реальных UDP-пакетов во время звонка.

## 9. Обслуживание и диагностика

Перезапуск после изменения конфигурации:

```bash
sudo systemctl restart droute-socks5
sudo systemctl status droute-socks5 --no-pager -l
```

Последние сообщения systemd:

```bash
sudo journalctl -u droute-socks5 -n 100 --no-pager
```

Просмотр лога 3proxy:

```bash
sudo tail -F /var/log/3proxy/droute.log
```

Проверка TCP listener:

```bash
sudo ss -ltnp | grep ':4444'
```

Проверка правил firewall:

```bash
sudo ufw status numbered
```

## 10. Эксплуатационные ограничения

- Не добавляй широкие маски вроде `*.googleapis.com`: это расширит TCP-доступ за пределы Discord.
- UDP ACL сейчас ограничивает только порты назначения. Он не подтверждает, что IP назначения принадлежит Discord.
- Для строгого Discord-only UDP потребуется актуальный список Discord IPv4/CIDR и правила ACL по адресам. Список нужно поддерживать в актуальном состоянии.
- `-u` отключает запрос логина и пароля. При открытом для всех UFW-порте это публичный прокси.
- Следи за исходящим трафиком, логами, количеством соединений и нагрузкой.
- Для ограничения доступа используй UFW allowlist по исходным IP и соответствующие client-IP ограничения в 3proxy.
- Не считай успешный TCP-тест доказательством работы UDP/Voice. Проверяй звонок и Go Live отдельно.

## Официальная документация

- 3proxy configuration: https://3proxy.org/doc/man5/3proxy.cfg.5.html
- 3proxy SOCKS service: https://3proxy.org/doc/man8/socks.8.html
- 3proxy source: https://github.com/3proxy/3proxy
