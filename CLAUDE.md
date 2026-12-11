# 10K (бывший PLACED Studio)

Нативный iOS-фоторедактор для друга: HSL-микшер отдельно для человека и фона.
Swift 6, SwiftUI, iOS 17+. Как устроены движок и маска — в `README.md`.

## Ограничения среды

- Metal Toolchain на этом Mac не установлен (Xcode 26+ ставит его отдельно).
  Поэтому шейдер лежит строкой в `Engine/DevelopShader.swift` и компилируется
  при запуске через `makeLibrary(source:)`. Файлы `.metal` не добавлять, пока
  тулчейн не поставлен.
- В iOS Simulator нет модели сегментации (`personsemantics-u8-v4.bundle`,
  «E5RT is not supported»): `VNGeneratePersonSegmentationRequest` и
  `VNGenerateForegroundInstanceMaskRequest` там падают, и приложение пишет
  «Выделение человека недоступно на этом устройстве». Это не баг. Маски
  проверять на настоящем iPhone или прогоном движка на macOS.

## Коммиты

Репозиторий: `https://github.com/codecikoi/10k` (публичный), ветка `main`.
В сообщениях коммитов не добавлять строку `Co-Authored-By` с Claude.

## Сборка для друга

У друга Windows и iPhone 17 Pro Max. Путь: Codemagic (`codemagic.yaml`,
workflow `unsigned-ipa`) → неподписанный IPA → Sideloadly.

Основной путь теперь TestFlight: команда `82Z8PVTNP5` (Zoir Ibragimov), Bundle ID
`com.codecikoi.tenk`, выгрузка `scripts/testflight.sh`, шаги в `TESTFLIGHT.md`.
Отображаемое имя «10K» задано только в `INFOPLIST_KEY_CFBundleDisplayName`:
имя модуля не может начинаться с цифры, поэтому таргет остаётся `PlacedStudio`.
