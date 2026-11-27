# Разработка

[← Назад к README](../README.md)

## Требования

- Go 1.27.1 или новее (минимальная версия указана в `go.mod`; `GOTOOLCHAIN=local`)

## Установка

Установите требуемую версию Go для приложения и обязательных проверок. Node.js
не требуется: `TestLogUIRegression` запускается только по явному запросу и не
входит в обязательные CI-проверки.

Чтобы отдельно запустить проверку UI-контроллера (требуется Node.js):

```bash
MIHOMO_RUN_NODE_UI_TEST=1 go test ./internal/manager -run '^TestLogUIRegression$'
```


## Команды

```bash
mkdir -p .tmp
go build -trimpath -ldflags '-w -s' -o .tmp/mihomo-manager ./cmd/mihomo-manager
go run ./cmd/mihomo-manager
go test -race ./...
go vet ./...

# Регрессионные тесты shell-скриптов
for test in tests/scripts/*-test.sh; do bash "$test"; done
```

## CI

`.github/workflows/verify.yml` запускается для pull request, push в `main`
и вручную. Он выполняет `gofmt`, `go vet`, `go test -race`, сборку менеджера,
проверку синтаксиса всех shell-скриптов и все `tests/scripts/*-test.sh`;
отдельная задача проверяет кросс-сборки.

Тесты с реальным Mihomo и интерактивной браузерной приёмкой требуют локальных
бинарных файлов или ручного участия и в CI автоматически не выполняются.

## Локальная сборка и запуск

```bash
./build-local.sh           # собрать всё
./build-local.sh start     # запустить ядро + менеджер
./build-local.sh stop
./build-local.sh restart
./build-local.sh status
./build-local.sh logs
./build-local.sh test-sub
./build-local.sh clean
```

## Ручная кросс-компиляция

```bash
mkdir -p .tmp
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  go build -o .tmp/mihomo-manager-linux-amd64 ./cmd/mihomo-manager
```

## Приёмка

### С реальным ядром

```bash
export MIHOMO_TEST_BINARY=/абсолютный/путь/к/mihomo
export YQ_TEST_BINARY=/абсолютный/путь/к/yq
go test -race ./...
```

Обращается к локальной тестовой HTTPS-точке через реальный Mihomo,
**не изменяет** брандмауэр и **не обращается** к публичной сети.

### Браузерная приёмка

```bash
export MIHOMO_UI_ACCEPTANCE=1
export MIHOMO_UI_ACCEPTANCE_STOP=/абсолютный/путь/к/маркеру
go test ./internal/manager -run '^TestUIAcceptanceServer$' -v -timeout 4m
```

Откройте напечатанный локальный URL, используйте тестовый ключ `example`,
нажмите обновление. Ожидается отображение успешного отката после сбоя
5-секундной проверки. После подтверждения создайте файл-маркер остановки.

Для проверки сбоя скрипта подготовки:

```bash
export MIHOMO_UI_ACCEPTANCE_FAILURE=1
```

Ожидается закрытие прогресса после завершения обновления и отчёт об
отклонении обновления через всплывающее уведомление.

## Требования к тестам

Реальная приёмка systemd, nftables и сети Google требует тестового
сервера Linux.

## Смотрите также

- [architecture.md](architecture.md) — структура проекта
- [deployment.md](deployment.md) — публикация