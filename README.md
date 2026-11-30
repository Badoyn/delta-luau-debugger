# Delta Custom Luau Debugger & Script Exporter

Автономный Luau-скрипт для **Delta Executor (Roblox)**: инспектор иерархии скриптов Place (`Script Explorer`), экспортер доступных исходников и метаданных (`Export Manager`) и кастомный пошаговый отладчик Luau (`Custom Luau Debugger`).

## Быстрый запуск (loadstring)

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/Badoyn/delta-luau-debugger/main/dist/LuauDebugger.lua"))()
```

Либо скопируйте `dist/LuauDebugger.lua` в папку `/Delta/Scripts/` (или `/Delta/Autoexecute/`).

## Возможности

### 1. Script Explorer & Export Manager
- Асинхронное кооперативное сканирование текущего Place (`Script`, `LocalScript`, `ModuleScript`) без блокировки главного потока, с Progress Bar и кнопкой `Cancel`.
- Построение дерева иерархии `Instance`, поиск, фильтрация по типу скрипта и доступности исходника.
- Просмотр доступных исходников с подсветкой синтаксиса, просмотр свойств `Instance` (включая атрибуты и теги), копирование пути объекта и открытие во встроенном редакторе.
- Соблюдение Roblox security boundaries: недоступные через `pcall(inst.Source)` исходники помечаются как `"Source Unavailable"` без обхода ограничений.
- Кнопка **Dump All Scripts** создаёт в `Workspace` структуру:
  ```
  RobloxDump/
  ├── Scripts/
  │   ├── ServerScriptService/
  │   ├── StarterPlayer/
  │   ├── StarterGui/
  │   └── ReplicatedStorage/
  ├── Metadata/
  │   ├── instances.json
  │   └── dump_report.json
  └── README.txt
  ```

### 2. Custom Luau Debugger
- **Breakpoints** (клик по строке в Debug View).
- **Step Into**, **Step Over**, **Step Out**, **Continue / Pause**, **Stop**.
- **Call Stack**, **Local Variables**, **Global Variables**, **Watch Expressions**.
- **Execution Timeline**, **Line Navigation** и встроенный редактор исходников (`Edit Source`).
- **Runtime Errors** (ошибки отлаживаемого скрипта + live-мониторинг `ScriptContext.Error` и `LogService.MessageOut`).
- **Script Context** с честной детекцией доступных API конкретной сборки Executor.

## Структура проекта

- `src/compat.lua` — слой совместимости с Delta / Roblox Luau.
- `src/json.lua` — JSON-энкодер.
- `src/utils.lua` — утилиты путей, форматирования и RichText-подсветки.
- `src/logger.lua` — журнал событий с экспортом в `TXT`/`JSON`.
- `src/explorer.lua` — `Script Explorer` и `Export Manager`.
- `src/debugger.lua` — `Custom Luau Debugger` (монитор ошибок + инструментированный корутинный раннер).
- `src/ui.lua` — GUI для мобильной и десктопной версии Delta (`RightShift` / плавающая кнопка).
- `src/init.lua` — точка входа.
- `scripts/build.py` — сборщик бандлов `dist/LuauDebugger.lua` и `dist/DeltaLuauDebugger.module.lua`.
- `tests/` — mock-среда и автотесты (`lua5.1 tests/run_tests.lua`).

## Сборка и тестирование

```bash
python3 scripts/build.py
lua5.1 tests/run_tests.lua
```
