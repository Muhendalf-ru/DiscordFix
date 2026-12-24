# DiscordFix

Скрипт автоматически находит установленный Discord, закрывает его перед изменением файлов, скачивает актуальный релиз Discord Drover, устанавливает нужные файлы и создаёт `drover.ini`.

## Быстрый запуск

Перед запуском из интернета просмотрите скрипт и запускайте только доверенную ветку. Тестовая ветка изменений: `cline/privacy-safety-fixes`.

```powershell
$url = "https://raw.githubusercontent.com/Muhendalf-ru/DiscordFix/cline/privacy-safety-fixes/Pesherkino-Discord.ps1"
$path = Join-Path $env:TEMP 'Pesherkino-Discord-test.ps1'
$source = Invoke-WebRequest -UseBasicParsing -Uri $url
# Windows PowerShell 5.1 assumes ANSI for downloaded scripts without a BOM.
# Write UTF-8 with BOM so Russian text parses correctly on PS 5.1 and PS 7.
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($path, [string]$source.Content, $utf8Bom)
notepad $path # Проверьте содержимое перед запуском
# После проверки:
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $path
```

Запуск в этой ветке не меняет `main`. Изменённая версия запрашивает явное подтверждение перед отправкой диагностического архива; `-NoUpload` сохраняет логи локально.


Загрузка удаляет возможный невидимый UTF-8 BOM (`U+FEFF`) в начале ответа перед выполнением. Это обеспечивает корректный запуск в Windows PowerShell 5.1, если источник или HTTP-слой возвращает BOM.

## Возможности

- Discord Stable, Canary и PTB.
- Поиск Discord в стандартных каталогах и через реестр Windows.
- Автоматическое закрытие запущенного Discord перед установкой и Repair.
- Установка и переустановка Discord Drover.
- Починка Telegram Web одной кнопкой: обновление списка IP при необходимости, проверка TCP/TLS и запись рабочего IP в `hosts` с резервной копией.
- Проверка статуса Telegram Web Fix и доступности выбранного IP; отключение фикса удаляет только отмеченный скриптом блок из `hosts`.
- Проверка актуального релиза и SHA-256, если digest опубликован GitHub.
- Проверка реального HTTP CONNECT до Discord через proxy.
- Проверка HTTPS-доступа к `updates.discord.com` через proxy перед выбором сервера.
- Проверка, что посторонние сайты через proxy заблокированы.

## Серверный SOCKS5 для Droute

Инструкция по установке и настройке 3proxy на Ubuntu/Debian:

**[Установка 3proxy для Pesherkino Droute](docs/3proxy-droute.md)**

Endpoint Droute использует SOCKS5 на порту `:4444`; Drover продолжает использовать HTTP proxy на порту `:5555`.

## Совместимость

- Не используйте одновременно с Zapret.
- Не используйте одновременно с VPN в TUN-режиме.
- Скрипт не меняет системный proxy Windows.
- Для изменения `hosts` Windows запросит подтверждение администратора.

## Telegram Web

В главном меню выберите **«Починить Telegram Web»** (клавиша **9**). Скрипт обновит список адресов, если локальный кэш отсутствует или старше 24 часов, проверит доступность IP и TLS для `web.telegram.org`, затем сохранит рабочий адрес в `hosts` и сбросит DNS-кэш. Для записи потребуется подтвердить запрос UAC. Исходный `hosts` сохраняется в `%LOCALAPPDATA%\Pesherkino\TelegramWebFix\backup\hosts.backup`.

Пункт **«Статус Telegram Web»** (клавиша **T**, в текстовом меню — **10**) показывает состояние записи в `hosts`, сохранённый IP, результат проверки TCP/TLS и путь к резервной копии. Пункт **«Отключить Telegram Web Fix»** (клавиша **D**, в текстовом меню — **11**) удаляет только блок `# telegram-web-fix`, созданный скриптом, и сбрасывает DNS-кэш. Перед изменением текущий `hosts` сохраняется в `hosts-last.backup`; исходная копия остаётся в `hosts.backup`. Остальные записи `hosts` не затрагиваются.

После включения фикса откройте **https://web.telegram.org/k/** или **https://web.telegram.org/a/**. Чтобы подобрать новый адрес, снова нажмите **9**.

## Благодарность Discord Drover

Этот проект использует **Discord Drover** для перенаправления сетевых соединений Discord через HTTP proxy.

Большое спасибо автору и участникам проекта **Discord Drover** за разработку и поддержку инструмента.

Оригинальный проект:

**[hdrover/discord-drover](https://github.com/hdrover/discord-drover)**

`DiscordFix` не является заменой Discord Drover. Файлы Discord Drover загружаются из официальных релизов оригинального репозитория.

## Благодарность Droute

Этот проект также использует **Droute** — инструмент для интеграции SOCKS5-прокси непосредственно в Discord. Благодаря Droute DiscordFix может направлять через SOCKS5 не только обычный TCP-трафик, но и UDP-трафик, необходимый для голосовых каналов и трансляций.

Большое спасибо **snowluwu**, автору Droute, и всем участникам проекта за разработку, открытый исходный код и проделанную работу. Отдельно благодарим за поддержку автоматического восстановления интеграции после обновлений Discord.

Оригинальный проект:

**[snowluwu/droute](https://github.com/snowluwu/droute)**

Droute является самостоятельным сторонним проектом. DiscordFix использует его релизы и не претендует на авторство Droute.

## Благодарность Telegram Web Fix

Подбор IP для Telegram Web и безопасное обновление отмеченного блока `hosts` реализованы с опорой на подход проекта **Telegram Web Fix**.

Большое спасибо автору и участникам проекта за открытую реализацию и подробную документацию.

Оригинальный проект:

**[frdlss-prog/telegram-web-fix](https://github.com/frdlss-prog/telegram-web-fix)**
