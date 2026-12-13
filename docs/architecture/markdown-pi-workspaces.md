# Markdown и Pi в Neovim на Linux

**Для работы с текстом я бы выбрал Kitty + Neovim + [carderne/pi-nvim](https://github.com/carderne/pi-nvim).**
В [соседних окнах Kitty](https://sw.kovidgoyal.net/kitty/layouts/#the-splits-layout) откройте Neovim и обычный `pi` из одной папки.
Выделите абзац в Neovim, вызовите `:Pi`, напишите «Сократи вдвое, сохрани ссылки» и нажмите Enter.
Ответ появится в привычном терминальном интерфейсе Pi (TUI). Диалог `:Pi` также отправляет имя файла.

## Что даёт каждый вариант

- **[Herdr 0.9.5](https://github.com/herdrdev/herdr/blob/v0.9.5/README.md) + Neovim** — редактор и Pi работают в отдельных терминальных панелях.
  Можно отключиться и вернуться, не останавливая процессы. [Интеграция Herdr с Pi](https://herdr.dev/docs/integrations/) сообщает статус агента и помогает возобновить сессию после перезапуска сервера.
- **[carderne/pi-nvim](https://github.com/carderne/pi-nvim#how-it-works)** дополняет и Kitty, и Herdr: передаёт выделение или весь буфер в уже открытый Pi.
  Нужны плагин Neovim и [расширение Pi](https://github.com/carderne/pi-nvim/blob/main/index.ts). Они общаются через Unix-сокет, не запуская `pi --mode rpc`.
  Если открыто несколько сессий, адресата можно выбрать через `:PiSessions`.
- **[zgs225/pi2.nvim](https://github.com/zgs225/pi2.nvim)** — если хочется вести чат и сравнивать правки прямо в Neovim.
  Плагин [запускает `pi --mode rpc`](https://github.com/zgs225/pi2.nvim/blob/main/lua/pi/cli.lua) и сам рисует интерфейс во вкладке редактора.
  Это не TUI Pi: [в RPC у Pi 1.10.0](https://github.com/earendil-works/pi/blob/v1.10.0/packages/coding-agent/docs/rpc-extension-ui.md#limitations) недоступны, например, произвольные окна расширений через `ctx.ui.custom()`.

## Если основное окно — Herdr

- **[ChmaraX/herdr-nvim для терминала](https://github.com/ChmaraX/herdr-nvim/blob/main/TUI.md)**: в каждой вкладке можно показать или спрятать боковую панель Neovim, выбрать документ из истории работы агента и отправить комментарии. Скрытие сохраняет буферы, закрытие вкладки Herdr — нет. Встроенный [просмотр Markdown и изображений](https://github.com/ChmaraX/herdr-nvim#features) описан для отдельного графического приложения, а не для терминального плагина.
- **[herdr-context.nvim](https://github.com/makyinmars/herdr-context.nvim)** позволяет выбрать агента, написать сообщение к выделенному тексту и по умолчанию вставить его без отправки (`submit = false`). Это ближе к `QQ`, чем немедленная отправка через `:Pi`. Эти два способа передачи текста — альтернативы.
- Без плагинов: в папке проекта `herdr --session md-test`, затем `pi`, `Ctrl+B` и `v`, во второй панели `nvim`. В самом [Pi](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/keybindings.md) `Ctrl+G` по умолчанию открывает внешний редактор. `Ctrl+B`, затем `q` [отключает клиент](https://herdr.dev/docs/session-state/), не завершая процессы на сервере.

В этой конфигурации `QQ`, `zo`/`zc` и очистка копируемого текста Pi работают с терминалом внутри Neovim, не с соседней панелью. Переносить все проекты до проверки этих сценариев не стоит.

Проверено по документации, исходникам и локальным версиям. Дополнительные плагины не устанавливались и не запускались.
