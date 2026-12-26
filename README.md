# Лабораторная работа №2 — Docker

Контейнеризация веб-приложения заметок из Лабы 0 (Flask + Gunicorn + PostgreSQL + Nginx) с разбором плохих практик сборки, многоэтапным Dockerfile, запуском через docker-compose.yml и анализом ошибок эксплуатации.

## Состав проекта

- app.py — backend на Flask (GET /api/notes, POST /api/notes, отдача static/index.html, функция init_db() для создания таблицы notes)
- static/index.html — клиентская страница (static/index.bak — резервная копия)
- requirements.txt — зависимости Python (flask, psycopg2-binary)
- nginx.conf — раздача статики и проксирование /api/ на http://backend:5000/api/
- .dockerignore — исключение лишних файлов из контекста сборки
- Dockerfile.bad — «плохой» Dockerfile с антипаттернами
- Dockerfile — «хороший» multi-stage Dockerfile (python:3.12-slim, appuser, gunicorn, HEALTHCHECK)
- docker-compose.yml — связка db (postgres:16-alpine), backend и frontend (nginx:1.27-alpine), том pgdata, сети backend_net и frontend_net

## 1. Плохой и хороший Dockerfile

### Плохой образ (Dockerfile.bad)

    FROM python:latest
    WORKDIR /app
    COPY . .
    RUN pip install -r requirements.txt
    CMD ["python","app.py"]

Реализованные bad practices:
- Плавающий тег :latest — сборка не воспроизводима во времени.
- COPY . . до установки зависимостей — любое изменение кода сбрасывает кэш pip.
- Запуск от root и через dev-сервер python app.py (debug=True) — нет изоляции прав и продакшен-сервера.
- Отсутствуют multi-stage build и HEALTHCHECK.

### Хороший образ (Dockerfile)

    FROM python:3.12-slim AS builder
    WORKDIR /build
    ENV PYTHONDONTWRITEBYTECODE=1
    ENV PYTHONUNBUFFERED=1
    COPY requirements.txt .
    RUN pip install --no-cache-dir --prefix=/install -r requirements.txt gunicorn

    FROM python:3.12-slim AS runtime
    WORKDIR /app
    ENV PYTHONDONTWRITEBYTECODE=1
    ENV PYTHONUNBUFFERED=1
    ENV PATH="/install/bin:${PATH}"
    RUN apt-get update && apt-get install -y --no-install-recommends curl && rm -rf /var/lib/apt/lists/*
    RUN groupadd -r appgroup && useradd -r -g appgroup -u 10001 appuser
    COPY --from=builder /install /install
    COPY --chown=appuser:appgroup requirements.txt .
    COPY --chown=appuser:appgroup app.py .
    COPY --chown=appuser:appgroup static ./static
    USER appuser
    EXPOSE 5000
    HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 CMD curl -fsS [http://127.0.0.1:5000/api/notes](http://127.0.0.1:5000/api/notes) >/dev/null || exit 1
    CMD ["sh","-c","python -c 'import app; app.init_db()' && exec gunicorn --bind 0.0.0.0:5000 --workers 2 app:app"]

Как исправлено:
- Зафиксирован базовый образ python:3.12-slim.
- Добавлен multi-stage build (builder -> runtime) с установкой зависимостей в /install и очисткой apt.
- Порядок слоёв выстроен под кэш (сначала requirements.txt, затем исходники) + добавлен .dockerignore.
- Настроен непривилегированный пользователь appuser (UID 10001) и HEALTHCHECK.
- Вместо dev-сервера используется gunicorn (2 воркера).

## 2. Стек в docker-compose.yml и сетевая изоляция

- db (postgres:16-alpine) — хранит данные в именованном томе pgdata, подключён к backend_net, проходит healthcheck через pg_isready.
- backend — собирается из Dockerfile, подключён к backend_net и frontend_net, ждёт healthy от db.
- frontend (nginx:1.27-alpine) — пробрасывает 8080:80, подключён только к frontend_net, проксирует /api/ на backend:5000.
- Прямого доступа из frontend в db нет, так как frontend не входит в backend_net.

## 3. Плохие практики эксплуатации контейнера

- Дефолтный пароль ${DB_PASS:-postgres} в docker-compose.yml вместо отдельного управления секретами.
- Вызов app.init_db() прямо в CMD контейнера вместо выноса миграций в отдельный шаг.

## 4. Команды для проверок и скриншотов

Примечание: локальный dockerd в Termux на планшете ограничен ядром и cgroups, поэтому финальные замеры и скриншоты нужно снять на окружении с полноценным Docker Engine.

- Размер и сборка: docker build -f Dockerfile.bad -t notes:bad . && docker build -f Dockerfile -t notes:good . && docker images | grep notes
- Пользователь: docker run --rm --entrypoint whoami notes:good
- Кэш после правки 1 строки в app.py: time docker build -f Dockerfile.bad -t notes:bad . и time docker build -f Dockerfile -t notes:good .
- Запуск и том pgdata: docker compose up -d --build && docker compose ps
- Проверка изоляции сети: docker compose exec frontend sh -c 'nc -zv db 5432 || wget -qO- http://db:5432'

## 5. Скриншоты

- Запуск всех контейнеров (docker compose ps)
- Размеры образов (docker images) и whoami
- Замеры time docker build до/после правки строки
- Запись в БД после пересоздания контейнера db (том pgdata)
- Ошибка соединения при попытке frontend достучаться до db
