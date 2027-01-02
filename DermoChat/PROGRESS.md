# Dermo Chat — прогресс

Статус: **1.0.1: реализовано, проверено и опубликовано через CloudPub** (2026-01-02).

## Публикация

- `server.py` запущен на порту `9876` (SQLite: `dermo_chat.db`).
- Туннель CloudPub: `clo publish http 9876` → `https://critically-cultured-skater.cloudpub.ru` (GUID `a02c4125-e3f5-4b66-8368-68be17a89d8b`).
- Адрес туннеля подставлен по умолчанию в `loader.lua`, `src/util.lua`, `src/net.lua` и `chat.lua`.
- Проверка: `GET https://critically-cultured-skater.cloudpub.ru/health` возвращает `{"ok":true,...}`.

## Что сделано

- [x] `server.py`: HTTP API на стандартной библиотеке Python, SQLite WAL.
  - [x] Сессии (`join`/`leave`), presence (`last_seen`, `placeId`, `jobId`, `timezone`), `online`/`sameServer`.
  - [x] Друзья: добавление по `userId`/нику (Roblox API + поиск среди заходивших), удаление.
  - [x] DM и группы (до 10 друзей), права владельца, проверка доступа к каналам.
  - [x] Сообщения, редактирование, реакции, пинги, история с пагинацией, события для poll.
  - [x] Профили Roblox и информация об играх с кэшем; offline-режим `DERMO_OFFLINE=1`.
  - [x] Очистка старых событий (`MAX_EVENTS = 5000`) и сессий (7 дней).
- [x] Клиент:
  - [x] `json.lua`, `util.lua`, `net.lua`, `markdown.lua`, `theme.lua`.
  - [x] `chatview.lua`: переписка, markdown, карточки ссылок/`@join`/`@mytime`, реакции, edit, пинги, `[D]`.
  - [x] `profile.lua`: кастомная карточка профиля, статус, DM, friend toggle, Roblox link.
  - [x] `app.lua`: оболочка, вкладки Global/DM/Группы/Друзья/Настройки, модалки, контекстное меню, drag, масштабирование, poll/reconnect, замена CoreGui, autoexec.
  - [x] `init.lua`: защита от повторного запуска, открытие существующей панели.
  - [x] `tools/build.py`: сборка `chat.lua` с внутренним `require`.
  - [x] `loader.lua`: загрузка и запуск `chat.lua` в executor'е.
- [x] Документация: `README.md`, `CHANGELOG.md`, `PROGRESS.md`.
- [x] Тесты:
  - [x] `lua tests/test_core.lua .` — 75 проверок (JSON, Markdown, Util).
  - [x] `python3 tests/test_server.py` — 6 тестов API (offline, временная SQLite).
  - [x] `bash tests/run_client_tests.sh` — 130 проверок собранного `chat.lua` против реального `server.py` через headless mock Roblox.

## Проверенные сценарии клиента

Загрузка bundled `chat.lua` без доступа к `src/`; отсутствие утечек глобальных переменных; повторный запуск; подключение и bootstrap; отправка из UI; markdown; `@join`/`@mytime`; пинги и бейджи при неактивной вкладке; live-сообщения; редактирование (UI и события); реакции (live и через контекстное меню); карточка ссылки; телепорт по `@join`; профиль и переключение друга; добавление друга по нику; DM и пинг в DM; создание/переименование/удаление группы; autoexec-файл; переключатель Replace Original; destroy.

## Изменённые/созданные файлы

- `server.py`
- `loader.lua`
- `chat.lua` (сборка)
- `src/app.lua`, `src/chatview.lua`, `src/init.lua`, `src/json.lua`, `src/markdown.lua`, `src/net.lua`, `src/profile.lua`, `src/theme.lua`, `src/util.lua`
- `tools/build.py`
- `tests/test_core.lua`, `tests/test_server.py`, `tests/test_client.lua`, `tests/mock_roblox.lua`, `tests/http_bridge.py`, `tests/run_client_tests.sh`
- `README.md`, `CHANGELOG.md`, `PROGRESS.md`

## Ограничения проверки

- Реальный Roblox-клиент и executor в среде Termux недоступны. Визуальный рендеринг (размеры шрифтов, AutomaticSize у Roblox) проверяется по коду и в mock-модели; логика и сетевые сценарии проверены интеграционно.
- Сервер не аутентифицирует личность Roblox (использует `userId`/`username` от клиента), не имеет TLS и rate limit — предназначен для доверенной локальной сети.

## Следующие шаги

- При необходимости: визуальная доводка в реальном Roblox (позиция кнопки относительно CoreGui, размеры шрифтов), добавление аватарок/вложений и rate limiting на сервере.
