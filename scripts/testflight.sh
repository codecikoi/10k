#!/bin/bash
# Собирает PHOTOLOX и отправляет сборку в App Store Connect, откуда она попадает в TestFlight.
#
#   scripts/testflight.sh          архив, подпись и выгрузка в App Store Connect
#   scripts/testflight.sh --ipa    только подписанный IPA в build/export, без выгрузки
#
# Подпись автоматическая, команда 82Z8PVTNP5. Нужен один из двух способов входа:
#   - аккаунт команды добавлен в Xcode → Settings → Accounts;
#   - ключ App Store Connect API: переменные ASC_KEY_PATH (путь к .p8),
#     ASC_KEY_ID и ASC_ISSUER_ID.
# Номер сборки берётся из BUILD_NUMBER, по умолчанию это текущее время в секундах:
# он растёт сам, и App Store Connect не отвергнет повтор.
set -euo pipefail
cd "$(dirname "$0")/.."

mode=upload
case "${1:-}" in
  "") ;;
  --ipa) mode=export ;;
  *) echo "Неизвестный аргумент: $1" >&2; exit 64 ;;
esac

build_number="${BUILD_NUMBER:-$(date +%s)}"
archive=build/PHOTOLOX.xcarchive
export_dir=build/export
options=build/ExportOptions.plist

auth=(-allowProvisioningUpdates)
if [[ -n "${ASC_KEY_PATH:-}" ]]; then
  : "${ASC_KEY_ID:?нужен ASC_KEY_ID}" "${ASC_ISSUER_ID:?нужен ASC_ISSUER_ID}"
  auth+=(-authenticationKeyPath "$ASC_KEY_PATH"
         -authenticationKeyID "$ASC_KEY_ID"
         -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

rm -rf "$archive" "$export_dir"
mkdir -p build
cp scripts/ExportOptions.plist "$options"
plutil -replace destination -string "$mode" "$options"

echo "Архив PHOTOLOX, сборка $build_number"
xcodebuild archive \
  -project PHOTOLOX.xcodeproj \
  -scheme PHOTOLOX \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive" \
  "${auth[@]}" \
  CURRENT_PROJECT_VERSION="$build_number"

xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportPath "$export_dir" \
  -exportOptionsPlist "$options" \
  "${auth[@]}"

if [[ "$mode" == upload ]]; then
  echo "Сборка $build_number выгружена. Через 5–30 минут она появится в App Store Connect → TestFlight."
else
  echo "IPA лежит в $export_dir. Выгрузить можно через Transporter."
fi
