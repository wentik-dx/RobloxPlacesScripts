# Dermo Chat — прогресс

Статус: **26.2: реализовано, проверено и опубликовано** (2026-01-02).

## Публикация

- `server.py` версии `26.2` запущен на `0.0.0.0:9876` (SQLite: `dermo_chat.db`; миграция `reply_to`/`deleted`/`deleted_at` применена, бэкап БД в `/data/data/com.termux/files/usr/tmp/opencode/dermo_runtime/dermo_chat.db.bak-26.2`).
- Туннель CloudPub: `https://critically-cultured-skater.cloudpub.ru` (GUID `a02c4125-e3f5-4b66-8368-68be17a89d8b`, PID `13184`).
- Клиент и загрузчик опубликованы в `wentik-dx/RobloxPlacesScripts` (`main`, каталог `DermoChat/`): `chat.lua`, `loader.lua`, `server.py`, `src/`, `tests/`, `tools/`, документация.
- Проверка production: `GET https://critically-cultured-skater.cloudpub.ru/health` → `version: 26.2`, `features: ["reply","delete","search","typing","emoji","i18n","icons"]`.

## Что сделано в 26.2

- [x] UI: новая палитра, градиенты, карточки, 101 Lucide-иконка (`src/icons.lua`, `rbxassetid://` + sprite rect).
- [x] Локализация `src/locale.lua`: `en` по умолчанию, `ru`; все экраны, подсказки, модалки, ошибки сервера; переключатель в Settings, сохранение в `config.language`.
- [x] Composer: исправлено позиционирование нижней панели, поле ввода и кнопка отправки всегда видны.
- [x] Settings: скроллинг (`ScrollingEnabled`, `AutomaticCanvasSize.Y`, обновление CanvasSize), карточка Language, Autoexec, About.
- [x] Автоexec: перебор папок исполнителя, проверка чтением, retry-загрузчик, обновление при смене сервера, восстановление при запуске.
- [x] Loader: retry, несколько HTTP-транспортов, ожидание загрузки игры, английские сообщения.
- [x] Новые фичи чата: reply, delete (мягкое удаление), поиск с переходом, typing-индикатор, emoji picker, copy text, jump to latest.
- [x] Сервер: `FEATURES`, `/api/message`, `/api/search`, `/api/messages/delete`, `/api/typing`, `replyTo`, события `message_delete`, миграция БД, очистка typing при отправке/выходе.
- [x] Тесты: `test_core` — 111, `test_server.py` — 9, `test_client` — 193 проверки / 55 HTTP-запросов; `luac5.4 -p` и `py_compile` проходят.

## Проверенные сценарии клиента

Загрузка bundled `chat.lua` без доступа к `src/`; язык по умолчанию English и переключение на русский; `rbxassetid://`-иконки; скроллинг Settings; отправка из UI; markdown; `@join`/`@mytime`; пинги и бейджи; live-сообщения; редактирование; реакции; reply; удаление своего сообщения; поиск; typing; emoji-пикер; карточка ссылки; телепорт; профиль; друзья; DM; группы (создание/переименование/удаление); autoexec; Replace Original; destroy.

## Ограничения проверки

- Реальный Roblox-клиент и executor в Termux недоступны: визуальный рендеринг и поведение конкретных исполнителей проверяются по коду, mock Roblox-окружению и HTTP-интеграции.
- Аутентификация Roblox-аккаунта остаётся клиентской (`userId`/`username`), rate limit не добавлен; сервер рассчитан на доверенное использование через HTTPS-туннель.

## Следующие шаги

- При необходимости: визуальная доводка в реальном Roblox, rate limiting, вложения/аватарки в сообщениях.
